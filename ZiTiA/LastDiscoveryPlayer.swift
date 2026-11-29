import AVFoundation
import Combine
import Foundation
import MediaPlayer
import MusicKit

extension Notification.Name {
    static let stopForegroundSongPreview = Notification.Name("ZiTiA.stopForegroundSongPreview")
}

nonisolated enum DiscoveryPlaybackError: LocalizedError {
    case noDiscovery, permission, noPreview, loading, interrupted
    var errorDescription: String? {
        switch self {
        case .noDiscovery: return String(localized: "Collect a song in ZiTiA first. There is no dated discovery to play yet.")
        case .permission: return String(localized: "Open ZiTiA and play a preview once to allow Apple Music access, then try again.")
        case .noPreview: return String(localized: "There is no matching preview available for your last discovery.")
        case .loading: return String(localized: "Couldn't load the song preview. Check your connection and try again.")
        case .interrupted: return String(localized: "Preview playback was interrupted. Please try again.")
        }
    }
}

/// Retained by the app, so playback outlives Siri's perform() and any visible view.
@MainActor
final class LastDiscoveryPlayer: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = LastDiscoveryPlayer()
    private let audioSession = PreviewAudioSession()
    private let speech = AVSpeechSynthesizer()
    private var speechCompletion: CheckedContinuation<Void, Error>?
    private var utteranceID: ObjectIdentifier?
    private var hasStartedPreview = false
    private var player: AVPlayer?
    private var operation: Task<Void, Error>?
    private var requestID: UUID?
    private var observers: [AnyCancellable] = []
    private var playbackLimit: Task<Void, Never>?
    private var startupLimit: Task<Void, Never>?
    private var remoteTargets: [(MPRemoteCommand, Any)] = []

    private override init() {
        super.init()
        speech.delegate = self
        speech.usesApplicationAudioSession = true
    }

    func playLatest() async throws {
        let store = CollectionStore.shared
        guard let preview = DiscoveryPreview.latest(in: store.foundSongs, catalogue: store.catalogue) else {
            throw DiscoveryPlaybackError.noDiscovery
        }
        guard MusicAuthorization.currentStatus == .authorized else { throw DiscoveryPlaybackError.permission }
        stop()
        let id = UUID()
        requestID = id
        let task = Task {
            do {
                await SongCollector.shared.stopAndWait()
                try Task.checkCancellation()
                NotificationCenter.default.post(name: .stopForegroundSongPreview, object: nil)
                let songs = try await PreviewCatalog.matchingSongs(title: preview.song.title, artist: preview.song.artist)
                try Task.checkCancellation()
                guard let url = songs.compactMap({ $0.previewAssets?.first?.url }).first else {
                    throw DiscoveryPlaybackError.noPreview
                }
                try await audioSession.activate()
                try Task.checkCancellation()
                let candidate = AVPlayer(url: url)
                player = candidate
                installObservers(for: candidate)
                // Prepare the item before announcing so unavailable media is not announced as playing.
                while candidate.status == .unknown {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard candidate.status == .readyToPlay else { throw DiscoveryPlaybackError.loading }
                setNowPlaying(preview: preview, rate: 0)
                installRemoteCommands()
                try await announce(preview.announcement)
                try Task.checkCancellation()
                hasStartedPreview = true
                candidate.play()
                while candidate.timeControlStatus != .playing {
                    guard candidate.status != .failed else { throw DiscoveryPlaybackError.loading }
                    try await Task.sleep(for: .milliseconds(50))
                }
                try Task.checkCancellation()
                MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] = 1.0
                startupLimit?.cancel()
                startupLimit = nil
                operation = nil
                // Bound a stalled stream even after the intent has returned.
                playbackLimit = Task {
                    do { try await Task.sleep(for: .seconds(90)) } catch { return }
                    stop()
                }
            } catch {
                if requestID == id { stop() }
                throw error
            }
        }
        operation = task
        startupLimit = Task {
            do { try await Task.sleep(for: .seconds(25)) } catch { return }
            if requestID == id { stop() }
        }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { @MainActor in
                if self.requestID == id { self.stop() }
            }
        }
    }

    private func announce(_ text: String) async throws {
        try Task.checkCancellation()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: Bundle.main.preferredLocalizations.first ?? "en")
        utteranceID = ObjectIdentifier(utterance)
        try await withCheckedThrowingContinuation { continuation in
            speechCompletion = continuation
            speech.speak(utterance)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.utteranceID == id else { return }
            let completion = self.speechCompletion
            self.speechCompletion = nil
            self.utteranceID = nil
            completion?.resume()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.utteranceID == id else { return }
            let completion = self.speechCompletion
            self.speechCompletion = nil
            self.utteranceID = nil
            completion?.resume(throwing: DiscoveryPlaybackError.interrupted)
        }
    }

    private func installObservers(for candidate: AVPlayer) {
        guard let item = candidate.currentItem else { return }
        observers.append(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.stop() })
        observers.append(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.stop() })
        #if os(iOS) || os(visionOS)
        observers.append(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main).sink { [weak self] note in
                if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                    self?.stop()
                }
            })
        observers.append(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self] note in
                if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    self?.stop()
                }
            })
        #endif
    }

    private func setNowPlaying(preview: DiscoveryPreview, rate: Double) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: preview.song.title,
            MPMediaItemPropertyArtist: preview.song.artist,
            MPMediaItemPropertyAlbumTitle: String(localized: "ZiTiA · Song preview"),
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0
        ]
        if let duration = player?.currentItem?.duration.seconds, duration.isFinite, duration > 0 {
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] = duration
        }
    }

    private func installRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        for command in [center.stopCommand, center.pauseCommand, center.playCommand, center.togglePlayPauseCommand] {
            let target = command.addTarget { [weak self, weak command] _ in
                Task { @MainActor in
                    guard let self, let command else { return }
                    if command === center.stopCommand || !self.hasStartedPreview {
                        self.stop()
                    } else if command === center.pauseCommand ||
                                (command === center.togglePlayPauseCommand && self.player?.rate != 0) {
                        self.player?.pause()
                        self.updatePlaybackPosition(rate: 0)
                    } else {
                        self.player?.play()
                        self.updatePlaybackPosition(rate: 1)
                    }
                }
                return .success
            }
            command.isEnabled = true
            remoteTargets.append((command, target))
        }
    }

    private func updatePlaybackPosition(rate: Double) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] = rate
        if let seconds = player?.currentTime().seconds, seconds.isFinite {
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] = seconds
        }
    }

    func stop() {
        requestID = nil
        operation?.cancel()
        operation = nil
        startupLimit?.cancel()
        startupLimit = nil
        playbackLimit?.cancel()
        playbackLimit = nil
        let completion = speechCompletion
        speechCompletion = nil
        utteranceID = nil
        speech.stopSpeaking(at: .immediate)
        completion?.resume(throwing: CancellationError())
        player?.pause()
        player = nil
        hasStartedPreview = false
        observers.removeAll()
        for (command, target) in remoteTargets { command.removeTarget(target) }
        remoteTargets.removeAll()
        // Only clear the system's metadata if this player installed it.
        if MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyAlbumTitle] as? String == String(localized: "ZiTiA · Song preview") {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
        audioSession.deactivate()
    }
}
