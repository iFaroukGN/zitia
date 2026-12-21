import Combine
import CoreSpotlight

import SwiftUI
import AppIntents
import ShazamKit
import AVFAudio
import AVFoundation
import MusicKit
import StoreKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@MainActor enum PreviewCatalog {
    static func matchingSongs(title: String, artist: String) async throws -> [Song] {
        var search = MusicCatalogSearchRequest(term: "\(title) \(artist)", types: [Song.self])
        search.limit = 25
        let response = try await search.response()
        func normalized(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        return response.songs.filter {
            normalized($0.title) == normalized(title) && normalized($0.artistName) == normalized(artist)
        }
    }
}

@MainActor final class PreviewAudioSession {
    private var ownsAudioSession = false
    #if os(iOS) || os(visionOS)
    // Serialize session transitions so a late deactivation cannot interrupt a new preview.
    private static var audioSessionTransition: Task<Void, Never>?

    static func waitForTransitions() async {
        await audioSessionTransition?.value
    }
    #endif

    func activate() async throws {
        if DialPlayer.shared.station != nil { DialPlayer.shared.stop() }
        #if os(iOS) || os(visionOS)
        let previousTransition = Self.audioSessionTransition
        ownsAudioSession = true
        let activation = Task { @MainActor in
            await previousTransition?.value
            try Task.checkCancellation()
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .default)
            try audioSession.setActive(true)
            return true
        }
        Self.audioSessionTransition = Task { _ = try? await activation.value }
        guard try await activation.value else { throw CocoaError(.userCancelled) }
        #endif
    }

    func deactivate() {
        #if os(iOS) || os(visionOS)
        if ownsAudioSession {
            ownsAudioSession = false
            let previousTransition = Self.audioSessionTransition
            Self.audioSessionTransition = Task { @MainActor in
                await previousTransition?.value
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        #endif
    }
}

@MainActor private final class PreviewPlayer: ObservableObject {
    @Published var status = ""
    @Published var errorMessage: String?
    @Published var isLoading = false
    @Published var isPlaying = false
    @Published var songDetails: String?
    @Published var musicURL: URL?
    private var player: AVPlayer?
    private var playbackObserver: AnyCancellable?
    private var finishedObserver: AnyCancellable?
    private var timeControlObserver: AnyCancellable?
    private var failureObserver: AnyCancellable?
    private var interruptionObserver: AnyCancellable?
    private var backgroundPreviewObserver: AnyCancellable?
    private let session = PreviewAudioSession()
    private var request: Task<Void, Never>?

    init() {
        backgroundPreviewObserver = NotificationCenter.default.publisher(for: .stopForegroundSongPreview)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.stop() }
    }

    private func updateDetails(from song: Song) {
        musicURL = song.url
        var details: [String] = []
        if let genre = song.genreNames.first, !genre.isEmpty { details.append(genre) }
        if let date = song.releaseDate { details.append(String(Calendar.current.component(.year, from: date))) }
        if let duration = song.duration, duration.isFinite, duration > 0, duration < 86400 {
            let seconds = Int(duration.rounded())
            details.append(String(format: String(localized: "Full song %d:%02d"), seconds / 60, seconds % 60))
        }
        songDetails = details.isEmpty ? nil : details.joined(separator: " · ")
    }

    func loadDetails(title: String, artist: String) async {
        guard MusicAuthorization.currentStatus == .authorized else { return }
        guard let songs = try? await PreviewCatalog.matchingSongs(title: title, artist: artist), !Task.isCancelled,
              let song = songs.first(where: { $0.previewAssets?.first?.url != nil }) ?? songs.first else { return }
        updateDetails(from: song)
    }

    func play(title: String, artist: String, onArtwork: @escaping (URL) -> Void) {
        LastDiscoveryPlayer.shared.stop()
        stop()
        isLoading = true
        status = String(localized: "Looking for a preview…")
        request = Task {
            guard await MusicAuthorization.request() == .authorized else {
                guard !Task.isCancelled else { return }
                finish(message: String(localized: "Apple Music access is needed for previews."), isError: true)
                return
            }
            do {
                let matches = try await PreviewCatalog.matchingSongs(title: title, artist: artist)
                guard !Task.isCancelled else { return }
                let previewSong = matches.first { $0.previewAssets?.first?.url != nil }
                if let song = previewSong ?? matches.first { updateDetails(from: song) }
                if let artwork = (previewSong ?? matches.first)?.artwork?.url(width: 600, height: 600) {
                    onArtwork(artwork)
                }
                guard let song = previewSong, song.url != nil, let url = song.previewAssets?.first?.url else {
                    finish(message: String(localized: "No matching preview is available. Try opening the song in Apple Music."), isError: true)
                    return
                }
                try await session.activate()
                try Task.checkCancellation()
                let item = AVPlayerItem(url: url)
                let player = AVPlayer(playerItem: item)
                self.player = player
                playbackObserver = item.publisher(for: \.status).receive(on: RunLoop.main).sink { [weak self] itemStatus in
                    guard let self else { return }
                    if itemStatus == .failed {
                        self.finish(message: String(localized: "Couldn't play this preview. Try Apple Music instead."), isError: true)
                    }
                }
                timeControlObserver = player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main).sink { [weak self] state in
                    guard let self, self.player != nil else { return }
                    switch state {
                    case .playing:
                        self.isLoading = false
                        self.isPlaying = true
                        self.status = String(localized: "Playing preview")
                    case .waitingToPlayAtSpecifiedRate:
                        self.isLoading = true
                        self.isPlaying = false
                        self.status = String(localized: "Buffering preview…")
                    case .paused:
                        break
                    @unknown default:
                        break
                    }
                }
                finishedObserver = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                    .receive(on: RunLoop.main).sink { [weak self] _ in
                        self?.finish(message: String(localized: "Preview finished"))
                    }
                failureObserver = NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
                    .receive(on: RunLoop.main).sink { [weak self] _ in
                        self?.finish(message: String(localized: "Couldn't play this preview. Try Apple Music instead."), isError: true)
                    }
                #if os(iOS) || os(visionOS)
                interruptionObserver = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                    .receive(on: RunLoop.main).sink { [weak self] notification in
                        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                              raw == AVAudioSession.InterruptionType.began.rawValue else { return }
                        self?.finish(message: String(localized: "Preview interrupted. Tap play to try again."))
                    }
                #endif
                status = String(localized: "Buffering preview…")
                player.play()
            } catch {
                guard !Task.isCancelled else { return }
                finish(message: String(localized: "Couldn't load a preview. Check your connection and try again."), isError: true)
            }
        }
    }
    private func finish(message: String, isError: Bool = false) {
        stop()
        status = message
        if isError { errorMessage = message }
    }
    func stop() {
        request?.cancel(); request = nil
        playbackObserver = nil; timeControlObserver = nil
        finishedObserver = nil; failureObserver = nil; interruptionObserver = nil
        player?.pause(); player = nil
        session.deactivate()
        isLoading = false; isPlaying = false; status = ""; errorMessage = nil
    }
}

