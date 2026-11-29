import AppIntents
import SwiftUI

struct SiriOnboardingView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        Text("Collect and play music")
                            .font(.largeTitle.bold())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: 12) {
                        #if os(iOS) && !targetEnvironment(macCatalyst)
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Add “Collect this song” to Control Center", systemImage: "switch.2")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            Text("1. Swipe down from the top-right corner to open Control Center. On an iPhone with a Home button, swipe up from the bottom.")
                            Text("2. Tap **+** in the top-left corner, then **Add a Control**.")
                            Text("3. Search for **ZiTiA** and tap **Collect this song**. Next time you hear music, tap that control to identify and save it.")
                        }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20))
                        #endif
                        actionCard(icon: "mic.fill", title: String(localized: "Collect a song"),
                                   phrase: String(localized: "“Siri, collect this song in ZiTiA”"),
                                   detail: String(localized: "ZiTiA listens and saves a match to your collection."))
                        actionCard(icon: "play.fill", title: String(localized: "Play your last discovery"),
                                   phrase: String(localized: "“Siri, play my last discovery in ZiTiA”"),
                                   detail: String(localized: "Hear the song and station details, followed by a preview when available."))
                    }
                    Text("Before your first background scan, allow microphone access in ZiTiA and turn on Live Activities for ZiTiA in Settings. For previews, allow Apple Music access when playing one in the app.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    VStack(spacing: 12) {
                        ShortcutsLink()
                            .shortcutsLinkStyle(.dark)
                        Text("Open Shortcuts to explore ZiTiA’s actions and add them to your own shortcuts. You can also say these phrases directly to Siri.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Continue") { dismiss() }
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .foregroundStyle(.black)
                            .background(Color.accentColor, in: Capsule())
                            .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background {
                LinearGradient(colors: [Color.accentColor.opacity(0.22), Color.black.opacity(0.85), .black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
            }
            .navigationTitle("Quick actions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    private func actionCard(icon: String, title: String, phrase: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.headline)
                Text(phrase).font(.subheadline.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20))
    }
}
