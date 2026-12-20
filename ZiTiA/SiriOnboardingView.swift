import AppIntents
import SwiftUI

struct SiriOnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showControlCenter = false

    private var panel: Color {
        opaque || contrast == .increased ? Color(.secondarySystemBackground) : .white.opacity(0.08)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.largeTitle).foregroundStyle(.tint)
                            .symbolEffect(.variableColor.iterative, options: .nonRepeating, isActive: !reduced)
                            .accessibilityHidden(true)
                        Text("Collect and play music")
                            .font(.title.bold()).accessibilityAddTraits(.isHeader)
                    }

                    VStack(alignment: .leading, spacing: 16) {
                        action(icon: "mic.fill", title: "Collect a song",
                               phrase: "“Siri, collect this song in ZiTiA”",
                               detail: "ZiTiA listens and saves a match to your collection.")
                        Divider()
                        action(icon: "play.fill", title: "Play your last discovery",
                               phrase: "“Siri, play my last discovery in ZiTiA”",
                               detail: "Hear the song and station details, followed by a preview when available.")
                        Divider()
                        action(icon: "stop.fill", title: "Stop preview",
                               phrase: "“Siri, stop the preview in ZiTiA”")
                    }
                    .padding(18)
                    .background(panel, in: RoundedRectangle(cornerRadius: 24))

                    Text("Before your first background scan, allow microphone access in ZiTiA and turn on Live Activities for ZiTiA in Settings. For previews, allow Apple Music access when playing one in the app.")
                        .font(.footnote).foregroundStyle(.secondary)

                    #if os(iOS) && !targetEnvironment(macCatalyst)
                    DisclosureGroup(isExpanded: $showControlCenter) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("1. Swipe down from the top-right corner to open Control Center. On an iPhone with a Home button, swipe up from the bottom.")
                            Text("2. Tap **+** in the top-left corner, then **Add a Control**.")
                            Text("3. Search for **ZiTiA** and tap **Collect this song**. Next time you hear music, tap that control to identify and save it.")
                        }
                        .font(.subheadline)
                        .padding(.top, 12)
                    } label: {
                        Label("Add “Collect this song” to Control Center", systemImage: "switch.2")
                            .font(.headline)
                    }
                    .padding(18)
                    .background(panel, in: RoundedRectangle(cornerRadius: 20))
                    .transaction { if reduced { $0.disablesAnimations = true; $0.animation = nil } }
                    #endif

                    VStack(spacing: 12) {
                        ShortcutsLink().shortcutsLinkStyle(.dark)
                        Text("Open Shortcuts to explore ZiTiA’s actions and add them to your own shortcuts. You can also say these phrases directly to Siri.")
                            .font(.footnote).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button { dismiss() } label: {
                    Text("Continue").font(.headline)
                        .frame(maxWidth: 340).padding(.vertical, 15)
                        .foregroundStyle(.black)
                        .background(Color.accentColor, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(CoverPressStyle())
                .padding(.horizontal, 24).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background {
                    if opaque || contrast == .increased { Color.black.ignoresSafeArea() }
                    else { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
                }
            }
            .background {
                LinearGradient(colors: [Color.accentColor.opacity(0.22), .black],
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
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }

    private func action(icon: String, title: LocalizedStringKey, phrase: LocalizedStringKey,
                        detail: LocalizedStringKey? = nil) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            Image(systemName: icon)
                .font(.subheadline.bold()).foregroundStyle(.tint)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                Text(phrase).font(.headline)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
