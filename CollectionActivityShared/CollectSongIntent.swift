import AppIntents

struct CollectSongIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Collect this song"
    static let description = IntentDescription(
        "Listen to nearby music in the background to identify and save a song to your collection."
    )

    @available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    // Keep background execution available on iOS 18–25 as well.
    @available(*, deprecated, message: "Use supportedModes on iOS 26 and later.")
    static var openAppWhenRun: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        #if COLLECTION_WIDGET
        // AudioRecordingIntent runs in the app process, which owns the microphone.
        return .result(dialog: "Open ZiTiA to collect this song.")
        #else
        let result = await SongCollector.shared.collect(inBackground: true)
        return .result(dialog: IntentDialog(stringLiteral: result))
        #endif
    }
}
