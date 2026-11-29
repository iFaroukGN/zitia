import AppIntents

struct StopCollectingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop collecting"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !COLLECTION_WIDGET
        await SongCollector.shared.stopAndWait()
        #endif
        return .result()
    }
}
