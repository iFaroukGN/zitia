import SwiftUI
import CoreTransferable
import ImageIO
import UniformTypeIdentifiers

struct MixtapeSong: Identifiable {
    let id: String
    let title: String
    let artist: String
    let station: String?
    let artwork: String?
    let logo: String?
    let diaryLines: [String]
}

struct WeeklyMixtape: Identifiable {
    let start: Date
    let songs: [MixtapeSong]
    var id: Date { start }

    var dateLabel: String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        let first = formatter.string(from: start)
        formatter.setLocalizedDateFormatFromTemplate("MMMdyyyy")
        return first + " – " + formatter.string(from: start.addingTimeInterval(6 * 86_400))
    }
}

struct WeeklyMixtapeScreen: View {
    let weeks: [WeeklyMixtape]
    @State private var weekIndex = 0
    @State private var selections: [Date: Set<String>] = [:]
    @State private var quotes: [Date: String] = [:]
    @State private var editing = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var textSize

    private var week: WeeklyMixtape { weeks[weekIndex] }
    private var selected: Set<String> {
        if let ids = selections[week.start] {
            return ids.intersection(week.songs.map(\.id))
        }
        return Set(week.songs.prefix(8).map(\.id))
    }
    private var songs: [MixtapeSong] {
        let ids = selected
        return week.songs.filter { ids.contains($0.id) }
    }
    private var lines: [String] {
        var seen = Set<String>()
        return songs.flatMap(\.diaryLines).filter { seen.insert($0).inserted }
    }
    private var diaryLine: String {
        guard let line = quotes[week.start], lines.contains(line) else { return "" }
        return line
    }
    private var cover: MixtapeCover {
        MixtapeCover(dateLabel: week.dateLabel, songs: songs, diaryLine: diaryLine)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Week", selection: $weekIndex) {
                    ForEach(weeks.indices, id: \.self) { index in
                        Text(index == 0 ? String(localized: "This week") : String(localized: "Last week")).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                if week.songs.isEmpty {
                    ContentUnavailableView("No discoveries this week", systemImage: "music.note",
                        description: Text("Collect a song to start your mixtape."))
                } else {
                    WeeklyRadioPlayer(songs: week.songs).id(week.start)
                    Button { editing = true } label: {
                        HStack {
                            Label("Choose up to 8 songs", systemImage: "slider.horizontal.3")
                            Spacer()
                            Text(verbatim: "\(songs.count) / 8").monospacedDigit().fixedSize()
                        }
                        .font(.subheadline.bold()).multilineTextAlignment(.leading)
                        .padding(16).background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(CoverPressStyle())
                    .foregroundStyle(.tint)
                    cover
                        .animation(reduced ? nil : .smooth(duration: 0.26), value: selected)
                    ReviewShareButton(item: cover, title: "Your week on the radio",
                                      filename: "zitia-weekly-mixtape.png", makePNG: cover.pngData) {
                        Label("Share mixtape cover", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .foregroundStyle(Color(.systemBackground))
                    .buttonStyle(.borderedProminent)
                    .disabled(songs.isEmpty)
                }
            }
            .padding(20)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Your week on the radio")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) { editor }
    }

    private func toggle(_ song: MixtapeSong) {
        var ids = selected
        if ids.contains(song.id) { ids.remove(song.id) }
        else if ids.count < 8 { ids.insert(song.id) }
        selections[week.start] = ids
        if diaryLine.isEmpty { quotes[week.start] = nil }
    }

    private var editor: some View {
        let selection = selected
        return NavigationStack {
            List {
                if !lines.isEmpty {
                    Section {
                        Picker("Diary line", selection: Binding(get: { diaryLine }, set: { quotes[week.start] = $0 })) {
                            Text("No diary line").tag("")
                            ForEach(lines, id: \.self) { line in Text(verbatim: line).tag(line) }
                        }
                    } footer: {
                        Text("Your selected line will appear on the shared cover.")
                    }
                }
                Section {
                    ForEach(week.songs) { song in
                        let included = selection.contains(song.id)
                        let atLimit = !included && selection.count >= 8
                        Button { toggle(song) } label: {
                            HStack(spacing: 12) {
                                if !textSize.isAccessibilitySize { MixtapeArtwork(song: song) }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(song.title).font(.headline)
                                    Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).foregroundStyle(included ? Color.accentColor : Color.secondary)
                                    .accessibilityHidden(true)
                            }
                            .multilineTextAlignment(.leading).contentShape(Rectangle())
                        }
                        .buttonStyle(CoverPressStyle())
                        .accessibilityAddTraits(included ? .isSelected : [])
                        .disabled(atLimit)
                        .opacity(atLimit ? 0.5 : 1)
                    }
                } header: {
                    Text("Choose up to 8 songs")
                }
            }
            .sensoryFeedback(.selection, trigger: selected)
            .navigationTitle(Text(verbatim: "\(selection.count) / 8"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { editing = false }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct WeeklyRadioPlayer: View {
    let songs: [MixtapeSong]
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @StateObject private var radio = WeeklyRadio()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Weekly radio", systemImage: "radio").font(.headline)
            if let current = radio.current {
                HStack(spacing: 12) {
                    if !textSize.isAccessibilitySize { MixtapeArtwork(song: current) }
                    VStack(alignment: .leading) {
                        Text(current.title).font(.title3.bold())
                        Text(current.artist).foregroundStyle(.secondary)
                    }
                }
                .id(current.id).transition(.opacity)
            }
            if !radio.status.isEmpty {
                Text(radio.status).font(.subheadline)
            }
            (textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())) {
                Button {
                    if radio.active { radio.stop() }
                    else { radio.start(songs) }
                } label: {
                    Label(radio.active ? String(localized: "Stop radio") : String(localized: "Shuffle & play"),
                          systemImage: radio.active ? "stop.fill" : "shuffle")
                }
                .foregroundStyle(Color(.systemBackground))
                .buttonStyle(.borderedProminent)
                if radio.canSkip {
                    Button { radio.skip() } label: {
                        Label("Next", systemImage: "forward.end.fill")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .animation(reduced ? nil : .smooth(duration: 0.2), value: radio.current?.id)
        .onReceive(NotificationCenter.default.publisher(for: .stopForegroundSongPreview)) { _ in
            if radio.active { radio.stop() }
        }
        .onDisappear { radio.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { radio.stop() }
        }
    }

}


private struct MixtapeArtwork: View {
    let song: MixtapeSong

    var body: some View {
        Group {
            if let artwork = song.artwork {
                Image(artwork).resizable().scaledToFill()
            } else if song.logo != nil {
                Color.white.opacity(0.12)
            } else {
                Image(systemName: "music.note").font(.title2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.12))
            }
        }
        .frame(width: 48, height: 48)
        .overlay {
            if let logo = song.logo {
                Image(logo).resizable().scaledToFit().padding(5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}

struct MixtapeCover: View, Transferable {
    let dateLabel: String
    let songs: [MixtapeSong]
    let diaryLine: String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("ZiTiA").font(.headline)
                Spacer()
                Image(systemName: "waveform").accessibilityHidden(true)
            }
            .foregroundStyle(Color(red: 1, green: 0.76, blue: 0.45))
            VStack(alignment: .leading, spacing: 6) {
                Text("Your week\non the radio").font(.system(.largeTitle, design: .rounded).bold())
                Text(dateLabel).font(.subheadline)
            }
            ForEach(songs) { song in
                HStack(alignment: .top, spacing: 12) {
                    MixtapeArtwork(song: song)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title).font(.headline)
                        Text(song.artist).font(.subheadline)
                        if let station = song.station {
                            Text(station).font(.caption).foregroundStyle(Color(red: 1, green: 0.76, blue: 0.45))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            if !diaryLine.isEmpty {
                Text("“" + diaryLine + "”")
                    .font(.body.italic())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [
            Color(red: 0.26, green: 0.06, blue: 0.20),
            Color(red: 0.08, green: 0.06, blue: 0.17)
        ], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    nonisolated static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { cover in
            try await cover.pngData()
        }
        .suggestedFileName("zitia-weekly-mixtape.png")
    }

    @MainActor func pngData() throws -> Data {
        let content = self.frame(width: 400)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        let data = NSMutableData()
        guard let image = renderer.cgImage,
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
