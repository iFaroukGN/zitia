import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

struct MemoryComposer: View {
    let title: String
    let artist: String
    let coverSeed: String
    let artworkURL: URL?
    let save: (String, Data?) throws -> Void
    private let initialScreenshot: Data?
    private let initialText: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var saveFailed = false
    @State private var saved = false
    @State private var screenshot: Data?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var importingPhoto = false
    @State private var photoFailed = false
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasChanges: Bool {
        trimmed != initialText.trimmingCharacters(in: .whitespacesAndNewlines) || screenshot != initialScreenshot
    }

    private func commit() {
        guard !saved, !importingPhoto, hasChanges else { return }
        do {
            try save(text, screenshot)
            saved = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } catch {
            saveFailed = true
        }
    }

    init(title: String, artist: String, coverSeed: String, artworkURL: URL?, initialText: String, initialScreenshot: Data? = nil, save: @escaping (String, Data?) throws -> Void) {
        self.title = title
        self.artist = artist
        self.coverSeed = coverSeed
        self.artworkURL = artworkURL
        self.save = save
        self.initialText = initialText
        self.initialScreenshot = initialScreenshot
        _screenshot = State(initialValue: initialScreenshot)
        _text = State(initialValue: initialText)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 14) {
                        RecordCover(title: title, subtitle: artist, seed: coverSeed, artworkURL: artworkURL)
                            .frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(title).font(.headline)
                            Text(artist).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        Text("I heard this when…")
                            .font(.title2.weight(.semibold))
                        TextField("What was happening?", text: $text, axis: .vertical)
                            .font(.title3)
                            .lineSpacing(5)
                            .lineLimit(5...12)
                            .accessibilityLabel("I heard this when…")
                            .focused($focused)
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
                    .overlay {
                        RoundedRectangle(cornerRadius: 24)
                            .strokeBorder(Color.accentColor.opacity(focused ? 0.65 : 0), lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                    VStack(alignment: .leading, spacing: 12) {
                        if let screenshot, let image = UIImage(data: screenshot) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .accessibilityLabel("Attached screenshot")
                        }
                        PhotosPicker(selection: $selectedPhoto, matching: .images, photoLibrary: .shared()) {
                            Label(screenshot == nil ? String(localized: "Add screenshot") : String(localized: "Replace screenshot"),
                                  systemImage: "photo.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .disabled(importingPhoto)
                        if importingPhoto { ProgressView("Importing screenshot…") }
                        if screenshot != nil {
                            Button("Remove screenshot", role: .destructive) {
                                screenshot = nil
                                selectedPhoto = nil
                            }
                            .disabled(importingPhoto)
                        }
                        Text("Choose a gameplay screenshot from Photos. It stays on this device until you share it.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: screenshot != nil)
                    if !initialText.isEmpty || initialScreenshot != nil {
                        Text("Clear the text and remove the screenshot, then save to delete this memory.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Radio diary")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: selectedPhoto) {
                guard let selectedPhoto else { return }
                importingPhoto = true
                defer { importingPhoto = false }
                do {
                    guard let data = try await selectedPhoto.loadTransferable(type: Data.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let prepared = try await ScreenshotImport.prepare(data)
                    try Task.checkCancellation()
                    screenshot = prepared
                } catch is CancellationError {
                    // A dismissed or replaced picker must not overwrite the current attachment.
                } catch {
                    if !Task.isCancelled { photoFailed = true }
                }
            }
            .alert("Couldn’t import this screenshot", isPresented: $photoFailed) {
                Button("OK") { selectedPhoto = nil }
            } message: {
                Text("Try another image. Your memory and current screenshot are still here.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasChanges || importingPhoto { confirmDiscard = true }
                        else { dismiss() }
                    }
                    .confirmationDialog("Discard changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                        Button("Discard changes", role: .destructive) { dismiss() }
                        Button("Cancel", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if trimmed.isEmpty && screenshot == nil { confirmDelete = true }
                        else { commit() }
                    }
                    .disabled(saved || importingPhoto || !hasChanges)
                    .confirmationDialog("Delete this memory?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete memory", role: .destructive) { commit() }
                        Button("Cancel", role: .cancel) {}
                    }
                }
            }
            .alert("Couldn’t save this memory", isPresented: $saveFailed) {
                Button("OK") {}
            } message: {
                Text("Your memory and screenshot are still here. Try saving again.")
            }
        }
        .interactiveDismissDisabled(hasChanges || importingPhoto)
    }
}

// Downsample away from the main actor and write only rendered pixels, without source metadata.
enum ScreenshotImport {
    nonisolated static func prepare(_ data: Data) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            return output as Data
        }.value
    }
}
