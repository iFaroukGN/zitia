import AppIntents

struct ZiTiAAppShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .grape }

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CollectSongIntent(),
            phrases: [
                "Collect this song in \(.applicationName)",
                "Collect a song in \(.applicationName)",
                "Save this song in \(.applicationName)",
                "Save a song in \(.applicationName)",
                "Add this song to \(.applicationName)",
                "Identify this song with \(.applicationName)",
                "Identify a song with \(.applicationName)",
                "Recognize this song with \(.applicationName)"
            ],
            shortTitle: "Collect this song",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: PlayLastDiscoveryIntent(),
            phrases: [
                "Play my last discovery in \(.applicationName)",
                "Play my latest discovery in \(.applicationName)",
                "Play my last discovered song in \(.applicationName)",
                "Play my last song in \(.applicationName)"
            ],
            shortTitle: "Play last discovery",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: StopDiscoveryPreviewIntent(),
            phrases: ["Stop the preview in \(.applicationName)"],
            shortTitle: "Stop preview",
            systemImageName: "stop.fill"
        )
    }
}
