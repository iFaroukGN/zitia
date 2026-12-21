import SwiftUI

struct DialRoute: Identifiable {
    let source: Station
    var track: Track? = nil
    var id: String { source.id }
}

struct RadioDial: View {
    @ObservedObject var store: CollectionStore
    let route: DialRoute
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var player = DialPlayer.shared
    @State private var selected: String
    @Environment(\.dynamicTypeSize) private var size
    @State private var requestedStation: String?
    @State private var started = false
    @AppStorage("dialLastStation") private var last = ""
    @AppStorage("dialFavorites") private var favorites = ""
    @AppStorage("dialWishlist") private var wishlist = ""

    init(store: CollectionStore, route: DialRoute) {
        self.store = store
        self.route = route
        _selected = State(initialValue: route.source.id)
    }

    private var sources: [Station] { store.catalogue?.stations ?? [] }
    private var source: Station { sources.first { $0.id == selected } ?? route.source }
    private var tracks: [Track] { playlist(for: source) }

    private func tune(_ station: Station, queue: [Track], track: Track? = nil) {
        guard !queue.isEmpty else { return }
        requestedStation = station.id
        player.tune(station, tracks: queue, startingAt: track)
    }

    private func playlist(for source: Station) -> [Track] {
        let list = store.catalogue?.tracks.filter { $0.stationIds.contains(source.id) } ?? []
        guard let order = source.trackOrder else { return list }
        let byID = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        return order.compactMap { byID[$0] }
    }

    private func contains(_ list: String, _ id: String) -> Bool {
        list.split(separator: "|").contains(Substring(id))
    }

    private func toggled(_ list: String, _ id: String) -> String {
        var ids = Set(list.split(separator: "|").map(String.init))
        if !ids.insert(id).inserted { ids.remove(id) }
        return ids.sorted().joined(separator: "|")
    }

