import Foundation

// swiftc ZiTiA/RadioDiary.swift Tests/RadioDiaryChecks.swift -o /tmp/radio-diary-checks
@main
struct RadioDiaryChecks {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "diary.json")
        let id = UUID()
        let legacy = """
        [{"id":"\(id.uuidString)","songID":"old-discovery","text":"First drive","createdAt":100}]
        """
        try Data(legacy.utf8).write(to: file)
        let diary = RadioDiary(file: file)
        let original = diary.entries.first!
        precondition(original.screenshotFilename == nil && original.text == "First drive")
        let photo = Data([1, 2, 3])
        try diary.save(" First drive, sunset ", songID: "track:song", aliases: ["old-discovery"], screenshotData: photo)
        let memory = diary.entries.first!
        let firstURL = diary.screenshotURL(for: memory)!
        precondition(memory.id == id && memory.createdAt == original.createdAt)
        precondition(diary.entries.count == 1 && memory.songID == "track:song")
        precondition(memory.text == "First drive, sunset")
        let reopened = RadioDiary(file: file)
        precondition(reopened.screenshotData(for: reopened.entries.first) == photo)
        try diary.save("First drive, sunset", songID: "track:song", screenshotData: Data([4, 5]))
        precondition(!FileManager.default.fileExists(atPath: firstURL.path), "Replaced attachment should be removed")
        let secondURL = diary.screenshotURL(for: diary.entries.first!)!
        try diary.save("", songID: "track:song", screenshotData: Data([6]))
        precondition(diary.entries.count == 1 && diary.entries.first!.text.isEmpty, "Photo-only memories are valid")
        precondition(!FileManager.default.fileExists(atPath: secondURL.path))
        let lastURL = diary.screenshotURL(for: diary.entries.first!)!
        try diary.save("  \n", songID: "track:song")
        precondition(diary.entries.isEmpty && !FileManager.default.fileExists(atPath: lastURL.path))
        precondition(RadioDiary(file: file).entries.isEmpty)

        // A failed JSON commit must retain the previously committed attachment and in-memory entry.
        try diary.save("Keep me", songID: "safe", screenshotData: photo)
        let safeURL = diary.screenshotURL(for: diary.entries.first!)!
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        do {
            try diary.save("Replacement", songID: "safe", screenshotData: Data([9]))
            preconditionFailure("The read-only diary directory must reject the commit")
        } catch { }
        precondition(diary.entries.first!.text == "Keep me")
        let preservedPhoto = try Data(contentsOf: safeURL)
        precondition(preservedPhoto == photo)
        let files = try FileManager.default.contentsOfDirectory(at: safeURL.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        precondition(files.count == 1)

        print("PASS: legacy migration, alias reconciliation, stable identity/date, photo-only entries, relaunch, replacement, deletion, and failed-save preservation")
    }
}
