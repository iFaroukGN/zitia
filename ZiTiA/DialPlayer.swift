import AVFoundation
import Combine
import MusicKit
import MediaPlayer

@MainActor final class DialPlayer: ObservableObject {
    static let shared = DialPlayer()
    @Published private(set) var revealed = Set<String>()

    private init() {}

    @Published private(set) var station: Station?
    @Published private(set) var current: Track?
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    private let player = ApplicationMusicPlayer.shared
    private var work: Task<Void, Never>?
    private var remaining = [Track]()
    private var sweep: AVAudioPlayer?
    private static let recordings: [String: String] = {
        guard let url = Bundle.main.url(forResource: "RadioRecordings", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()

    private func resolve(_ track: Track) async throws -> Song? {
        for id in track.appleMusicIDs ?? [] {
            try Task.checkCancellation()
            let request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id))
            if let song = try await request.response().items.first(where: { $0.playParameters != nil }) { return song }
        }
        for code in track.isrcs + [Self.recordings[track.id]].compactMap({ $0 }) {
            try Task.checkCancellation()
            let request = MusicCatalogResourceRequest<Song>(matching: \.isrc, equalTo: code)
            if let song = try await request.response().items.first(where: { $0.playParameters != nil }) { return song }
        }
        guard track.artistCreditType != "not_credited" else { return nil }
        for credit in [TrackAlias(title: track.title, artist: track.artist)] + (track.reviewedAliases ?? []) {
            try Task.checkCancellation()
            let songs = try await PreviewCatalog.matchingSongs(title: credit.title, artist: credit.artist)
            if let song = songs.first(where: { $0.playParameters != nil }) { return song }
        }
        return nil
    }

    private let radioAlbum = "ZiTiA · Radio"

    func reveal(_ track: Track) {
        revealed.insert(track.id)
        refreshNowPlaying()
    }

    func refreshNowPlaying() {
        guard let current else { return }
        publishNowPlaying(current, rate: playing ? 1 : 0)
    }

    // Build fresh metadata so album artwork, identifiers and artist credits
    // from a previous song never carry over into a mystery track.
    private func publishNowPlaying(_ track: Track, rate: Double) {
        guard let station else { return }
        let visible = revealed.contains(track.id) || CollectionStore.shared.collected.contains(track.id)
        let time = player.playbackTime
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: visible ? track.title : String(localized: "Unknown track"),
            MPMediaItemPropertyArtist: visible ? track.artist : station.name,
            MPMediaItemPropertyAlbumTitle: radioAlbum,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time.isFinite ? max(0, time) : 0
        ]
    }

    private func clearNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        if center.nowPlayingInfo?[MPMediaItemPropertyAlbumTitle] as? String == radioAlbum {
            center.nowPlayingInfo = nil
        }
    }

    func stop() {
        revealed.removeAll()
        resetPlayback()
    }

    private func resetPlayback() {
        work?.cancel()
        sweep?.stop()
        if station != nil { player.stop(); clearNowPlaying() }
        station = nil
        current = nil
        playing = false
        loading = false
        message = nil
        remaining = []
    }

    func tune(_ source: Station, tracks: [Track], startingAt selection: Track? = nil) {
        resetPlayback()
        guard !SongCollector.shared.isListening else {
            message = String(localized: "Stop scanning before tuning in.")
            return
        }
        LastDiscoveryPlayer.shared.stop()
        NotificationCenter.default.post(name: .stopForegroundSongPreview, object: self)
        station = source
        if let selection, let index = tracks.firstIndex(where: { $0.id == selection.id }) {
            remaining = Array(tracks[index...]) + Array(tracks[..<index])
        } else {
            remaining = tracks.shuffled()
        }
        advance(requested: selection != nil, tuning: true)
    }

    func advance(requested: Bool = false, tuning: Bool = false) {
        work?.cancel()
        player.stop()
        clearNowPlaying()
        current = nil
        playing = false
        loading = true
        message = String(localized: "Checking Apple Music access…")
        work = Task {
            do {
                guard await MusicAuthorization.request() == .authorized else {
                    try Task.checkCancellation()
                    loading = false
                    message = String(localized: "Allow Apple Music access in Settings to listen.")
                    return
                }
                try Task.checkCancellation()
                message = String(localized: "Checking your Apple Music subscription…")
                let subscription = try await MusicSubscription.current
                try Task.checkCancellation()
                guard subscription.canPlayCatalogContent else {
                    loading = false
                    message = String(localized: "Full songs require an Apple Music subscription.")
                    return
                }
                if tuning, let url = Bundle.main.url(forResource: "fm-tuning", withExtension: "wav") {
                    sweep = try? AVAudioPlayer(contentsOf: url)
                    sweep?.play()
                }
                message = String(localized: "Finding a playable song…")
                while !remaining.isEmpty {
                    let track = remaining.removeFirst()
                    let song = try await resolve(track)
                    try Task.checkCancellation()
                    guard let song else {
                        if requested {
                            sweep?.stop()
                            loading = false
                            message = String(localized: "This recording is unavailable on Apple Music.")
                            return
                        }
                        continue
                    }
                    sweep?.stop()
                    message = String(localized: "Starting playback…")
                    publishNowPlaying(track, rate: 0)
                    player.queue = [song]
                    player.state.repeatMode = MusicPlayer.RepeatMode.none
                    try await player.play()
                    try Task.checkCancellation()
                    message = nil
                    current = track
                    loading = false
                    playing = true
                    refreshNowPlaying()
                    monitor()
                    return
                }
                sweep?.stop()
                loading = false
                message = String(localized: "No more playable tracks on this station.")
            } catch {
                guard !Task.isCancelled else { return }
                clearNowPlaying()
                sweep?.stop()
                loading = false
                message = String(localized: "Apple Music couldn’t start. \(error.localizedDescription)")
            }
        }
    }

    private func monitor() {
        work = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                let state = player.state.playbackStatus
                if state == .stopped { advance(); return }
                if playing != (state == .playing) {
                    playing = state == .playing
                    refreshNowPlaying()
                }
            }
        }
    }

    func toggle() {
        if playing { player.pause() }
        else {
            work?.cancel()
            work = Task {
                do { try await player.play() }
                catch {
                    guard !Task.isCancelled else { return }
                    message = String(localized: "Playback interrupted. Try again.")
                }
                if !Task.isCancelled { monitor() }
            }
        }
    }
}
