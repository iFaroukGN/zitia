import ActivityKit
import AVFAudio
import Combine
import Foundation
import MusicKit
import ShazamKit

/// Background intents and the Collect screen share one store and scan in the app process.
@MainActor
final class SongCollector: ObservableObject {
    static let shared = SongCollector()
    enum ResultStatus { case saved, duplicate }
    @Published private(set) var resultStatus: ResultStatus?
    @Published private(set) var isListening = false
    @Published private(set) var message: String?
    @Published private(set) var savedSongID: String?
    @Published private(set) var reviewEvent: UUID?
    private(set) var wasFirstCollection = false
    private(set) var allowsBackground = false
    private let store = CollectionStore.shared
    private var operation: Task<String, Never>?
    private var operationID: UUID?
    private var activity: Activity<CollectionActivityAttributes>?
    private var activityMonitor: Task<Void, Never>?
    private var cancellationMessage = String(localized: "Listening stopped.")
    private var earnedReview = false

    private init() {}

    // AVAudioEngine calls the tap on its audio thread. Serialize access to the
    // generator and seal it before reading the signature on the main actor.
    nonisolated private final class SignatureCapture: @unchecked Sendable {
        private let lock = NSLock()
        private let generator = SHSignatureGenerator()
        private var finished = false
        private var failure: Error?

        nonisolated func receive(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished, failure == nil else { return }
            do { try generator.append(buffer, at: time) } catch { failure = error }
        }

        func finish() throws -> SHSignature {
            lock.lock()
            defer { lock.unlock() }
            finished = true
            if let failure { throw failure }
            return generator.signature()
        }
    }