private struct PreviewControl: View {
    let title: String
    let artist: String
    var onArtwork: (URL) -> Void = { _ in }
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var player = PreviewPlayer()
    var body: some View {
        VStack(spacing: 12) {
            if let details = player.songDetails {
                Text(details)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
            Button {
                if player.isPlaying || player.isLoading { player.stop() }
                else { player.play(title: title, artist: artist, onArtwork: onArtwork) }
            } label: {
                HStack(spacing: 9) {
                    if player.isLoading {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: player.isPlaying ? "stop.fill" : "play.fill")
                    }
                    Text(player.isPlaying || player.isLoading ? String(localized: "Stop preview") : String(localized: "Play preview"))
                }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 200, height: 54)
                .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying || player.isLoading ? String(localized: "Stop preview") : String(localized: "Play preview"))
            if let url = player.musicURL {
                Link("Open in Apple Music", destination: url)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .task(id: "\(title)\u{1F}\(artist)") {
            await player.loadDetails(title: title, artist: artist)
        }
        .alert("Preview unavailable", isPresented: Binding(
            get: { player.errorMessage != nil },
            set: { if !$0 { player.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { player.errorMessage = nil }
        } message: {
            Text(player.errorMessage ?? "")
        }
        .onDisappear { player.stop() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { player.stop() } }
    }
}

// Artwork is drawn in SwiftUI so it stays crisp at every cover size.
private struct StationCoverStyle {
    let color: Color
    let ink: Color
    let motif: String
    let caption: String
    let number: String

    static let designs: [String: StationCoverStyle] = [
        "emotion-98-3": .init(color: Color(red: 0.89, green: 0.31, blue: 0.38), ink: Color(red: 0.28, green: 0.06, blue: 0.17), motif: "heart.fill", caption: String(localized: "THE HEART OF THE DIAL"), number: "01"),
        "gloriana-blues-radio": .init(color: Color(red: 0.86, green: 0.62, blue: 0.34), ink: Color(red: 0.20, green: 0.19, blue: 0.19), motif: "guitars.fill", caption: String(localized: "THE BLUES LIVES HERE"), number: "02"),
        "honey-fm": .init(color: Color(red: 0.92, green: 0.65, blue: 0.28), ink: Color(red: 0.30, green: 0.14, blue: 0.12), motif: "sparkles", caption: String(localized: "SLOW IT DOWN"), number: "03"),
        "kaleidoscope-fm": .init(color: Color(red: 0.71, green: 0.47, blue: 0.87), ink: Color(red: 0.17, green: 0.13, blue: 0.36), motif: "circle.hexagongrid.fill", caption: String(localized: "A DIFFERENT FREQUENCY"), number: "04"),
        "leonida-jazz-radio": .init(color: Color(red: 0.50, green: 0.70, blue: 0.57), ink: Color(red: 0.10, green: 0.22, blue: 0.19), motif: "music.note", caption: String(localized: "AFTER HOURS"), number: "05"),
        "radio-la-ola": .init(color: Color(red: 0.91, green: 0.45, blue: 0.26), ink: Color(red: 0.30, green: 0.10, blue: 0.12), motif: "water.waves", caption: String(localized: "FEEL THE RHYTHM"), number: "06"),
        "radio-on-u": .init(color: Color(red: 0.73, green: 0.74, blue: 0.33), ink: Color(red: 0.14, green: 0.22, blue: 0.17), motif: "waveform", caption: String(localized: "TRANSMITTING SOUND"), number: "07"),
        "stockyard-fm": .init(color: Color(red: 0.79, green: 0.77, blue: 0.46), ink: Color(red: 0.16, green: 0.19, blue: 0.15), motif: "bolt.fill", caption: String(localized: "AFTER DARK"), number: "08"),
        "symphony-fm": .init(color: Color(red: 0.84, green: 0.79, blue: 0.64), ink: Color(red: 0.21, green: 0.20, blue: 0.25), motif: "music.quarternote.3", caption: String(localized: "IN FULL COLOUR"), number: "09"),
        "the-vault-radio": .init(color: Color(red: 0.69, green: 0.39, blue: 0.55), ink: Color(red: 0.20, green: 0.11, blue: 0.25), motif: "key.fill", caption: String(localized: "LATE NIGHT SIGNAL"), number: "10"),
        "vice-city-rap-radio": .init(color: Color(red: 0.94, green: 0.51, blue: 0.32), ink: Color(red: 0.20, green: 0.10, blue: 0.18), motif: "mic.fill", caption: String(localized: "FROM THE CITY"), number: "11"),
        "vice-city-fm": .init(color: Color(red: 0.48, green: 0.71, blue: 0.80), ink: Color(red: 0.11, green: 0.20, blue: 0.32), motif: "sun.max.fill", caption: String(localized: "ON THE AIR"), number: "12"),
        "v-rock": .init(color: Color(red: 0.88, green: 0.34, blue: 0.24), ink: Color(red: 0.20, green: 0.11, blue: 0.13), motif: "bolt.fill", caption: String(localized: "TURN IT UP"), number: "13"),
        "worldwide-fm": .init(color: Color(red: 0.39, green: 0.68, blue: 0.66), ink: Color(red: 0.09, green: 0.20, blue: 0.22), motif: "globe.americas.fill", caption: String(localized: "AROUND THE WORLD"), number: "14"),
        "the-wipe-talk-radio": .init(color: Color(red: 0.69, green: 0.66, blue: 0.58), ink: Color(red: 0.18, green: 0.17, blue: 0.16), motif: "quote.bubble.fill", caption: String(localized: "OPEN CONVERSATION"), number: "15")
    ]
}

private struct OriginalStationArtwork: View {
    let title: String
    let style: StationCoverStyle
    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                style.color
                Circle().stroke(style.ink.opacity(0.14), lineWidth: size * 0.075)
                    .frame(width: size * 0.72, height: size * 0.72)
                    .offset(x: size * 0.27, y: -size * 0.19)
                Image(systemName: style.motif)
                    .font(.system(size: size * 0.30, weight: .bold))
                    .foregroundStyle(style.ink.opacity(0.85))
                    .rotationEffect(.degrees(-12))
                    .position(x: size * 0.74, y: size * 0.32)
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Text(style.number)
                    }
                    .font(.system(size: max(size * 0.047, 7), weight: .bold, design: .monospaced))
                    .tracking(size * 0.003)
                    Spacer(minLength: size * 0.12)
                    Rectangle().frame(width: size * 0.13, height: max(size * 0.015, 2)).padding(.bottom, size * 0.05)
                    Text(title.uppercased())
                        .font(.system(size: size * 0.115, weight: .black, design: .rounded))
                        .lineLimit(3).minimumScaleFactor(0.6)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(style.caption)
                        .font(.system(size: max(size * 0.045, 7), weight: .bold, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.top, size * 0.04)
                }.foregroundStyle(style.ink).padding(size * 0.085)
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
        .accessibilityHidden(true)
    }
}

// Original generated covers keep the catalogue visually distinct without bundling third-party art.
private struct RecordPattern: View {
    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: size * 0.10)
                    .frame(width: size * 0.65, height: size * 0.65)
                Circle().fill(.white.opacity(0.12))
                    .frame(width: size * 0.09, height: size * 0.09)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

struct RecordCover: View {
    let title: String
    let subtitle: String
    let seed: String
    var artworkURL: URL? = nil
    var locked = false
    var coverAssetName: String? = nil
    var coverLogoAssetName: String? = nil

    private func bundledImage(named name: String?) -> Image? {
        guard let name, !name.isEmpty else { return nil }
        #if canImport(UIKit)
        guard let image = UIImage(named: name) else { return nil }
        return Image(uiImage: image)
        #elseif canImport(AppKit)
        guard let image = NSImage(named: name) else { return nil }
        return Image(nsImage: image)
        #else
        return nil
        #endif
    }
    static func palette(for seed: String) -> [Color] {
        if let style = StationCoverStyle.designs[seed] {
            return [style.color, style.ink]
        }
        let palettes: [[Color]] = [
            [Color(red: 0.91, green: 0.32, blue: 0.20), Color(red: 0.39, green: 0.08, blue: 0.31)],
            [Color(red: 0.14, green: 0.50, blue: 0.49), Color(red: 0.04, green: 0.18, blue: 0.29)],
            [Color(red: 0.55, green: 0.39, blue: 0.75), Color(red: 0.18, green: 0.12, blue: 0.38)],
            [Color(red: 0.85, green: 0.53, blue: 0.20), Color(red: 0.46, green: 0.17, blue: 0.17)],
            [Color(red: 0.26, green: 0.42, blue: 0.68), Color(red: 0.13, green: 0.15, blue: 0.35)],
            [Color(red: 0.65, green: 0.31, blue: 0.40), Color(red: 0.22, green: 0.12, blue: 0.32)]
        ]
        let index = seed.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % palettes.count }
        return palettes[index]
    }
    var body: some View {
        GeometryReader { coverBounds in
        ZStack {
            LinearGradient(colors: Self.palette(for: seed), startPoint: .topLeading, endPoint: .bottomTrailing)
            RecordPattern()
            if locked {
                Color.black.opacity(0.42)
                Image(systemName: "lock.fill")
                    .font(.system(size: min(coverBounds.size.width, coverBounds.size.height) * 0.33, weight: .bold))
                    .foregroundStyle(.white)
            }
            if !locked, coverAssetName == nil, let style = StationCoverStyle.designs[seed] {
                OriginalStationArtwork(title: title, style: style)
            }
            if !locked, let bundledCover = bundledImage(named: coverAssetName) {
                if let logo = bundledImage(named: coverLogoAssetName) {
                    bundledCover.resizable().scaledToFill()
                    GeometryReader { proxy in
                        logo.resizable().scaledToFit()
                            .frame(width: proxy.size.width * 0.72, height: proxy.size.height * 0.6)
                            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    }
                } else {
                    bundledCover.resizable().scaledToFit()
                        .frame(width: coverBounds.size.width, height: coverBounds.size.height)
                        .background {
                            bundledCover.resizable().scaledToFill().blur(radius: 24)
                        }
                }
            } else if !locked, let artworkURL {
                AsyncImage(url: artworkURL) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }
        .frame(width: coverBounds.size.width, height: coverBounds.size.height)
        .clipped()
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
    }
}

// Both the library and detail screen use one cover implementation.
struct StationCover: View {
    let station: Station
    let label: String
    var body: some View {
        RecordCover(title: station.name, subtitle: label, seed: station.id,
                    coverAssetName: station.coverAssetName,
                    coverLogoAssetName: station.coverLogoAssetName)
    }
}

#if canImport(UIKit)
// Hosting the UIKit button directly avoids SwiftUI's Menu presentation path.
private struct StationFilterMenu: UIViewRepresentable {
    @Binding var discoveredOnly: Bool
    @Binding var alphabetical: Bool

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "line.3.horizontal.decrease"), for: .normal)
        button.tintColor = UIColor(named: "AccentColor")
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = String(localized: "Filter and sort songs")
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        let showAction = UIAction(title: String(localized: "Discovered only"), image: UIImage(systemName: "checkmark.circle"),
                                  state: discoveredOnly ? .on : .off) { _ in
            withoutAnimation { discoveredOnly.toggle() }
        }
        let sortAction = UIAction(title: String(localized: "Sort alphabetically"), image: UIImage(systemName: "textformat.abc"),
                                  state: alphabetical ? .on : .off) { _ in
            withoutAnimation { alphabetical.toggle() }
        }
        button.menu = UIMenu(children: [showAction, sortAction])
    }
    private func withoutAnimation(_ update: () -> Void) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, update)
    }
}
#endif

