import Foundation
import Combine
import SwiftUI

struct RadioMemory: Codable, Identifiable {
    let id: UUID
    let songID: String
    let text: String
    let createdAt: Date
}

@MainActor
final class RadioDiary: ObservableObject {
    @Published private(set) var entries: [RadioMemory] = []
    private let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "radio-diary.json")) {
        self.file = file
        entries = (try? readEntries()) ?? []
    }

    private func readEntries() throws -> [RadioMemory] {
        do {
            return try JSONDecoder().decode([RadioMemory].self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func memory(for songIDs: Set<String>) -> RadioMemory? {
        combinedMemory(in: entries, songIDs: songIDs)
    }

    private func combinedMemory(in entries: [RadioMemory], songIDs: Set<String>) -> RadioMemory? {
        let matches = entries.filter { songIDs.contains($0.songID) }
        guard let first = matches.first else { return nil }
        return RadioMemory(id: first.id, songID: first.songID,
                           text: matches.map(\.text).joined(separator: "\n\n"),
                           createdAt: first.createdAt)
    }

    func save(_ text: String, songID: String, aliases: Set<String> = []) throws {
        let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var updated = try readEntries()
        let keys = aliases.union([songID])
        let previous = combinedMemory(in: updated, songIDs: keys)
        updated.removeAll { keys.contains($0.songID) }
        if !sentence.isEmpty {
            updated.insert(RadioMemory(id: previous?.id ?? UUID(), songID: songID,
                                       text: sentence, createdAt: previous?.createdAt ?? Date()), at: 0)
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        entries = updated
    }
}

struct MemoryComposer: View {
    let title: String
    let artist: String
    let save: (String) throws -> Void
    private let initialText: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var saveFailed = false
    @State private var saved = false

    init(title: String, artist: String, initialText: String, save: @escaping (String) throws -> Void) {
        self.title = title
        self.artist = artist
        self.save = save
        self.initialText = initialText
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
                    if !initialText.isEmpty {
                        Text("Clear the field and save to remove this memory.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Radio diary")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { focused = true }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard !saved else { return }
                        do {
                            try save(text)
                            saved = true
                            dismiss()
                        } catch {
                            saveFailed = true
                        }
                    }
                    .disabled(saved || text.trimmingCharacters(in: .whitespacesAndNewlines) == initialText.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            .alert("Couldn’t save this memory", isPresented: $saveFailed) {
                Button("OK") {}
            } message: {
                Text("Your sentence is still here. Try saving again.")
            }
        }
    }
}