    private func sampleMicrophone(inBackground: Bool = false) async throws -> SHSignature {
        await PreviewAudioSession.waitForTransitions()
        try Task.checkCancellation()
        let audio = AVAudioSession.sharedInstance()
        let old = (audio.category, audio.mode, audio.categoryOptions)
        if inBackground {
            // Spotlight and Siri can start a scan while another app owns playback.
            try audio.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
        } else {
            try audio.setCategory(.record, mode: .measurement)
        }
        var activated = false
        defer {
            if activated { try? audio.setActive(false, options: .notifyOthersOnDeactivation) }
            try? audio.setCategory(old.0, mode: old.1, options: old.2)
        }
        do {
            try audio.setActive(true)
            activated = true
            #if DEBUG
            print("[ZiTiA audio] activated background=\(inBackground)")
            #endif
        } catch {
            #if DEBUG
            let code = error as NSError
            print("[ZiTiA audio] activation failed background=\(inBackground) \(code.domain) \(code.code)")
            #endif
            throw error
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw CocoaError(.featureUnsupported) }
        let capture = SignatureCapture()
        #if DEBUG
        print("[ZiTiA audio] input=\(audio.currentRoute.inputs.map { $0.portType.rawValue }) rate=\(format.sampleRate)")
        #endif
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: capture.receive)
        defer {
            engine.stop()
            input.removeTap(onBus: 0)
        }
        try engine.start()
        try await Task.sleep(for: .seconds(8))
        try Task.checkCancellation()
        return try capture.finish()
    }


    // A cancelled reader can leave immediately even if the catalog request
    // is still in flight. Late replies cannot reach a subsequent scan.
    private func identify(_ signature: SHSignature) async throws -> SHSession.Result {
        try Task.checkCancellation()
        let (responses, sink) = AsyncStream<SHSession.Result>.makeStream()
        let request = Task {
            guard !Task.isCancelled else { return }
            let session = SHSession()
            let result = await session.result(from: signature)
            sink.yield(result)
            sink.finish()
        }
        defer {
            sink.finish()
            request.cancel()
        }
        for await response in responses {
            try Task.checkCancellation()
            return response
        }
        throw CancellationError()
    }


    #if DEBUG
    @Published private(set) var stressTask: Task<Void, Never>?
    @Published private(set) var stressStatus = ""
    private enum ScanOutcome { case pending, stopped, match, missed, failed }
    private var scanOutcome = ScanOutcome.pending

    private var stressPaused = false
    private var stressResume: AsyncStream<Void>.Continuation?
    private var interruptedScan = false

    func setStressPaused(_ paused: Bool) {
        guard stressTask != nil, paused != stressPaused else { return }
        stressPaused = paused
        if paused && probing { stopStressTest(); return }
        if paused {
            traceScan("Paused while Collect is offscreen")
            if !allowsBackground, operation != nil {
                interruptedScan = true
                stop()
            }
        } else {
            traceScan("Resuming on Collect")
            stressResume?.finish()
        }
    }

    private func traceScan(_ event: String) {
        guard stressTask != nil else { return }
        print("[ZiTiA stress] \(Date.now) \(event)")
    }

    private var probing = false
    func probeRecognition() {
        guard operation == nil, stressTask == nil else { return }
        probing = true
        stressTask = Task {
            defer {
                probing = false
                print("[Probe] \(stressStatus)")
                stressTask = nil
                stressPaused = false
            }
            guard await AVAudioApplication.requestRecordPermission() else {
                stressStatus = "Microphone permission required"
                return
            }
            do {
                try Task.checkCancellation()
                stressStatus = "Checking microphone · 8s"
                let signature = try await sampleMicrophone()
                print("[Probe] signature seconds=\(signature.duration)")
                try Task.checkCancellation()
                stressStatus = "Checking Shazam catalog…"
                switch try await identify(signature) {
                case .match: stressStatus = "Probe matched"
                case .noMatch: stressStatus = "Probe found no match"
                case .error(let error, _): throw error
                @unknown default: stressStatus = "Unknown response"
                }
            } catch {
                let code = error as NSError
                stressStatus = "Probe: \(code.domain) \(code.code) · \(code.localizedDescription)"
                if let cause = code.userInfo[NSUnderlyingErrorKey] as? NSError {
                    print("[Probe] cause=\(cause.domain) \(cause.code) \(cause.localizedDescription)")
                }
            }
        }
    }

    private var fullRecognition = false

    func startStressTest(fullRecognition: Bool = false) {
        guard stressTask == nil, operation == nil else { return }
        self.fullRecognition = fullRecognition
        let total = fullRecognition ? 20 : 100
        stressStatus = "Checking microphone…"
        stressTask = Task {
            defer {
                traceScan(stressStatus)
                stressPaused = false
                stressResume = nil
                stressTask = nil
            }
            guard await AVAudioApplication.requestRecordPermission() else {
                stressStatus = "Microphone permission required"
                return
            }
            var completed = 0, matches = 0, misses = 0, stops = 0, errors = 0
            func summary() -> String {
                let counts = "\(completed)/\(total) · \(matches) matched · \(misses) missed"
                return fullRecognition ? counts + " · \(stops) timed out · \(errors) errors" : counts + " · \(stops) cancelled"
            }
            while completed < total && !Task.isCancelled {
                if stressPaused {
                    stressStatus = "Paused · " + summary()
                    let (events, resume) = AsyncStream<Void>.makeStream()
                    stressResume = resume
                    for await _ in events {}
                    stressResume = nil
                    continue
                }
                guard operation == nil else { break }
                interruptedScan = false
                stressStatus = "Scanning · " + summary()
                scanOutcome = .pending
                traceScan("Starting cycle \(completed + 1)")
                let response = await collect(inBackground: false)
                if Task.isCancelled { break }
                if interruptedScan { continue }
                switch scanOutcome {
                case .match: matches += 1
                case .missed: misses += 1
                case .stopped: stops += 1
                case .failed where fullRecognition:
                    errors += 1
                    traceScan(response)
                case .failed, .pending:
                    stressStatus = "Failed at cycle \(completed + 1) · " + response
                    return
                }
                completed += 1
                print("[ZiTiA stress] " + summary())
                await Task.yield()
            }
            stressStatus = (completed == total ? "Done · " : "Stopped · ") + summary()
        }
    }

    func stopStressTest() {
        stressTask?.cancel()
    }
    #endif

    @discardableResult
    func collect(inBackground: Bool) async -> String {
        if let operation { return await operation.value }
        LastDiscoveryPlayer.shared.stop()
        NotificationCenter.default.post(name: .stopForegroundSongPreview, object: nil)
        message = nil
        resultStatus = nil
        isListening = true
        allowsBackground = inBackground
        savedSongID = nil
        reviewEvent = nil
        earnedReview = false
        wasFirstCollection = false
        cancellationMessage = String(localized: "Listening stopped.")
        let id = UUID()
        operationID = id
        let task = Task {
            let result = await recognize(inBackground: inBackground)
            activityMonitor?.cancel()
            activityMonitor = nil
            if let activity {
                await activity.end(.init(state: .init(isListening: false, message: result), staleDate: nil),
                                   dismissalPolicy: .after(.now.addingTimeInterval(30)))
            }
            activity = nil
            message = result
            isListening = false
            allowsBackground = false
            operation = nil
            operationID = nil
            if !Task.isCancelled, !inBackground, earnedReview {
                reviewEvent = id
            }
            return result
        }
        operation = task
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor in
                if self.operationID == id { self.stop() }
            }
        }
    }

    private func recognize(inBackground: Bool) async -> String {
        guard store.catalogue != nil else { return String(localized: "Song catalogue unavailable.") }
        if inBackground {
            guard AVAudioApplication.shared.recordPermission == .granted else {
                return String(localized: "Open ZiTiA and allow microphone access before starting a background scan.")
            }
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                return String(localized: "Enable Live Activities for ZiTiA in Settings before starting a background scan.")
            }
        } else {
            guard await AVAudioApplication.requestRecordPermission() else {
                return String(localized: "Microphone access is needed. Enable it in Settings and try again.")
            }
        }
        guard !Task.isCancelled else { return cancellationMessage }
        if inBackground {
            // A recording intent must start its Live Activity before using the microphone.
            // Remove stale activities left behind by a previous process termination.
            for old in Activity<CollectionActivityAttributes>.activities {
                await old.end(nil, dismissalPolicy: .immediate)
            }
            do {
                let deadline = Date.now.addingTimeInterval(30)
                let current = try Activity.request(
                    attributes: CollectionActivityAttributes(deadline: deadline),
                    content: .init(state: .init(isListening: true, message: String(localized: "Listening for a song…")),
                                   staleDate: deadline), pushType: nil)
                activity = current
                activityMonitor = Task {
                    for await state in current.activityStateUpdates {
                        guard !Task.isCancelled else { return }
                        if state == .dismissed || state == .ended {
                            stop()
                            return
                        }
                    }
                }
            } catch {
                return String(localized: "Couldn't start the listening Live Activity. Please try again.")
            }
        }
        guard !Task.isCancelled else { return cancellationMessage }
        message = String(localized: "Listening… Hold your phone near the music.")
        let scanID = operationID
        #if DEBUG
        let testing = stressTask != nil && !inBackground && !stressPaused
        #endif
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard !Task.isCancelled, operationID == scanID else { return }
            #if DEBUG
            if testing && fullRecognition {
                scanOutcome = .stopped
                traceScan("30-second timeout")
            }
            #endif
            stop(reason: String(localized: "No song found. Try again with the music a little louder."))
        }
        defer { timeout.cancel() }
        #if DEBUG
        let interrupt = Task {
            guard testing, !fullRecognition else { return }
            let delay = Int.random(in: 0..<4) == 0 ? Int.random(in: 5000...9000) : Int.random(in: 50...2500)
            traceScan("Scheduled stop in \(delay) ms")
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard !Task.isCancelled, operationID == scanID else { return }
            scanOutcome = .stopped
            stop()
        }
        let watchdog = Task {
            guard testing else { return }
            do { try await Task.sleep(for: .seconds(fullRecognition ? 35 : 15)) } catch { return }
            guard !Task.isCancelled else { return }
            let state = operation?.isCancelled == true ? "after cancellation" : "before cancellation"
            stressStatus = "Still awaiting Shazam \(state) · " + stressStatus
            traceScan(stressStatus)
        }
        defer {
            interrupt.cancel()
            watchdog.cancel()
        }
        traceScan("Capturing microphone signature")
        #endif
        let result: SHSession.Result
        do {
            let signature = try await sampleMicrophone(inBackground: inBackground)
            #if DEBUG
            traceScan("Querying catalog, signature seconds=\(signature.duration)")
            #endif
            result = try await identify(signature)
        } catch {
            if Task.isCancelled { return cancellationMessage }
            #if DEBUG
            if testing { scanOutcome = .failed }
            traceScan("Capture or lookup error: \(error)")
            #endif
            return String(localized: "Couldn't identify the song: \(error.localizedDescription)")
        }
        guard !Task.isCancelled else { return cancellationMessage }
        #if DEBUG
        switch result {
        case .match: print("[ZiTiA audio] matched")
        case .noMatch(let signature): print("[ZiTiA audio] no match, signature seconds=\(signature.duration)")
        case .error(let error, let signature):
            let code = error as NSError
            let underlying = code.userInfo[NSUnderlyingErrorKey] as? NSError
            print("[ZiTiA audio] error=\(code.domain) \(code.code) underlying=\(underlying?.domain ?? "-") \(underlying?.code ?? 0) signature seconds=\(signature.duration) cancelled=\(Task.isCancelled)")
        @unknown default: break
        }
        if testing {
            switch result {
            case .match:
                scanOutcome = .match
                return "Test match"
            case .noMatch: scanOutcome = .missed
            default: scanOutcome = .failed
            }
        }
        #endif
        switch result {
        case .match(let match):
            guard let item = match.mediaItems.first else {
                return String(localized: "The match didn't include song details. Try again.")
            }
            let track = store.match(item)
            wasFirstCollection = store.foundSongs.isEmpty && store.collected.isEmpty
            guard let saved = store.save(item, track: track) else {
                return String(localized: "Song details unavailable. Try again.")
            }
            if let track { store.collected.insert(track.id) }
            if !inBackground { resultStatus = saved.isNew ? .saved : .duplicate }
            savedSongID = saved.id
            earnedReview = saved.completedHunt || (saved.isNew && AppReview.hasCollectionMilestone(store.foundSongs))
            if let track, item.artworkURL == nil, MusicAuthorization.currentStatus == .authorized,
               let title = item.title, let artist = item.artist {
                Task { await enrichArtwork(track: track, title: title, artist: artist) }
            }
            if inBackground {
                let title = item.title ?? track?.title ?? String(localized: "song")
                let artist = item.artist ?? track?.artist ?? String(localized: "unknown artist")
                return !saved.isNew
                    ? String(localized: "Already collected \(title) by \(artist).")
                    : String(localized: "Collected \(title) by \(artist).")
            }
            return saved.isNew ? String(localized: "Saved to Collection") : String(localized: "Already in Collection")
        case .noMatch:
            return String(localized: "No song found. Try again with the music a little louder.")
        case .error(let error, _):
            return String(localized: "Couldn't identify the song: \(error.localizedDescription)")
        @unknown default:
            return String(localized: "Something went wrong. Please try again.")
        }
    }

    func stop(reason: String = String(localized: "Listening stopped.")) {
        guard let operation, !operation.isCancelled else { return }
        cancellationMessage = reason
        #if DEBUG
        traceScan("Cancelling scan")
        #endif
        operation.cancel()
    }

    func clearMessage() { message = nil }

    func stopAndWait() async {
        let current = operation
        stop()
        _ = await current?.value
    }

    private func enrichArtwork(track: Track, title: String, artist: String) async {
        var search = MusicCatalogSearchRequest(term: "\(title) \(artist)", types: [Song.self])
        search.limit = 25
        guard let response = try? await search.response() else { return }
        func normalized(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        guard let song = response.songs.first(where: {
            normalized($0.title) == normalized(title) && normalized($0.artistName) == normalized(artist)
        }), let url = song.artwork?.url(width: 600, height: 600) else { return }
        store.updateArtwork(url, track: track)
    }
}
