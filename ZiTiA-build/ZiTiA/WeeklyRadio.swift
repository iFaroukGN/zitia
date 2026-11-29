#if WEEKLY_RADIO
import AVFoundation
import Combine
import Foundation
import MusicKit

@MainActor final class WeeklyRadio: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var current: MixtapeSong?
    @Published private(set) var status = ""
    @Published private(set) var canSkip = false

    private let session = PreviewAudioSession()
    private var queue: [MixtapeSong] = []
    private var next: (song: MixtapeSong, player: AVPlayer)?
    private var player: AVPlayer?
    private var preparing: AVPlayer?
    private var loading: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var endObserver: AnyCancellable?
    private var failureObserver: AnyCancellable?
    private var interruption: AnyCancellable?
    private var sweep: AVAudioPlayer?
    private var handoffStarted: ContinuousClock.Instant?
    private var incomingStarted: ContinuousClock.Instant?
    private var lookupFailed = false

    func start(_ songs: [MixtapeSong]) {
        stop()
        active = true
        queue = songs.shuffled()
        status = String(localized: "Looking for a preview…")
        loading = Task {
            guard await MusicAuthorization.request() == .authorized else {
                if !Task.isCancelled { stop(String(localized: "Apple Music access is needed for previews.")) }
                return
            }
            do {
                try Task.checkCancellation()
                try await session.activate()
                try Task.checkCancellation()
                if let url = Bundle.main.url(forResource: "fm-tuning", withExtension: "wav") {
                    sweep = try AVAudioPlayer(contentsOf: url)
                    sweep?.numberOfLoops = -1
                    sweep?.prepareToPlay()
                }
                #if os(iOS) || os(visionOS)
                interruption = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                    .receive(on: RunLoop.main).sink { [weak self] note in
                        if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                            self?.stop(String(localized: "Radio interrupted."))
                        }
                    }
                #endif
                monitor = Task {
                    while !Task.isCancelled {
                        tick()
                        try? await Task.sleep(for: .milliseconds(40))
                    }
                }
                await prepareNext()
            } catch {
                if !Task.isCancelled { stop(String(localized: "Couldn’t start weekly radio. Try again.")) }
            }
        }
    }

    private func prepareNext() async {
        while !Task.isCancelled, let song = queue.popLast() {
            do {
                let matches = try await PreviewCatalog.matchingSongs(title: song.title, artist: song.artist)
                try Task.checkCancellation()
                guard let url = matches.compactMap({ $0.previewAssets?.first?.url }).first else { continue }
                let candidate = AVPlayer(url: url)
                preparing = candidate
                let deadline = ContinuousClock.now.advanced(by: .seconds(15))
                while candidate.status == .unknown && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard candidate.status == .readyToPlay else { continue }
                // Preroll buffers and decodes on the very player used for the handoff.
                let timeout = Task {
                    try await Task.sleep(for: .seconds(15))
                    candidate.cancelPendingPrerolls()
                }
                let ready = await candidate.preroll(atRate: 1)
                timeout.cancel()
                try Task.checkCancellation()
                guard ready else { continue }
                next = (song, candidate)
                break
            } catch {
                if Task.isCancelled { return }
                lookupFailed = true
            }
        }
        guard !Task.isCancelled else { return }
        preparing = nil
        loading = nil
        tick()
    }

    private func tick() {
        guard active else { return }
        if let start = incomingStarted, let player {
            if player.timeControlStatus == .playing {
                let elapsed = player.currentTime().seconds
                if elapsed.isFinite {
                    player.volume = Float(min(1, max(0, elapsed / 0.4)))
                    sweep?.volume = 1 - player.volume
                    if elapsed >= 0.4 {
                        sweep?.stop()
                        incomingStarted = nil
                        status = String(localized: "Playing preview")
                    }
                }
            } else if start.duration(to: .now) > .seconds(15) {
                finishTrack()
            }
            return
        }
        if let start = handoffStarted {
            let elapsed = start.duration(to: .now)
            let parts = elapsed.components
            let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            player?.volume = Float(max(0, 1 - seconds / 0.4))
            if next != nil && elapsed >= .milliseconds(400) { playNext() }
            else if next == nil && loading == nil { finishMix() }
            return
        }
        if let player {
            let hasMore = next != nil || loading != nil
            if canSkip != hasMore { canSkip = hasMore }
            let remaining = (player.currentItem?.duration.seconds ?? .nan) - player.currentTime().seconds
            if canSkip && remaining.isFinite && remaining > 0 && remaining <= 0.4 {
                beginHandoff()
            }
        } else if next != nil {
            playNext()
        } else if loading == nil {
            finishMix()
        }
    }

    func skip() {
        guard canSkip else { return }
        beginHandoff()
    }

    private func beginHandoff() {
        guard handoffStarted == nil else { return }
        incomingStarted = nil
        handoffStarted = .now
        canSkip = false
        status = String(localized: "Tuning…")
        sweep?.volume = 1
        sweep?.currentTime = 0
        sweep?.play()
    }

    private func playNext() {
        guard let next else { return }
        let transitioning = handoffStarted != nil
        clearPlayer()
        self.next = nil
        current = next.song
        player = next.player
        let item = next.player.currentItem
        endObserver = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main).sink { [weak self, weak item] _ in
                if let item, self?.player?.currentItem === item { self?.finishTrack() }
            }
        failureObserver = NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main).sink { [weak self, weak item] _ in
                if let item, self?.player?.currentItem === item { self?.finishTrack() }
            }
        handoffStarted = nil
        incomingStarted = transitioning ? .now : nil
        next.player.volume = transitioning ? 0 : 1
        next.player.playImmediately(atRate: 1)
        status = transitioning ? String(localized: "Tuning…") : String(localized: "Playing preview")
        canSkip = !queue.isEmpty
        if !queue.isEmpty { loading = Task { await prepareNext() } }
    }

    private func finishTrack() {
        clearPlayer()
        incomingStarted = nil
        if next != nil || loading != nil { beginHandoff() }
        else { finishMix() }
    }

    private func finishMix() {
        if lookupFailed { stop(String(localized: "Couldn’t load some previews. Check your connection and try again.")) }
        else { stop(current == nil ? String(localized: "No playable previews this week.") : String(localized: "End of this week’s mix.")) }
    }

    private func clearPlayer() {
        endObserver = nil
        failureObserver = nil
        player?.pause()
        player = nil
    }

    func stop(_ message: String = "") {
        active = false
        loading?.cancel()
        loading = nil
        preparing?.cancelPendingPrerolls()
        preparing = nil
        monitor?.cancel()
        monitor = nil
        clearPlayer()
        sweep?.stop()
        sweep = nil
        interruption = nil
        session.deactivate()
        next = nil
        current = nil
        queue = []
        handoffStarted = nil
        incomingStarted = nil
        lookupFailed = false
        canSkip = false
        status = message
    }
}

#endif
