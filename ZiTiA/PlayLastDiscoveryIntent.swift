import AppIntents

struct PlayLastDiscoveryIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play my last discovery"
    static let description = IntentDescription(
        "Announce your latest discovered song and its radio stations, then play a song preview in the background."
    )

    @available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @available(*, deprecated, message: "Use supportedModes on iOS 26 and later.")
    static var openAppWhenRun: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await LastDiscoveryPlayer.shared.playLatest()
        // The player speaks the introduction and starts music in sequence.
        // A second Siri dialog could overlap the preview.
        return .result()
    }
}

struct StopDiscoveryPreviewIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Stop discovery preview"

    @MainActor
    func perform() async throws -> some IntentResult {
        LastDiscoveryPlayer.shared.stop()
        return .result()
    }
}