    private func move(_ step: Int) {
        guard let i = sources.firstIndex(where: { $0.id == selected }) else { return }
        withAnimation(reduceMotion ? nil : .snappy) {
            selected = sources[(i + step + sources.count) % sources.count].id
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 18) {
                        face
                        if !tracks.isEmpty {
                            Button {
                                tune(source, queue: tracks)
                            } label: {
                                Label(player.loading && player.station?.id == selected ? "Tuning in…" : "Tune in with Apple Music",
                                      systemImage: player.loading && player.station?.id == selected ? "waveform" : "radio.fill").foregroundStyle(.black)
                                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                            .disabled(player.loading && player.station?.id == selected)
                            Text(player.message ?? String(localized: "Full songs require Apple Music. Only scans count toward your collection."))
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        } else { Text("No song playlist is listed for this talk station.") }
                        if tracks.isEmpty, let message = player.message { Text(message).font(.callout) }
                        if let current = player.current { mystery(current).id("nowPlaying") }
                        if source.isRadio {
                            StationPassport(station: source, tracks: tracks, store: store) { selected = $0.id }
                        }
                        savedTracks
                        if !tracks.isEmpty {
                            DisclosureGroup("Station tracks") {
                                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                    trackButton(track, index: index + 1, station: source)
                                }
                            }.font(.headline).padding(.vertical)
                        }
                    }.padding(.horizontal, 22).padding(.vertical, 12)
                }
                .onChange(of: player.current?.id) { _, id in
                    if id != nil, requestedStation == player.station?.id, selected == requestedStation {
                        requestedStation = nil
                        reader.scrollTo("nowPlaying", anchor: .bottom)
                    }
                }
                .safeAreaInset(edge: .bottom) { transport }
            }
            .modifier(CatalogueBackdrop(tint: RecordCover.palette(for: selected)[1]))
            .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: selected)
            .navigationTitle("Radio dial").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Section("Favorites") {
                            ForEach(sources.filter { contains(favorites, $0.id) }) { item in
                                Button(item.name) { selected = item.id }
                            }
                        }
                        Picker("Station", selection: $selected) {
                            ForEach(sources) { item in Text(item.name).tag(item.id) }
                        }.pickerStyle(.inline)
                    } label: { Label("Stations and favorites", systemImage: "list.bullet") }
                }
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            last = selected
            if let track = route.track { tune(source, queue: tracks, track: track) }
        }
        .onChange(of: selected) {
            last = selected
            if selected != requestedStation { requestedStation = nil }
        }
        .onChange(of: player.loading) { if !player.loading && player.current == nil { requestedStation = nil } }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private var face: some View {
        let index = sources.firstIndex { $0.id == selected } ?? 0
        let eligible = tracks.filter { $0.artistCreditType == nil }
        let count = eligible.filter { store.collected.contains($0.id) }.count
        let favorite = contains(favorites, selected)
        return VStack(spacing: 12) {
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel("Previous station")
                Spacer()
                Text("\(index + 1) / \(sources.count)").font(.subheadline.monospacedDigit().bold())
                Spacer()
                Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .accessibilityLabel("Next station")
            }
            TuningStrip(stations: sources, selected: $selected, canTune: { !playlist(for: $0).isEmpty }) { item in
                tune(item, queue: playlist(for: item))
            }
            HStack {
                Text(source.name).font(.title2.bold()).multilineTextAlignment(.center)
                Button { favorites = toggled(favorites, selected) } label: {
                    Image(systemName: favorite ? "heart.fill" : "heart")
                        .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? "" : favorites)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(favorite ? "Remove from favorites" : "Add to favorites")
            }
            if !eligible.isEmpty {
                Text("\(count) / \(eligible.count) discovered").font(.subheadline.weight(.semibold))
                ProgressView(value: Double(count), total: Double(eligible.count)).frame(maxWidth: 230)
            }
        }
    }

    private func mystery(_ track: Track) -> some View {
        let found = store.collected.contains(track.id)
        let saved = contains(wishlist, track.id)
        return VStack(spacing: 10) {
            if found || player.revealed.contains(track.id) {
                Text(track.title).font(.title2.bold())
                Text(track.artist).foregroundStyle(.secondary)
            } else {
                Image(systemName: "questionmark.circle.fill").font(.largeTitle)
                Text("Unknown track").font(.title2.bold())
                Text("You haven’t discovered this song yet.").font(.subheadline)
                Button("Reveal song details") { player.reveal(track) }.buttonStyle(.bordered)
            }
            if !found {
                Button { wishlist = toggled(wishlist, track.id) } label: {
                    Label(saved ? "Remove from wishlist" : "Save to wishlist", systemImage: saved ? "bookmark.fill" : "bookmark")
                }
            }
        }.multilineTextAlignment(.center).padding().frame(maxWidth: .infinity)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private var transport: some View {
        if let tuned = player.station {
            (size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())) {
                Button { selected = tuned.id } label: {
                    VStack(alignment: .leading) {
                        Text(tuned.name).font(.headline)
                        if let song = player.current {
                            Text(store.collected.contains(song.id) || player.revealed.contains(song.id) ? song.title : String(localized: "Unknown track"))
                                .font(.caption).lineLimit(size.isAccessibilitySize ? 3 : 2)
                        }
                    }
                }
                if !size.isAccessibilitySize { Spacer(minLength: 0) }
                HStack(spacing: 4) {
                    if player.loading || player.playing { RadioWaveform() }
                    if player.current != nil {
                        Button { player.toggle() } label: {
                            Image(systemName: player.playing ? "pause.fill" : "play.fill")
                                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        }
                        .accessibilityLabel(player.playing ? "Pause" : "Play")
                    }
                    if !player.loading {
                        Button { player.advance() } label: { Label("Skip", systemImage: "forward.fill") }
                    }
                    Button { player.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                }.labelStyle(.iconOnly).buttonStyle(.bordered).controlSize(.large)
            }.padding(12).background(.regularMaterial)
        }
    }

    @ViewBuilder private var savedTracks: some View {
        let saved = store.catalogue?.tracks.filter { contains(wishlist, $0.id) } ?? []
        if !saved.isEmpty {
            DisclosureGroup("Wishlist (\(saved.count))") {
                ForEach(Array(saved.enumerated()), id: \.element.id) { index, track in
                    if let station = sources.first(where: { track.stationIds.contains($0.id) }) {
                        HStack {
                            trackButton(track, index: index + 1, station: station)
                            Button { wishlist = toggled(wishlist, track.id) } label: {
                                Label("Remove from wishlist", systemImage: "bookmark.slash").labelStyle(.iconOnly)
                            }
                        }
                    }
                }
            }.font(.headline)
        }
    }

    private func trackButton(_ track: Track, index: Int, station: Station) -> some View {
        Button {
            selected = station.id
            tune(station, queue: playlist(for: station), track: track)
        } label: {
            HStack {
                Image(systemName: "play.circle.fill")
                if store.collected.contains(track.id) || player.revealed.contains(track.id) {
                    Text("\(track.title) · \(track.artist)")
                } else { Text("Unknown track \(index) · \(station.name)") }
                Spacer()
            }.font(.subheadline).multilineTextAlignment(.leading).frame(minHeight: 44)
        }
    }
}