private struct HuntSummary: View {
    let hunt: StationHunt
    let ids: Set<String>
    var tracks: [Track]? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let complete = ids.count >= StationHunt.goal
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Weekly station hunt", systemImage: complete ? "checkmark.circle.fill" : "radio")
                    .font(.headline)
                Spacer(minLength: 4)
                if tracks == nil {
                    Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                }
            }
            HStack(spacing: 12) {
                if tracks == nil && !textSize.isAccessibilitySize {
                    StationCover(station: hunt.station, label: String(localized: "RADIO"))
                        .frame(width: 56, height: 56)
                }
                VStack(alignment: .leading, spacing: 5) {
                    if complete {
                        Text(hunt.station.name).font(.subheadline.bold())
                    } else {
                        Text("Scan \(StationHunt.goal) different songs from \(hunt.station.name).")
                    }
                    Text(complete ? String(localized: "Hunt complete · New hunt next week") :
                            String(localized: "\(ids.count) of \(StationHunt.goal) collected · Resets next week"))
                        .font(.caption.weight(.medium)).foregroundStyle(.primary.opacity(0.82))
                }
            }
            HStack(spacing: 6) {
                ForEach(0..<StationHunt.goal, id: \.self) { index in
                    Capsule().fill(index < ids.count ? Color.accentColor : Color.primary.opacity(0.2))
                        .frame(height: 6)
                }
            }
            .accessibilityHidden(true)
            if let tracks {
                ForEach(tracks.filter { ids.contains($0.id) }) { track in
                    Label {
                        VStack(alignment: .leading) {
                            Text(track.title).font(.subheadline.bold())
                            Text(track.artist).font(.caption).foregroundStyle(.primary.opacity(0.82))
                        }
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                    }
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(16)
        .background(tracks == nil ? Color.black.opacity(0.32) : Color.primary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 18))
        .animation(reduced ? nil : .smooth(duration: 0.28), value: ids.count)
    }
}

private struct StationDetailScreen<Destination: View>: View {
    let station: Station
    let tracks: [Track]
    let label: String
    @ObservedObject var store: CollectionStore
    @ViewBuilder var destination: (Track) -> Destination
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showDiscoveredOnly = false
    @State private var dial: DialRoute?
    @State private var alphabetical = false

    private var eligible: [Track] { tracks.filter { $0.artistCreditType == nil } }
    private var discoveredCount: Int { eligible.filter { store.collected.contains($0.id) }.count }
    private var visibleTracks: [Track] {
        let filtered = showDiscoveredOnly ? tracks.filter { store.collected.contains($0.id) } : tracks
        return alphabetical ? filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } : filtered
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(spacing: 16) {
                    StationCover(station: station, label: label)
                        .frame(maxWidth: 280)
                        .shadow(color: .black.opacity(0.3), radius: 24, y: 12)
                    Text(station.name).font(.title.bold()).multilineTextAlignment(.center)
                    Text(label).font(.caption.weight(.bold)).tracking(1.6).foregroundStyle(.secondary)
                    if !eligible.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: "square.stack.3d.up.fill")
                            Text("\(discoveredCount) / \(eligible.count) discovered").fontWeight(.semibold)
                        }
                        .font(.subheadline).foregroundStyle(.black)
                        .padding(.horizontal, 22).padding(.vertical, 13)
                        .background(.white, in: Capsule())
                        ProgressView(value: Double(discoveredCount), total: Double(eligible.count))
                            .tint(.accentColor).frame(maxWidth: 230)
                            .accessibilityLabel("Collection progress")
                    } else {
                        Text(String(localized: "Talk radio")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity).padding(.top, 12)

                if !tracks.isEmpty {
                    Button { dial = DialRoute(source: station) } label: {
                        Label("Radio dial", systemImage: "radio.fill").font(.headline)
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                }
                if station.isRadio {
                    StationPassport(station: station, tracks: tracks, store: store) { dial = DialRoute(source: $0) }
                }
                TimelineView(.periodic(from: StationHunt.epoch, by: StationHunt.weekLength)) { context in
                    if let hunt = store.hunt(on: context.date), hunt.station.id == station.id {
                        HuntSummary(hunt: hunt, ids: hunt.tracks(in: store.huntProgress), tracks: tracks)
                    }
                }
                if tracks.isEmpty {
                    Text("No song playlist is listed for this talk station.")
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(station.kind == "album" ? String(localized: "Tracks") : String(localized: "Songs")).font(.title2.bold())
                        Text("Collect songs as you discover them.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if tracks.contains(where: { $0.artistCreditType != nil }) {
                        Text("Some credited pieces need recording information before they can be collected.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if visibleTracks.isEmpty {
                        Text("No discovered songs yet.").foregroundStyle(.secondary).padding(.vertical, 12)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(visibleTracks) { track in
                            if store.collected.contains(track.id) {
                                NavigationLink { destination(track) } label: { songRow(track) }.buttonStyle(CoverPressStyle())
                            } else {
                                Button { dial = DialRoute(source: station, track: track) } label: { songRow(track) }
                                    .buttonStyle(CoverPressStyle()).accessibilityHint("Play a mystery track with Apple Music")
                            }
                            Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 0.5).padding(.leading, 66)
                        }
                    }
                    // Filtering and sorting replace or reorder many rows at once.
                    // Avoid animating those changes alongside the system menu.
                    .transaction { transaction in
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 32)
            .foregroundStyle(.primary)
        }
        .sheet(item: $dial) { RadioDial(store: store, route: $0) }
        .modifier(CatalogueBackdrop(tint: RecordCover.palette(for: station.id)[1]))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                #if canImport(UIKit)
                StationFilterMenu(discoveredOnly: $showDiscoveredOnly, alphabetical: $alphabetical)
                    .frame(width: 44, height: 44)
                #else
                Menu {
                    Toggle(String(localized: "Discovered only"), isOn: $showDiscoveredOnly)
                    Toggle(String(localized: "Sort alphabetically"), isOn: $alphabetical)
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                .accessibilityLabel(String(localized: "Filter and sort songs"))
                #endif
            }
        }
    }
    private func songRow(_ track: Track) -> some View {
        let unlocked = store.collected.contains(track.id)
        let artwork = store.foundSongs.first(where: { $0.catalogueTrackID == track.id })?.artworkURL
        return HStack(spacing: 13) {
            RecordCover(title: track.title, subtitle: track.artist, seed: track.id,
                        artworkURL: artwork, locked: !unlocked)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(unlocked ? track.title : String(localized: "Undiscovered track"))
                    .font(.subheadline.weight(.semibold)).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                Text(unlocked ? track.artist : String(localized: "Play mystery track · Apple Music"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(textSize.isAccessibilitySize ? nil : 1)
            }
            Spacer()
            if unlocked { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary) }
        }.multilineTextAlignment(.leading).padding(.vertical, 10).contentShape(Rectangle())
    }
}

enum RadioPrint {
    // Colors sampled from the bundled Dirty South Classics, Flash FM and Cocoteo posters.
    static let midnight = Color(red: 12/255, green: 27/255, blue: 52/255)
    static let paper = Color(red: 252/255, green: 246/255, blue: 251/255)
    static let blush = Color(red: 239/255, green: 226/255, blue: 238/255)
    static let coral = Color(red: 1, green: 101/255, blue: 111/255)
    static let amber = Color(red: 1, green: 162/255, blue: 56/255)
}

