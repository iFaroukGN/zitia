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
    @State private var selected: Set<String> = []
    @State private var diaryLine = ""

    private var week: WeeklyMixtape { weeks[weekIndex] }
    private var songs: [MixtapeSong] { week.songs.filter { selected.contains($0.id) } }
    private var lines: [String] {
        var seen = Set<String>()
        return songs.flatMap(\.diaryLines).filter { seen.insert($0).inserted }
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
                    #if WEEKLY_RADIO
                    WeeklyRadioPlayer(songs: week.songs).id(week.start)
                    #endif
                    cover
                    ReviewShareButton(item: cover, title: "Your week on the radio",
                                      filename: "zitia-weekly-mixtape.png", makePNG: cover.pngData) {
                        Label("Share mixtape cover", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .foregroundStyle(Color(.systemBackground))
                    .buttonStyle(.borderedProminent)
                    .disabled(songs.isEmpty)

                    Text("Choose up to 8 songs").font(.headline)
                    ForEach(week.songs) { song in
                        Toggle(isOn: Binding(
                            get: { selected.contains(song.id) },
                            set: { included in
                                if included { selected.insert(song.id) }
                                else { selected.remove(song.id) }
                                diaryLine = ""
                            }
                        )) {
                            VStack(alignment: .leading) {
                                Text(song.title).font(.headline)
                                Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(selected.count == 8 && !selected.contains(song.id))
                    }
                    if !lines.isEmpty {
                        Picker("Diary line", selection: $diaryLine) {
                            Text("No diary line").tag("")
                            ForEach(lines, id: \.self) { line in Text(line).tag(line) }
                        }
                        Text("Your selected line will appear on the shared cover.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("Your week on the radio")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { resetSelection() }
        .onChange(of: weekIndex) { _, _ in resetSelection() }
    }

    private func resetSelection() {
        selected = Set(week.songs.prefix(8).map(\.id))
        diaryLine = ""
    }
}

#if WEEKLY_RADIO
private struct WeeklyRadioPlayer: View {
    let songs: [MixtapeSong]
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var radio = WeeklyRadio()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Weekly radio", systemImage: "radio").font(.headline)
            if let current = radio.current {
                Text(current.title).font(.title3.bold())
                Text(current.artist).foregroundStyle(.secondary)
            }
            if !radio.status.isEmpty {
                Text(radio.status).font(.subheadline)
            }
            HStack {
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
        .onDisappear { radio.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { radio.stop() }
        }
    }

}

#endif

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
                Text("Your week\non the radio").font(.system(size: 34, weight: .bold, design: .rounded))
                Text(dateLabel).font(.subheadline)
            }
            ForEach(songs) { song in
                HStack(alignment: .top, spacing: 12) {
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
