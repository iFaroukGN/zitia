import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

struct MemoryComposer: View {
    let title: String
    let artist: String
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

    init(title: String, artist: String, initialText: String, initialScreenshot: Data? = nil, save: @escaping (String, Data?) throws -> Void) {
        self.title = title
        self.artist = artist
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
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.headline)
                        Text(artist).font(.subheadline).foregroundStyle(.secondary)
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
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard !saved else { return }
                        do {
                            try save(text, screenshot)
                            saved = true
                            dismiss()
                        } catch {
                            saveFailed = true
                        }
                    }
                    .disabled(saved || importingPhoto || (text.trimmingCharacters(in: .whitespacesAndNewlines) == initialText.trimmingCharacters(in: .whitespacesAndNewlines) && screenshot == initialScreenshot))
                }
            }
            .alert("Couldn’t save this memory", isPresented: $saveFailed) {
                Button("OK") {}
            } message: {
                Text("Your memory and screenshot are still here. Try saving again.")
            }
        }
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
