import Foundation
import Combine

struct RadioMemory: Codable, Identifiable {
    let id: UUID
    let songID: String
    let text: String
    let createdAt: Date
    var screenshotFilename: String? = nil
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
                           createdAt: first.createdAt,
                           screenshotFilename: matches.compactMap(\.screenshotFilename).first)
    }

    func screenshotURL(for memory: RadioMemory) -> URL? {
        guard let name = memory.screenshotFilename,
              name == URL(fileURLWithPath: name).lastPathComponent else { return nil }
        return file.deletingLastPathComponent().appending(path: "radio-screenshots").appending(path: name)
    }

    func screenshotData(for memory: RadioMemory?) -> Data? {
        guard let memory, let url = screenshotURL(for: memory) else { return nil }
        return try? Data(contentsOf: url)
    }

    func save(_ text: String, songID: String, aliases: Set<String> = [], screenshotData: Data? = nil) throws {
        let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var updated = try readEntries()
        let keys = aliases.union([songID])
        let previous = combinedMemory(in: updated, songIDs: keys)
        let removed = updated.filter { keys.contains($0.songID) }
        updated.removeAll { keys.contains($0.songID) }
        let directory = file.deletingLastPathComponent().appending(path: "radio-screenshots")
        var newScreenshot: URL?
        do {
            if let screenshotData {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appending(path: UUID().uuidString + ".jpg")
                try screenshotData.write(to: url, options: .atomic)
                newScreenshot = url
            }
            if !sentence.isEmpty || newScreenshot != nil {
                updated.insert(RadioMemory(id: previous?.id ?? UUID(), songID: songID,
                    text: sentence, createdAt: previous?.createdAt ?? Date(),
                    screenshotFilename: newScreenshot?.lastPathComponent), at: 0)
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        } catch {
            if let newScreenshot { try? FileManager.default.removeItem(at: newScreenshot) }
            throw error
        }
        entries = updated
        // Old attachments are removed only after the diary has been committed successfully.
        let retained = Set(updated.compactMap(\.screenshotFilename))
        for memory in removed where !retained.contains(memory.screenshotFilename ?? "") {
            if let url = screenshotURL(for: memory) { try? FileManager.default.removeItem(at: url) }
        }
    }
}