struct CatalogueBackdrop: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let tint: Color

    func body(content: Content) -> some View {
        content
            .background {
                LinearGradient(colors: scheme == .dark ? [tint, RadioPrint.midnight, .black] : [RadioPrint.blush, RadioPrint.paper, .white],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(scheme, for: .navigationBar, .tabBar)
    }
}

private struct FeaturedStations<Heading: View, Card: View>: View {
    let stations: [Station]
    @ViewBuilder let heading: () -> Heading
    @ViewBuilder let card: (Station) -> Card
    @State private var focusedID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let index = stations.firstIndex { $0.id == focusedID } ?? 0
        let reduced = reduceMotion
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                heading()
                Spacer()
                if stations.count > 1 {
                    Text("\(index + 1) / \(stations.count)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(stations) { station in
                        card(station)
                            .containerRelativeFrame(.horizontal) { width, _ in
                                min(textSize.isAccessibilitySize ? 400 : 300, width * 0.84)
                            }
                            .scrollTransition(.interactive, axis: .horizontal) { view, phase in
                                view.scaleEffect(reduced || phase.isIdentity ? 1 : 0.96)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $focusedID, anchor: .leading)
        }
    }
}

struct ContentView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    @ObservedObject private var store = CollectionStore.shared
    @StateObject private var diary = RadioDiary()
    @StateObject private var huntReminder = WeeklyHuntReminder()
    @ObservedObject private var collector = SongCollector.shared
    @AppStorage("siriOnboardingSeen") private var siriOnboardingSeen = false
    @State private var showsSiriOnboarding = false
    private struct DiarySong: Identifiable {
        let id: String
        let title: String
        let artist: String
    }
    @State private var diarySong: DiarySong?
    private var isListening: Bool { collector.isListening }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var message: String? { collector.message }
    @State private var recognitionPosition = ScrollPosition(edge: .top)
    @State private var scannedSongID: String?

    @State private var stationSearch = ""
    @State private var collectionSearch = ""
    @AppStorage("collectionSpotlightTipSeen") private var spotlightTipSeen = false
    @State private var showingSpotlightTip = false
    private struct CollectionRoute: Hashable {
        let id: String
        let fromGrid: Bool
    }
    @Namespace private var collectionCovers
    @Namespace private var stationCovers
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var collectionPath: [CollectionRoute] = []
    @State private var collectionNavigationID = UUID()
    @AppStorage("weeklyHuntPermissionPromptSeen") private var reminderPromptSeen = false
    @State private var showsReminderAlert = false
    @State private var reminderAlertError: String?
    private enum Tab { case home, stations, collection }
    @State private var selectedTab = Tab.home
    @State private var homeNavigationID = UUID()
    @State private var clueDiscovery: ClueDiscovery?
    @State private var pendingReview: UUID?

    private var canRequestCollectionReview: Bool {
        scenePhase == .active && selectedTab == .home && !isListening &&
            !showsSiriOnboarding && !showsReminderAlert && diarySong == nil && clueDiscovery == nil
    }

    var body: some View {
        Group {
            if let discovery = clueDiscovery {
                ClueGameView(initial: discovery, discoveries: (store.catalogue?.tracks ?? [])
                    .compactMap { clueDiscovery(for: $0) }
                    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
                        selectedTab = .collection
                        clueDiscovery = nil
                    }
            } else {
                TabView(selection: $selectedTab) {
                    NavigationStack { homeView }
                        .id(homeNavigationID)
                        .tabItem { Label("Home", systemImage: "house.fill") }.tag(Tab.home)
                    NavigationStack { stationsView.navigationTitle("Stations") }
                        .tabItem { Label("Stations", systemImage: "radio") }.tag(Tab.stations)
                    NavigationStack(path: $collectionPath) {
                        collectionView.navigationTitle("Collection")
                            .navigationDestination(for: CollectionRoute.self) { route in
                                if let song = store.collectionSongs.first(where: { $0.id == route.id }) {
                                    Group {
                                        if let track = song.track { trackDetail(track) }
                                        else if let discovery = song.discovery { foundSongDetail(discovery) }
                                    }
                                    .coverTransition(id: route.fromGrid ? route.id : nil, in: collectionCovers)
                                } else {
                                    ContentUnavailableView("Song unavailable", systemImage: "music.note")
                                }
                            }
                            .toolbar {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button { showsSiriOnboarding = true } label: {
                                        Label("Quick actions", systemImage: "waveform.circle")
                                    }
                                }
                                ToolbarItemGroup(placement: .topBarTrailing) {
                                    if let reviewURL = AppReview.writeReviewURL {
                                        Link(destination: reviewURL) {
                                            Label("Rate ZiTiA", systemImage: "star")
                                        }
                                    }
                                    NavigationLink { PrivacyPolicyView() } label: {
                                        Label("Privacy", systemImage: "hand.raised")
                                    }
                                }
                            }
                    }
                        .id(collectionNavigationID)
                        .tabItem { Label("Collection", systemImage: "square.stack.3d.up") }.tag(Tab.collection)
                }
                .modifier(RadioAccessory(store: store))
            }
        }
        .tint(.accentColor)
        .onReceive(NotificationCenter.default.publisher(for: .stopForegroundSongPreview)) { note in
            // A scan or Siri preview must stop radio even with the dial dismissed.
            if (note.object as? DialPlayer) !== DialPlayer.shared { DialPlayer.shared.stop() }
        }
        .sheet(item: $diarySong) { song in
            let keys = diaryKeys(for: song.id)
            let discovery = store.foundSongs.first { keys.contains($0.id) }
            let seed = song.id.hasPrefix("track:") ? String(song.id.dropFirst(6)) : song.id
            MemoryComposer(title: song.title, artist: song.artist,
                           coverSeed: seed, artworkURL: discovery?.artworkURL,
                           initialText: diary.memory(for: keys)?.text ?? "",
                           initialScreenshot: diary.screenshotData(for: diary.memory(for: keys))) { sentence, screenshot in
                try diary.save(sentence, songID: song.id, aliases: keys, screenshotData: screenshot)
            }
        }
        .sheet(isPresented: $showsSiriOnboarding, onDismiss: { siriOnboardingSeen = true }) {
            SiriOnboardingView()
        }
        .alert("A new hunt every week", isPresented: $showsReminderAlert) {
            Button("Okay") {
                Task {
                    await huntReminder.setEnabled(true)
                    if let error = huntReminder.errorMessage {
                        reminderAlertError = error
                        showsReminderAlert = true
                    }
                }
            }
            .disabled(huntReminder.isUpdating)
            Button("Not now", role: .cancel) { }
        } message: {
            Text(reminderAlertError ?? String(localized: "Get a notification when your next station hunt is ready."))
        }
        .task {
            showSiriOnboardingIfNeeded()
            await huntReminder.refresh()
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                  let song = store.collectionSongs.first(where: { $0.id == id }) else { return }
            clueDiscovery = nil
            showsSiriOnboarding = false
            showsReminderAlert = false
            collectionSearch = ""
            collectionPath = [CollectionRoute(id: song.id, fromGrid: false)]
            collectionNavigationID = UUID()
            selectedTab = .collection
        }
        .task(id: message) {
            guard message == String(localized: "Saved to Collection") || message == String(localized: "Already in Collection") else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            collector.clearMessage()
        }
        .onChange(of: collector.savedSongID) { _, id in
            guard let id else { return }
            scannedSongID = id
            if selectedTab == .home && collector.resultStatus != nil {
                if collector.resultStatus == .saved && scenePhase == .active {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) {
                    recognitionPosition.scrollTo(edge: .top)
                }
            }
        }
        .onChange(of: collector.reviewEvent) { _, event in
            pendingReview = canRequestCollectionReview ? event : nil
        }
        .onChange(of: canRequestCollectionReview) { _, canRequest in
            if !canRequest { pendingReview = nil }
        }
        .onChange(of: collector.isListening) { _, listening in
            guard !listening, scenePhase == .active, collector.savedSongID != nil,
                  collector.wasFirstCollection, !reminderPromptSeen else { return }
            Task {
                await huntReminder.refresh()
                if huntReminder.shouldOfferPermission {
                    reminderPromptSeen = true
                    reminderAlertError = nil
                    showsReminderAlert = true
                }
            }
        }
        .onChange(of: huntReminder.openHuntRequest) { _, _ in
            homeNavigationID = UUID()
            clueDiscovery = nil
            selectedTab = .home
        }
        .onChange(of: scenePhase) { _, phase in
            #if DEBUG
            if phase == .background { collector.setStressPaused(true) }
            #endif
            if phase == .background && isListening && !collector.allowsBackground { stopListening() }
            if phase == .active {
                store.spotlight.refresh(from: store)
                showSiriOnboardingIfNeeded()
                Task { await huntReminder.refresh() }
            }
        }
    }

    private func showSiriOnboardingIfNeeded() {
        guard scenePhase == .active, collectionPath.isEmpty, !siriOnboardingSeen, !showsSiriOnboarding,
              !isListening, diarySong == nil, !showsReminderAlert, clueDiscovery == nil else { return }
        showsSiriOnboarding = true
    }

    private var coverAccent: Color {
        Color(uiColor: (UIColor(named: "AccentColor") ?? .systemPurple).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
    }

    @Namespace private var homeCovers

    @ViewBuilder private func homeFeature(song: FoundSong?, station: Station?) -> some View {
        let track = song.flatMap { catalogueTrack(for: $0) }
        let title = track?.title ?? song?.title ?? String(localized: "Your first discovery")
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) :
            AnyLayout(HStackLayout(spacing: 16))
        VStack(alignment: .leading, spacing: 16) {
            if let song {
                NavigationLink {
                    discoveryDetail(song, track: track)
                        .coverTransition(id: song.id, in: homeCovers)
                } label: {
                    layout {
                        RecordCover(title: title, subtitle: song.artist, seed: song.id, artworkURL: song.artworkURL)
                            .frame(width: 108, height: 108)
                            .matchedTransitionSource(id: song.id, in: homeCovers)
                            .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(song.id == scannedSongID ? "Last scan" : "Latest discovery")
                                .textCase(.uppercase).tracking(1).font(.caption.bold()).foregroundStyle(RadioPrint.blush)
                            Text(title).font(.title2.bold()).lineLimit(textSize.isAccessibilitySize ? nil : 3)
                            Text(song.artist).font(.subheadline).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(CoverPressStyle())
                Divider().overlay(.white.opacity(0.25))
                ViewThatFits(in: .horizontal) {
                    HStack {
                        stationCredit(for: track)
                        Spacer(minLength: 4)
                        memoryButton(id: track.map { "track:" + $0.id } ?? song.id, title: title, artist: song.artist)
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 10) {
                        stationCredit(for: track)
                        memoryButton(id: track.map { "track:" + $0.id } ?? song.id, title: title, artist: song.artist)
                    }
                }.font(.subheadline).tint(.white)
            } else if let station {
                NavigationLink {
                    stationPage(station, tracks: stationTracks(station), label: String(localized: "RADIO"))
                } label: {
                    layout {
                        VStack(alignment: .leading, spacing: 9) {
                            Text(title).font(.title2.bold())
                            Text("Hear a song in GTA VI? Tap Collect this song below to save it here.")
                                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            Label("Explore \(station.name)", systemImage: "arrow.up.right.circle.fill")
                                .font(.subheadline.bold()).padding(.top, 4)
                        }
                        StationCover(station: station, label: "RADIO").frame(width: 112, height: 112)
                            .rotationEffect(.degrees(6)).shadow(radius: 9, y: 6)
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                }
            }
        }
        .multilineTextAlignment(.leading).padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let colors = RecordCover.palette(for: station?.id ?? song?.id ?? "flash-fm")
            LinearGradient(colors: [colors[1], RadioPrint.midnight], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay {
                    if let art = station?.coverAssetName {
                        GeometryReader { proxy in
                            Image(art).resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height)
                                .blur(radius: 24).opacity(0.32).accessibilityHidden(true)
                        }
                    }
                }.overlay(.black.opacity(0.25))
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.14)))
        .padding(.horizontal, 20)
    }

    private func homeGoals(_ medals: [StationMastery], song: FoundSong?) -> some View {
        let recentIDs = song.flatMap { catalogueTrack(for: $0) }?.stationIds ?? []
        let unlocked = medals.first { medal in
            song?.id == scannedSongID && collector.resultStatus == .saved &&
            recentIDs.contains(medal.id) && medal.earned.last?.required(medal.total) == medal.count
        }
        let closest = medals.filter { $0.count > 0 && $0.next != nil }.min {
            ($0.next?.required($0.total) ?? 0) - $0.count < ($1.next?.required($1.total) ?? 0) - $1.count
        }
        return Group {
            if let medal = unlocked ?? closest,
               let rank = unlocked == nil ? medal.next : medal.earned.last {
                NavigationLink {
                    MasteryDetail(mastery: medal)
                } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        Label(unlocked != nil ? "Award unlocked" : "Next award", systemImage: "trophy.fill")
                            .font(.caption.bold()).textCase(.uppercase).tracking(1).foregroundStyle(RadioPrint.amber)
                            .symbolEffect(.bounce, options: .nonRepeating, isActive: !reduceMotion && unlocked != nil)
                        HStack {
                            Text("\(rank.name) · \(medal.station.name)").font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        if unlocked == nil {
                            let remaining = rank.required(medal.total) - medal.count
                            ProgressView(value: Double(medal.count), total: Double(rank.required(medal.total)))
                            Text(remaining == 1 ? String(localized: "1 song to go") : String(localized: "\(remaining) songs to go"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.multilineTextAlignment(.leading).padding(16)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
                .id(unlocked?.id)
                .transition(reduceMotion ? AnyTransition.opacity : .scale(scale: 0.96).combined(with: .opacity))
                .buttonStyle(CoverPressStyle()).padding(.horizontal, 20)
            }
        }
    }

    private var homeView: some View {
        let history = RadioRecap.discoveries(store.foundSongs, now: Date()).reversed()
        let song = store.foundSongs.first { $0.id == scannedSongID } ?? history.first ?? store.foundSongs.first
        let stations = store.catalogue?.stations ?? []
        let station = song.flatMap { radioStations(for: catalogueTrack(for: $0)).first }
            ?? stations.first { $0.id == lastDialStation && $0.isRadio } ?? stations.first
        let earlier = history.filter { $0.id != song?.id }.prefix(3)
        let medals = StationMastery.gallery(store.catalogue, collected: store.collected)
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                TimelineView(.everyMinute) { context in HomeGreeting(date: context.date) }
                homeFeature(song: song, station: station)
                if let catalogue = store.catalogue {
                    HomeRadio(catalogue: catalogue, history: Array(history.prefix(12)), collected: store.collected) {
                        selectedTab = .stations
                    }
                }
                if medals.contains(where: { $0.count > 0 }) {
                    homeGoals(medals, song: song)
                        .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.12), value: scannedSongID)
                }
                TimelineView(.periodic(from: StationHunt.epoch, by: StationHunt.weekLength)) { _ in
                    let now = Date()
                    let weeks = mixtapeWeeks(on: now)
                    VStack(alignment: .leading, spacing: 12) {
                        Divider().padding(.bottom, 6)
                        printHeading(String(localized: "This week"))
                        if let hunt = store.hunt(on: now) { weeklyHuntCard(hunt) }
                        NavigationLink {
                            WeeklyMixtapeScreen(weeks: weeks)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "square.stack.fill").font(.title2).foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Your week on the radio").font(.headline)
                                    if let week = weeks.first {
                                        Text(week.songs.isEmpty ? week.dateLabel : String(localized: "\(week.songs.count) discoveries · \(week.dateLabel)"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }.padding(16).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }.padding(.horizontal, 20)
                }
                if let catalogue = store.catalogue {
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        ForEach([true, false], id: \.self) { daily in
                            NavigationLink {
                                SoloQuizView(catalogue: catalogue, daily: daily)
                                    .onAppear { if isListening { stopListening() } }
                            } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    Image(systemName: daily ? "calendar" : "headphones").font(.title2).foregroundStyle(.tint)
                                    Text(daily ? "Daily Challenge" : "Guess the Song").font(.headline)
                                        .multilineTextAlignment(.leading)
                                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                            }
                        }
                    }.padding(.horizontal, 20)
                }
                if !earlier.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(song == nil ? String(localized: "Recent discoveries") : String(localized: "Earlier discoveries")).font(.title2.bold())
                        ForEach(earlier) { previous in
                            let track = catalogueTrack(for: previous)
                            let title = track?.title ?? previous.title
                            VStack(alignment: .leading, spacing: 4) {
                                NavigationLink {
                                    discoveryDetail(previous, track: track)
                                } label: {
                                    HStack(spacing: 12) {
                                        RecordCover(title: title, subtitle: previous.artist, seed: previous.id, artworkURL: previous.artworkURL)
                                            .frame(width: 50, height: 50)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(title).font(.headline)
                                            Text(previous.artist).font(.subheadline)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.footnote.bold())
                                            .accessibilityHidden(true)
                                    }
                                    .contentShape(Rectangle())
                                }
                                let names = radioStations(for: track).map(\.name)
                                if !names.isEmpty {
                                    Label(names.joined(separator: " · "), systemImage: "radio")
                                        .font(.caption).foregroundStyle(.secondary)
                                        .padding(.leading, 62)
                                }
                            }
                        }
                    }.padding(.horizontal, 24)
                }
                #if DEBUG
                DisclosureGroup("Recognition diagnostics") {
                    VStack(spacing: 4) {
                        if !collector.stressStatus.isEmpty {
                            Text(verbatim: collector.stressStatus).font(.caption.monospacedDigit())
                        }
                        if collector.stressTask != nil {
                            Button("Stop stress test") { collector.stopStressTest() }
                        } else {
                            Button("Check microphone + Shazam · 8s") { collector.probeRecognition() }
                                .disabled(isListening)
                            Button("Full recognition · 20 scans · 30s") {
                                collector.startStressTest(fullRecognition: true)
                            }
                            .disabled(isListening || store.catalogue == nil)
                            Button("Stress test · 100 scans") { collector.startStressTest() }
                                .disabled(isListening || store.catalogue == nil)
                        }
                    }
                    .buttonStyle(.bordered).tint(.white).padding(6)
                    .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                    .onAppear { collector.setStressPaused(scenePhase != .active) }
                    .onDisappear { collector.setStressPaused(true) }
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .active { collector.setStressPaused(false) }
                    }
                }.padding(.horizontal, 20)
                #endif
            }.buttonStyle(.plain).padding(.vertical, 16)
        }
        .scrollPosition($recognitionPosition)
        .modifier(CatalogueBackdrop(tint: RecordCover.palette(for: station?.id ?? song?.id ?? "flash-fm")[1]))
        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: song?.id)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: pendingReview) {
            guard let event = pendingReview, canRequestCollectionReview else { return }
            await AppReview.requestWhenSettled(using: requestReview)
            if !Task.isCancelled, pendingReview == event { pendingReview = nil }
        }
        .onDisappear { pendingReview = nil }
    }

    private let gridColumns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    @State private var stationsPosition = ScrollPosition(edge: .top)

    @State private var dial: DialRoute?
    @AppStorage("dialLastStation") private var lastDialStation = "flash-fm"

    private var stationsView: some View {
        let query = stationSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let stations = (store.catalogue?.stations ?? []).filter {
            query.isEmpty || $0.name.localizedStandardContains(query)
        }
        let radios = stations.filter(\.isRadio)
        let featured = radios.filter { $0.featuredStationURL != nil }
        return ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if stations.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity)
                }
                if query.isEmpty, let start = stations.first(where: { $0.id == lastDialStation }) ?? radios.first {
                    Button { dial = DialRoute(source: start) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "radio.fill").font(.title2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Radio dial").font(.headline)
                                Text(start.name).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(CoverPressStyle())
                }
                if query.isEmpty && !featured.isEmpty {
                    FeaturedStations(stations: featured) {
                        printHeading(String(localized: "Featured radio"))
                    } card: { station in
                        stationLink(station, poster: true)
                    }
                }
                stationSection(String(localized: "Radio stations"),
                               stations: query.isEmpty ? radios.filter { $0.featuredStationURL == nil } : radios)
                stationSection(String(localized: "Albums"), stations: stations.filter { $0.kind == "album" })
                stationSection(String(localized: "DJ playlists"), stations: stations.filter { $0.kind == "dj_playlist" })
            }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
        }
        .sheet(item: $dial) { RadioDial(store: store, route: $0) }
        .scrollPosition($stationsPosition)
        .onChange(of: query) { stationsPosition.scrollTo(edge: .top) }
        .modifier(CatalogueBackdrop(tint: RadioPrint.midnight))
        .searchable(text: $stationSearch, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: String(localized: "Search stations, albums, playlists"))
        .scrollDismissesKeyboard(.interactively)
    }
    private func printHeading(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.title2.weight(.black)).fontWidth(.condensed).italic()
            .foregroundStyle(LinearGradient(colors: scheme == .dark ? [RadioPrint.amber, RadioPrint.coral] : [Color.accentColor, RadioPrint.midnight],
                                            startPoint: .leading, endPoint: .trailing))
            .accessibilityAddTraits(.isHeader)
    }

    private func stationSection(_ title: String, stations: [Station]) -> some View {
        return Group {
            if !stations.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    printHeading(title)
                    LazyVGrid(columns: textSize.isAccessibilitySize ? [GridItem(.flexible())] : gridColumns,
                              alignment: .leading, spacing: 22) {
                        ForEach(stations) { station in stationLink(station) }
                    }
                }
            }
        }
    }
    private func stationTracks(_ station: Station) -> [Track] {
        let tracks = store.catalogue?.tracks.filter { $0.stationIds.contains(station.id) } ?? []
        guard let order = station.trackOrder else { return tracks }
        return order.compactMap { id in tracks.first { $0.id == id } }
    }

    private func stationPage(_ station: Station, tracks: [Track], label: String) -> some View {
        StationDetailScreen(station: station, tracks: tracks, label: label, store: store) { track in
            // A station links to a song, which can link back to a station.
            AnyView(trackDetail(track))
        }
    }

    private func mixtapeWeeks(on date: Date) -> [WeeklyMixtape] {
        let week = floor(date.timeIntervalSince(StationHunt.epoch) / StationHunt.weekLength)
        let monday = StationHunt.epoch.addingTimeInterval(week * StationHunt.weekLength)
        return [0, 1].map { offset in
            let start = monday.addingTimeInterval(-Double(offset) * StationHunt.weekLength)
            let end = start.addingTimeInterval(StationHunt.weekLength)
            var seen = Set<String>()
            let songs = store.foundSongs.sorted { $0.foundAt < $1.foundAt }.filter { song in
                // Dated discoveries only. Legacy collection IDs have no reliable week.
                guard seen.insert(song.catalogueTrackID.map { "track:" + $0 } ?? song.id).inserted else { return false }
                return song.foundAt >= start && song.foundAt < end && song.foundAt <= date
            }.map { song in
                let track = catalogueTrack(for: song)
                let station = radioStations(for: track).first
                let key = track.map { "track:" + $0.id } ?? song.id
                let memory = diary.memory(for: diaryKeys(for: key))?.text ?? ""
                let lines = memory.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                return MixtapeSong(id: key, title: track?.title ?? song.title, artist: track?.artist ?? song.artist,
                    station: station?.name, artwork: station?.coverAssetName,
                    logo: station?.coverLogoAssetName, diaryLines: lines)
            }
            return WeeklyMixtape(start: start, songs: songs)
        }
    }

    @Namespace private var huntCard

    private func weeklyHuntCard(_ hunt: StationHunt) -> some View {
        NavigationLink {
            stationPage(hunt.station, tracks: stationTracks(hunt.station), label: String(localized: "RADIO"))
                .coverTransition(id: hunt.station.id, in: huntCard)
        } label: {
            HuntSummary(hunt: hunt, ids: hunt.tracks(in: store.huntProgress))
                .matchedTransitionSource(id: hunt.station.id, in: huntCard)
        }
        .buttonStyle(CoverPressStyle())
        .accessibilityHint("Opens the station track list")
    }

    private func stationLink(_ station: Station, poster: Bool = false) -> some View {
        let tracks = stationTracks(station)
        let eligible = tracks.filter { $0.artistCreditType == nil }
        let count = eligible.filter { store.collected.contains($0.id) }.count
        let songCount = eligible.count == 1 ? String(localized: "1 song") : String(localized: "\(eligible.count) songs")
        let progress = eligible.isEmpty ? String(localized: "Talk radio") :
            (count == 0 ? songCount : String(localized: "\(count) of \(eligible.count) discovered"))
        let label = station.kind == "album" ? String(localized: "ALBUM") : (station.kind == "dj_playlist" ? String(localized: "DJ PLAYLIST") : String(localized: "RADIO"))
        return NavigationLink {
            stationPage(station, tracks: tracks, label: label)
                .coverTransition(id: station.id,
                                 in: stationCovers)
        } label: {
            if poster, let art = station.coverAssetName, let logo = station.coverLogoAssetName {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.aspectRatio(0.89, contentMode: .fit)
                        .background { Image(art).resizable().scaledToFill() }
                        .clipped()
                        .overlay {
                            Image(logo).resizable().scaledToFit().padding(32)
                        }
                        .accessibilityHidden(true)
                        .matchedTransitionSource(id: station.id, in: stationCovers)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(station.name).font(.headline.weight(.heavy))
                            stationProgress(progress, count: count, total: eligible.count)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .padding(14)
                }
                .background(scheme == .dark ? Color.black : Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.18)) }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    StationCover(station: station, label: label)
                        .matchedTransitionSource(id: station.id, in: stationCovers)
                    Text(station.name).font(.subheadline.weight(.semibold)).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    stationProgress(progress, count: count, total: eligible.count)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .buttonStyle(CoverPressStyle())
    }

    private func stationProgress(_ text: String, count: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                if total > 0 && count == total {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityHidden(true)
                }
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption.monospacedDigit())
            if count > 0 {
                ProgressView(value: Double(count), total: Double(total))
                    .tint(.accentColor).accessibilityHidden(true)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: count)
            }
        }
    }

    private var collectionView: some View {
        let songs = store.collectionSongs
        let count = songs.count
        let query = collectionSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = songs.filter { $0.matches(query) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(count.formatted())
                        .font(.system(size: 78, weight: .black)).fontWidth(.condensed).italic()
                    Text(count == 1 ? String(localized: "SONG COLLECTED") : String(localized: "SONGS COLLECTED"))
                        .font(.caption.bold()).tracking(1.5)
                }
                .foregroundStyle(.white)
                .padding(22)
                .frame(maxWidth: .infinity, minHeight: 192, alignment: .bottomLeading)
                .background {
                    Image("official-cocoteo-fm-background").resizable().scaledToFill()
                        .overlay {
                            LinearGradient(colors: [.black.opacity(0.82), .clear],
                                           startPoint: .leading, endPoint: .trailing)
                        }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .combine)
                if query.isEmpty {
                    VStack(spacing: 0) {
                        NavigationLink {
                            WrappedScreen(store: store, diary: diary, scrapbook: scrapbookSongs)
                        } label: {
                            HStack {
                                Label("ZiTiA Wrapped", systemImage: "chart.bar.fill")
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }.contentShape(Rectangle())
                        }.padding(18)
                        Divider().padding(.horizontal)
                        NavigationLink {
                            MasteryGallery(store: store)
                        } label: {
                            HStack {
                                Label("Station mastery", systemImage: "trophy.fill")
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }.contentShape(Rectangle())
                        }.padding(18)
                    }.font(.headline).buttonStyle(.plain)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
                NavigationLink {
                    ScrapbookScreen(diary: diary, songs: scrapbookSongs) { song in
                        diarySong = DiarySong(id: song.id, title: song.title, artist: song.artist)
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "book.closed").font(.title2).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Scrapbook").font(.headline)
                            Text("Your songs, screenshots, and memories.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
                .buttonStyle(CoverPressStyle())
                if count > 0, selectedTab == .collection, collectionPath.isEmpty, query.isEmpty,
                   !spotlightTipSeen || showingSpotlightTip {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Find your songs with Spotlight", systemImage: "magnifyingglass")
                            .font(.headline)
                        Text("Swipe down from the middle of your Home Screen and search for a song title, artist, or radio station. Tap a ZiTiA result to open the song.")
                            .font(.subheadline)
                        Button("Got it") { showingSpotlightTip = false }
                            .buttonStyle(.bordered)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .onAppear {
                        showingSpotlightTip = true
                        spotlightTipSeen = true
                    }
                    .onDisappear { showingSpotlightTip = false }
                }
                if count == 0 {
                    Text("Tap Collect this song below when you hear music in GTA VI.").foregroundStyle(.secondary)
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: textSize.isAccessibilitySize ? [GridItem(.flexible())] : gridColumns,
                              alignment: .leading, spacing: 22) {
                        ForEach(matches) { song in
                            NavigationLink(value: CollectionRoute(id: song.id, fromGrid: true)) {
                                songCard(id: song.id, title: song.title, artist: song.artist,
                                         seed: song.track?.id ?? song.discovery?.id ?? song.id,
                                         artwork: song.discovery?.artworkURL)
                            }
                        }
                    }.buttonStyle(CoverPressStyle())
                }
            }.padding(.horizontal, 20).padding(.bottom, 24)
        }
        .modifier(CatalogueBackdrop(tint: RecordCover.palette(for: songs.first?.discovery?.id ?? songs.first?.track?.id ?? "collection")[1]))
        .searchable(text: $collectionSearch, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: String(localized: "Search by title, artist, or station"))
        .scrollDismissesKeyboard(.interactively)
    }
    private func songCard(id: String, title: String, artist: String, seed: String, artwork: URL?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RecordCover(title: title, subtitle: artist, seed: seed, artworkURL: artwork)
                .matchedTransitionSource(id: id, in: collectionCovers)
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(textSize.isAccessibilitySize ? nil : 2)
            Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(textSize.isAccessibilitySize ? nil : 2)
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Open \(title) by \(artist)")
    }
    private func appleMusicSearch(title: String, artist: String) -> URL? {
        var components = URLComponents(string: "https://music.apple.com/search")
        components?.queryItems = [URLQueryItem(name: "term", value: "\(title) \(artist)")]
        return components?.url
    }
    @ViewBuilder private func listeningLink(title: String, artist: String, directURL: URL?) -> some View {
        if let url = directURL {
            Link("Apple Music", destination: url)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .modifier(ListeningButtonStyle())
        } else if let url = appleMusicSearch(title: title, artist: artist) {
            Link("Search Apple Music", destination: url)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .modifier(ListeningButtonStyle())
        }
    }
    @ViewBuilder private func spotifyLink(title: String, artist: String, directURL: URL?) -> some View {
        var allowed = CharacterSet.urlPathAllowed
        let _ = allowed.remove(charactersIn: "/?#%")
        if let url = directURL,
           url.scheme == "https", url.host == "open.spotify.com",
           url.path.range(of: "^/track/[A-Za-z0-9]{22}$", options: .regularExpression) != nil {
            Link("Open Spotify", destination: url)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .modifier(ListeningButtonStyle())
        } else if let query = "\(title) \(artist)".addingPercentEncoding(withAllowedCharacters: allowed),
           let url = URL(string: "https://open.spotify.com/search/\(query)") {
            Link("Search Spotify", destination: url)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .modifier(ListeningButtonStyle())
        }
    }
    @ViewBuilder private func deezerLink(title: String, artist: String, directURL: URL?) -> some View {
        if let url = DeezerLinks.track(directURL) {
            Link("Open Deezer", destination: url)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .modifier(ListeningButtonStyle())
        } else if let urls = DeezerLinks.search(title: title, artist: artist) {
            Button("Search Deezer") {
                openURL(urls.app) { accepted in
                    if !accepted { openURL(urls.web) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .modifier(ListeningButtonStyle())
        }
    }

    private func catalogueTrack(for song: FoundSong) -> Track? {
        guard let id = song.catalogueTrackID else { return nil }
        return store.catalogue?.tracks.first { $0.id == id }
    }

    private func radioStations(for track: Track?) -> [Station] {
        guard let track, let stations = store.catalogue?.stations else { return [] }
        return stations.filter { $0.isRadio && track.stationIds.contains($0.id) }
    }

    private func clueDiscovery(for track: Track) -> ClueDiscovery? {
        guard store.collected.contains(track.id) else { return nil }
        return ClueDiscovery(id: track.id, title: track.title, artist: track.artist,
                             stations: radioStations(for: track).map(\.name))
    }

    private func stationCredit(for track: Track?) -> some View {
        ForEach(radioStations(for: track)) { station in
            NavigationLink {
                stationPage(station, tracks: stationTracks(station), label: String(localized: "RADIO"))
            } label: {
                HStack(spacing: 8) {
                    StationCover(station: station, label: String(localized: "RADIO")).frame(width: 30, height: 30)
                    Text("On \(station.name)")
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right").font(.caption2.bold())
                }
                .font(.subheadline.weight(.semibold))
                .padding(.leading, 5).padding(.trailing, 12)
                .frame(minHeight: 44)
                .background(.black.opacity(0.35), in: Capsule())
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(station.name) radio station")
        }
    }

    @ViewBuilder private func discoveryDetail(_ song: FoundSong, track: Track?) -> some View {
        if let track { trackDetail(track) } else { foundSongDetail(song) }
    }

    private func foundSongDetail(_ song: FoundSong) -> some View {
        let saved = store.foundSongs.first(where: { $0.id == song.id }) ?? song
        return songDetail(title: saved.title, artist: saved.artist, seed: saved.id,
                          artwork: saved.artworkURL, musicURL: saved.appleMusicURL,
                          track: nil, foundSongID: saved.id)
    }
    private func trackDetail(_ track: Track) -> some View {
        let saved = store.foundSongs.first(where: { $0.catalogueTrackID == track.id })
        return songDetail(title: track.title, artist: track.artist, seed: track.id,
                          artwork: saved?.artworkURL, musicURL: saved?.appleMusicURL,
                          track: track, foundSongID: nil)
    }
    private func diaryKeys(for id: String) -> Set<String> {
        let trackID = id.hasPrefix("track:") ? String(id.dropFirst(6)) :
            store.foundSongs.first(where: { $0.id == id })?.catalogueTrackID
        let aliases = store.foundSongs.filter { song in
            song.id == id || (trackID != nil && song.catalogueTrackID == trackID)
        }.map(\.id)
        return Set(aliases).union([id]).union(trackID.map { ["track:" + $0] } ?? [])
    }

    private var scrapbookSongs: [ScrapbookSong] {
        var seen = Set<String>()
        return diary.entries.sorted { $0.createdAt > $1.createdAt }.compactMap { memory in
            let keys = diaryKeys(for: memory.songID)
            let track = store.catalogue?.tracks.first { keys.contains("track:" + $0.id) }
            let discovery = store.foundSongs.first { keys.contains($0.id) }
            let id = track.map { "track:" + $0.id } ?? memory.songID
            guard seen.insert(id).inserted else { return nil }
            return ScrapbookSong(id: id, keys: keys, title: track?.title ?? discovery?.title ?? String(localized: "Song unavailable"),
                artist: track?.artist ?? discovery?.artist ?? "",
                station: radioStations(for: track).first?.name)
        }
    }

    private func memoryButton(id: String, title: String, artist: String) -> some View {
        Button {
            diarySong = DiarySong(id: id, title: title, artist: artist)
        } label: {
            Label(diary.memory(for: diaryKeys(for: id)) == nil ? String(localized: "Add a memory") : String(localized: "Edit memory"), systemImage: "square.and.pencil")
        }
        .buttonStyle(.bordered)
    }

    private func diarySection(id: String, title: String, artist: String) -> some View {
        let memory = diary.memory(for: diaryKeys(for: id))
        return Button {
            diarySong = DiarySong(id: id, title: title, artist: artist)
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Radio diary", systemImage: "book.closed")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "square.and.pencil").accessibilityHidden(true)
                }
                .foregroundStyle(coverAccent)
                if let memory {
                    if let url = diary.screenshotURL(for: memory) {
                        ScrapbookScreenshot(url: url, cropped: false)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    if !memory.text.isEmpty {
                        Text(verbatim: memory.text)
                            .font(.body.italic()).lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(memory.createdAt, style: .date).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("I heard this when…").font(.title3.weight(.semibold))
                    Text("Save a moment from this song.")
                        .font(.body).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
            .contentShape(RoundedRectangle(cornerRadius: 24))
        }
        .multilineTextAlignment(.leading)
        .buttonStyle(CoverPressStyle())
        .accessibilityHint(memory == nil ? String(localized: "Add a memory") : String(localized: "Edit memory"))
    }

    private func songDetail(title: String, artist: String, seed: String, artwork: URL?,
                            musicURL: URL?, track: Track?, foundSongID: String?) -> some View {
        let serviceLinks = Group {
            listeningLink(title: title, artist: artist, directURL: musicURL)
            spotifyLink(title: title, artist: artist, directURL: track?.spotifyURL)
            deezerLink(title: title, artist: artist, directURL: track?.deezerURL)
        }
        return ScrollView {
            VStack(spacing: 0) {
                songHero(title: title, artist: artist, seed: seed, artwork: artwork,
                         track: track, foundSongID: foundSongID)
                VStack(alignment: .leading, spacing: 28) {
                    if let id = track.map({ "track:" + $0.id }) ?? foundSongID {
                        diarySection(id: id, title: title, artist: artist)
                        if diary.memory(for: diaryKeys(for: id)) != nil {
                            NavigationLink {
                                ScrapbookMemoryScreen(diary: diary,
                                    song: ScrapbookSong(id: id, keys: diaryKeys(for: id), title: title,
                                        artist: artist, station: radioStations(for: track).first?.name)) {
                                    diarySong = DiarySong(id: id, title: title, artist: artist)
                                }
                            } label: {
                                Label("View memory card", systemImage: "photo.on.rectangle")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Listen on").font(.title3.bold())
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { serviceLinks }
                            VStack(alignment: .leading, spacing: 10) { serviceLinks }
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.plain)
                    }
                    if let track {
                        let completion = store.artistMissionSongTitle(for: track)
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Artist mission").font(.title3.bold())
                                Spacer()
                                if completion != nil {
                                    Label("Complete", systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                } else {
                                    Text("In progress").foregroundStyle(.secondary)
                                }
                            }.font(.subheadline.weight(.semibold))
                            if let completion {
                                Text("Completed with “\(completion)” by \(artist).")
                            } else {
                                Text("Discover another song by \(artist).")
                            }
                        }
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 20))
                    } else {
                        Text("Not matched to the GTA VI catalogue.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 100)
                .foregroundStyle(.primary)
            }
            .tint(coverAccent)
            .environment(\.colorScheme, .dark)
        }
        .background {
            coverBackdrop(colors: RecordCover.palette(for: seed), artwork: artwork,
                          fallback: scheme == .light ? radioStations(for: track).first?.coverAssetName : nil)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
    private func coverBackdrop(colors: [Color], artwork: URL?, fallback: String?) -> some View {
        CoverBackdrop(colors: colors, artwork: artwork, fallback: fallback)
    }
    private func songHero(title: String, artist: String, seed: String, artwork: URL?,
                          track: Track?, foundSongID: String?) -> some View {
        VStack(spacing: 12) {
            Text("DISCOVERED")
                .font(.caption2.bold()).tracking(1.5)
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(.black.opacity(0.4), in: Capsule())
            Text(title).font(.largeTitle.bold())
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text(artist).font(.headline).foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            stationCredit(for: track)
            PreviewControl(title: title, artist: artist) { imageURL in
                store.updateArtwork(imageURL, track: track, foundSongID: foundSongID)
            }.padding(.top, 5)
        }
        .foregroundStyle(.white).padding(.horizontal, 24).padding(.bottom, 25)
        .frame(maxWidth: .infinity)
        .padding(.top, 150)
        .frame(minHeight: 540, alignment: .bottom)
        .background {
            GeometryReader { proxy in
                // Fade the entire visual layer, including its tint and shading,
                // into the same blurred page backdrop. Keep controls outside the mask.
                ZStack {
                    LinearGradient(colors: RecordCover.palette(for: seed),
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    RecordPattern()
                        .frame(height: min(proxy.size.width, 360))
                        .frame(maxHeight: .infinity, alignment: .top)
                    if let artwork {
                        AsyncImage(url: artwork) { phase in
                            if let image = phase.image {
                                ZStack {
                                    image.resizable().scaledToFill()
                                        .frame(width: proxy.size.width, height: proxy.size.height)
                                        .clipped()
                                    image.resizable().scaledToFill()
                                        .frame(width: proxy.size.width, height: proxy.size.height)
                                        .blur(radius: 38, opaque: true)
                                        .mask {
                                            LinearGradient(stops: [
                                                .init(color: .clear, location: 0.24),
                                                .init(color: .black.opacity(0.25), location: 0.42),
                                                .init(color: .black.opacity(0.70), location: 0.65),
                                                .init(color: .black, location: 0.86)
                                            ], startPoint: .top, endPoint: .bottom)
                                        }
                                }
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .clipped()
                            }
                        }
                    }
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .clear, location: 0.32),
                        .init(color: .black.opacity(0.36), location: 0.62),
                        .init(color: .black.opacity(0.48), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
                .mask {
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.56),
                        .init(color: .black.opacity(0.88), location: 0.70),
                        .init(color: .black.opacity(0.45), location: 0.86),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
        }
    }
    private func stopListening() {
        collector.stop()
    }

}

#Preview { ContentView() }


extension View {
    func coverTransition(id: String?, in namespace: Namespace.ID) -> some View {
        modifier(CoverZoom(id: id, namespace: namespace))
    }
}

private struct CoverZoom: ViewModifier {
    let id: String?
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func body(content: Content) -> some View {
        if let id, !reduceMotion {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content
        }
    }
}

struct CoverPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion || configuration.isPressed ? nil : .spring(duration: 0.24, bounce: 0),
                       value: configuration.isPressed)
    }
}

private struct ListeningButtonStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content.background(.black, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.65)))
        } else if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}


struct CoverBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    let colors: [Color]
    let artwork: URL?
    let fallback: String?

    var body: some View {
        GeometryReader { bounds in
            ZStack {
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                if let fallback {
                    Image(fallback).resizable().scaledToFill()
                        .frame(width: bounds.size.width, height: bounds.size.height)
                        .blur(radius: 32, opaque: true)
                }
                if let artwork {
                    AsyncImage(url: artwork) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                                .frame(width: bounds.size.width, height: bounds.size.height)
                                .blur(radius: 45, opaque: true)
                                .opacity(scheme == .dark ? 0.8 : 1)
                        }
                    }
                }
                LinearGradient(colors: [.black.opacity(scheme == .dark ? 0.16 : 0.68), .black.opacity(scheme == .dark ? 0.65 : 0.72)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(width: bounds.size.width, height: bounds.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
