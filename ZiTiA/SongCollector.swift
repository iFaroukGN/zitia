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
    private var session: SHManagedSession?
    private var activity: Activity<CollectionActivityAttributes>?
    private var activityMonitor: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var cancellationMessage = String(localized: "Listening stopped.")
    private var earnedReview = false

    private init() {}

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
            session?.cancel()
            session = nil
            timeout?.cancel()
            timeout = nil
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
        let current = SHManagedSession()
        session = current
        timeout = Task {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            stop(reason: String(localized: "No song found. Try again with the music a little louder."))
        }
        let result = await current.result()
        guard !Task.isCancelled else { return cancellationMessage }
        current.cancel()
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
        guard operation != nil else { return }
        cancellationMessage = reason
        operation?.cancel()
        session?.cancel()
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
