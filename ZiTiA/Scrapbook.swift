import SwiftUI
import CoreTransferable
import ImageIO
import UniformTypeIdentifiers

struct ScrapbookSong: Identifiable {
    let id: String
    let keys: Set<String>
    let title: String
    let artist: String
    let station: String?
}

struct ScrapbookScreen: View {
    @ObservedObject var diary: RadioDiary
    let songs: [ScrapbookSong]
    let edit: (ScrapbookSong) -> Void
    @Environment(\.dismiss) private var dismiss

    @Namespace private var cards
    @Environment(\.dynamicTypeSize) private var textSize

    private var visibleSongs: [ScrapbookSong] {
        songs.filter { diary.memory(for: $0.keys) != nil }
    }

    var body: some View {
        ScrollView {
            if visibleSongs.isEmpty {
                ContentUnavailableView {
                    Label("Your scrapbook starts with a song", systemImage: "book.closed")
                } description: {
                    Text("Open a song and add a memory or screenshot. Your moments will appear here.")
                } actions: {
                    Button("Browse collection") { dismiss() }.buttonStyle(.bordered)
                }
                .padding(.top, 48)
            } else {
                LazyVStack(alignment: .leading, spacing: 20) {
                    Text("The moments behind your music.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(visibleSongs) { song in
                        if let memory = diary.memory(for: song.keys) {
                            NavigationLink {
                                ScrapbookMemoryScreen(diary: diary, song: song) { edit(song) }
                                    .coverTransition(id: song.id, in: cards)
                            } label: {
                                VStack(alignment: .leading, spacing: 14) {
                                    if let url = diary.screenshotURL(for: memory) {
                                        ScrapbookScreenshot(url: url)
                                    }
                                    VStack(alignment: .leading, spacing: 8) {
                                        if let station = song.station {
                                            Label(station, systemImage: "radio")
                                                .font(.caption.weight(.semibold)).foregroundStyle(RadioPrint.amber)
                                        }
                                        Text(song.title).font(.title3.bold())
                                        Text(song.artist).font(.subheadline).foregroundStyle(.white.opacity(0.82))
                                        if !memory.text.isEmpty {
                                            Text(verbatim: memory.text).font(.body.italic()).lineSpacing(3)
                                                .lineLimit(textSize.isAccessibilitySize ? nil : 3)
                                        }
                                        HStack {
                                            Text(memory.createdAt, style: .date)
                                            Spacer()
                                            Image(systemName: "chevron.right").accessibilityHidden(true)
                                        }
                                        .font(.caption).foregroundStyle(.white.opacity(0.75))
                                    }
                                    .padding([.horizontal, .bottom], 20)
                                    .padding(.top, memory.screenshotFilename == nil ? 20 : 0)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .multilineTextAlignment(.leading)
                                .environment(\.colorScheme, .dark)
                                .foregroundStyle(.white)
                                .background(MemoryCard.backdrop)
                                .clipShape(RoundedRectangle(cornerRadius: 24))
                                .contentShape(RoundedRectangle(cornerRadius: 24))
                                .matchedTransitionSource(id: song.id, in: cards)
                            }
                            .buttonStyle(CoverPressStyle())
                        }
                    }
                }
                .frame(maxWidth: 600)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Scrapbook")
    }
}

struct ScrapbookScreenshot: View {
    let url: URL
    var cropped = true
    @State private var thumbnail: UIImage?

    var body: some View {
        Group {
            if !cropped, let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFit()
            } else {
                Rectangle().fill(.quaternary)
                    .frame(height: 190)
                    .overlay {
                        if let thumbnail {
                            Image(uiImage: thumbnail).resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        }
                    }
                    .clipped()
            }
        }
        .accessibilityLabel("Attached screenshot")
        .task(id: url) {
            thumbnail = nil
            let loaded = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1200
                      ] as CFDictionary) else { return nil }
                return UIImage(cgImage: image)
            }.value
            if !Task.isCancelled { thumbnail = loaded }
        }
    }
}

struct ScrapbookMemoryScreen: View {
    @ObservedObject var diary: RadioDiary
    let song: ScrapbookSong
    let edit: () -> Void
    @State private var screenshot: Data?
    @State private var loadedFilename: String?
    @State private var loading = false

    private var memory: RadioMemory? { diary.memory(for: song.keys) }

    var body: some View {
        ScrollView {
            if let memory {
                VStack(alignment: .leading, spacing: 20) {
                    if loading {
                        ProgressView("Loading screenshot…").frame(maxWidth: .infinity)
                    }
                    let card = MemoryCard(title: song.title, artist: song.artist, station: song.station,
                        text: memory.text, date: memory.createdAt,
                        screenshot: loadedFilename == memory.screenshotFilename ? screenshot : nil)
                    card
                    if memory.screenshotFilename != nil && !loading && screenshot == nil {
                        Text("This screenshot is unavailable. Edit the memory to replace it.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("The shared card includes the memory and screenshot shown above.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ReviewShareButton(item: card, title: "Your radio memory",
                                      filename: "zitia-radio-memory.png", makePNG: card.pngData) {
                        Label("Share memory card", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .foregroundStyle(Color(.systemBackground))
                    .buttonStyle(.borderedProminent)
                    .disabled(loading || loadedFilename != memory.screenshotFilename)
                    Button(action: edit) {
                        Label("Edit memory", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: 600).padding(20).frame(maxWidth: .infinity)
            } else {
                ContentUnavailableView("Memory removed", systemImage: "book.closed",
                    description: Text("You can add a new memory from the song’s page."))
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Radio memory")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: memory?.screenshotFilename) {
            screenshot = nil
            guard let memory, let url = diary.screenshotURL(for: memory) else {
                loadedFilename = nil
                loading = false
                return
            }
            loading = true
            let data = await Task.detached { try? Data(contentsOf: url) }.value
            guard !Task.isCancelled else { return }
            screenshot = data
            loadedFilename = memory.screenshotFilename
            loading = false
        }
    }
}

/// One original card design. Rendering and the on-screen preview use the same content.
struct MemoryCard: View, Transferable {
    let title: String
    let artist: String
    let station: String?
    let text: String
    let date: Date
    let screenshot: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("ZiTiA").font(.headline)
                Spacer()
                Image(systemName: "waveform").accessibilityHidden(true)
            }
            .foregroundStyle(Color(red: 1, green: 0.76, blue: 0.45))
            if let screenshot, let image = UIImage(data: screenshot) {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Attached screenshot")
            }
            if let station {
                Label(station, systemImage: "radio")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 1, green: 0.76, blue: 0.45))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.title2.bold())
                Text(artist).font(.subheadline).foregroundStyle(.white.opacity(0.75))
            }
            if !text.isEmpty {
                Text(verbatim: text).font(.body.italic()).lineSpacing(5)
            }
            Text(date, style: .date).font(.caption).foregroundStyle(.white.opacity(0.65))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(Self.backdrop)
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }

    static var backdrop: LinearGradient {
        LinearGradient(colors: [
            Color(red: 0.26, green: 0.06, blue: 0.20),
            Color(red: 0.08, green: 0.06, blue: 0.17)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    nonisolated static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { card in try await card.pngData() }
            .suggestedFileName("zitia-radio-memory.png")
    }

    @MainActor func pngData() throws -> Data {
        let renderer = ImageRenderer(content: self.frame(width: 400)
            .environment(\.dynamicTypeSize, .large).environment(\.colorScheme, .dark))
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