private struct TuningStrip: View {
    let stations: [Station]
    @Binding var selected: String
    let canTune: (Station) -> Bool
    let tune: (Station) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var scrub: CGFloat?
    @State private var page: CGFloat?

    private var index: Int { stations.firstIndex { $0.id == selected } ?? 0 }

    private func position(_ x: CGFloat, width: CGFloat) -> CGFloat {
        let count = CGFloat(stations.count)
        return min(max(0, x * count / max(width, 1) - 0.5), max(0, count - 1))
    }

    private func seek(_ x: CGFloat, width: CGFloat, animated: Bool) {
        guard !stations.isEmpty else { return }
        let target = Int(position(x, width: width).rounded())
        guard index != target else { return }
        var transaction = Transaction(animation: animated && !reduced ? .smooth(duration: 0.28) : nil)
        transaction.disablesAnimations = !animated || reduced
        withTransaction(transaction) { selected = stations[target].id }
    }

    var body: some View {
        let value = scrub ?? page ?? CGFloat(index)
        GeometryReader { bounds in
            let pitch = bounds.size.width / CGFloat(max(stations.count, 1))
            HStack(spacing: 0) {
                ForEach(stations.indices, id: \.self) { i in
                    Capsule().fill(.secondary.opacity(0.5))
                        .frame(width: 2, height: i.isMultiple(of: 5) ? 16 : 10)
                        .frame(maxWidth: .infinity)
                }
            }
            .overlay(alignment: .leading) {
                Capsule().fill(RadioPrint.coral).frame(width: 4, height: 26)
                    .offset(x: (value + 0.5) * pitch - 2)
            }
            .frame(height: 44).contentShape(Rectangle())
            .onTapGesture { location in
                seek(location.x, width: bounds.size.width, animated: true)
            }
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .updating($scrub) { drag, state, _ in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    state = position(drag.location.x, width: bounds.size.width)
                }
                .onChanged { drag in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    seek(drag.location.x, width: bounds.size.width, animated: false)
                }
                .onEnded { drag in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    let x = reduced ? drag.location.x : drag.predictedEndLocation.x
                    seek(x, width: bounds.size.width, animated: true)
                })
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Station")
        .accessibilityValue(stations.indices.contains(index) ? stations[index].name : "")
        .accessibilityAdjustableAction { direction in
            let next = index + (direction == .increment ? 1 : -1)
            if stations.indices.contains(next) { selected = stations[next].id }
        }
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(stations) { item in
                    Button { tune(item) } label: {
                        StationCover(station: item, label: item.isRadio ? "RADIO" : item.name)
                            .padding(8)
                    }
                    .disabled(!canTune(item))
                    .buttonStyle(CoverPressStyle()).accessibilityLabel("Tune in to \(item.name)")
                    .containerRelativeFrame(.horizontal)
                }
            }.scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
        .scrollPosition(id: Binding(get: { selected }, set: { if let id = $0 { selected = id } }), anchor: .center)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.x / max(geometry.containerSize.width, 1)
        } action: { _, offset in
            page = min(max(0, offset), CGFloat(max(stations.count - 1, 0)))
        }
        .frame(height: 236)
    }
}
