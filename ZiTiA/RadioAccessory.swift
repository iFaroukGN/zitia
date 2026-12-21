import SwiftUI

struct RadioAccessory: ViewModifier {
    @ObservedObject var store: CollectionStore
    @Environment(\.scenePhase) private var phase
    @Namespace private var transition
    @State private var route: DialRoute?

    func body(content: Content) -> some View {
        tabs(content)
            .onChange(of: phase) { DialPlayer.shared.refreshNowPlaying() }
            .sheet(item: $route) {
                RadioDial(store: store, route: $0)
                    .coverTransition(id: "playing", in: transition)
            }
    }

    @ViewBuilder private func tabs(_ content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory {
                    AdaptiveRadioBar(store: store, transition: transition, route: $route)
                }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                RadioBar(store: store, transition: transition, route: $route, compact: false)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.horizontal, 12)
            }
        }
    }
}

@available(iOS 26.0, *)
private struct AdaptiveRadioBar: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let store: CollectionStore
    let transition: Namespace.ID
    @Binding var route: DialRoute?

    var body: some View {
        RadioBar(store: store, transition: transition, route: $route, compact: placement == .inline)
    }
}

private struct RadioBar: View {
    @ObservedObject var store: CollectionStore
    @ObservedObject private var player = DialPlayer.shared
    let transition: Namespace.ID
    @Binding var route: DialRoute?
    let compact: Bool

    @ObservedObject private var collector = SongCollector.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @State private var showsStatus = false

    private var canScan: Bool {
        #if DEBUG
        if collector.stressTask != nil { return false }
        #endif
        return store.catalogue != nil || collector.isListening
    }

    private var status: String? {
        if store.catalogue == nil { return String(localized: "Song catalogue unavailable.") }
        if collector.isListening { return String(localized: "Hold your phone near the music.") }
        return collector.message
    }

    private func collect() {
        if collector.isListening { collector.stop() }
        else {
            if player.station != nil { player.stop() }
            Task { await collector.collect(inBackground: false) }
        }
    }

    private var subtitle: String {
        if let message = player.message { return message }
        guard let song = player.current else { return String(localized: "Tuning in…") }
        guard player.revealed.contains(song.id) || store.collected.contains(song.id) else {
            return String(localized: "Unknown track")
        }
        return song.title + " · " + song.artist
    }

    var body: some View {
        if let station = player.station {
            HStack(spacing: 0) {
                Button { route = DialRoute(source: station) } label: {
                    HStack(spacing: 9) {
                        if !compact && !size.isAccessibilitySize {
                            if player.loading || player.playing {
                                RadioWaveform().frame(width: 24)
                            } else {
                                StationCover(station: station, label: station.name)
                                    .frame(width: 34, height: 34)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .accessibilityHidden(true)
                            }
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(station.name).font(.subheadline.bold())
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            if !size.isAccessibilitySize && !compact {
                                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }.lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .matchedTransitionSource(id: "playing", in: transition)
                .accessibilityLabel(station.name + ", " + subtitle)
                .accessibilityHint("Open radio dial")
                .contextMenu {
                    Button { player.stop() } label: { Label("Stop radio", systemImage: "stop.fill") }
                }
                if player.loading && (compact || size.isAccessibilitySize) {
                    RadioWaveform().frame(width: 32)
                } else if player.current != nil {
                    Button { player.toggle() } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel(player.playing ? "Pause" : "Play")
                    if !compact && !size.isAccessibilitySize && !player.loading {
                        Button { player.advance() } label: {
                            Image(systemName: "forward.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("Skip")
                    }
                }
                if player.current == nil {
                    Button { player.stop() } label: {
                        Image(systemName: "stop.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Stop radio")
                }
                Button(action: collect) {
                    Image(systemName: "mic.fill").foregroundStyle(.black)
                        .frame(width: 36, height: 36).background(Color.accentColor, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.disabled(!canScan).accessibilityLabel("Collect this song")
                    .accessibilityHint("Stops radio playback and listens for music nearby.")
            }.buttonStyle(.plain).padding(.leading, 12).padding(.trailing, 6)
        } else {
            HStack(spacing: 8) {
                if let status, !compact || !collector.isListening {
                    Button { showsStatus = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "info.circle.fill")
                            if !compact && !size.isAccessibilitySize {
                                Text(status).font(.caption.weight(.medium)).lineLimit(2)
                            }
                        }
                        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle()).accessibilityLabel(status)
                    }.buttonStyle(.plain)
                }
                Button(action: collect) {
                    HStack(spacing: 8) {
                        Image(systemName: collector.isListening ? "waveform" : "mic.fill")
                            .symbolEffect(.variableColor.iterative, options: .repeating,
                                          isActive: collector.isListening && !reduceMotion)
                        ViewThatFits(in: .horizontal) {
                            Text(collector.isListening ? "Stop listening" : "Collect this song")
                                .fixedSize()
                            Text(collector.isListening ? "Stop" : "Collect").fixedSize()
                            Color.clear.frame(width: 0, height: 1)
                        }
                    }
                    .font(.headline).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(.black).padding(.horizontal, 14)
                    .frame(maxWidth: status == nil || (compact && collector.isListening) ? .infinity : nil, minHeight: 40)
                    .background(Color.accentColor, in: Capsule())
                }
                .accessibilityLabel(collector.isListening ? "Stop listening" : "Collect this song")
                .buttonStyle(CoverPressStyle()).disabled(!canScan)
            }.padding(.horizontal, 10)
            .alert("Collect", isPresented: $showsStatus) {
                Button("OK", role: .cancel) {}
            } message: { Text(status ?? "") }
        }
    }
}

struct RadioWaveform: View {
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Image(systemName: "waveform")
            .font(.body.weight(.medium))
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduced)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }
}
