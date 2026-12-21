import SwiftUI

struct HomeRadio: View {
    let catalogue: Catalogue
    let history: [FoundSong]
    let collected: Set<String>
    let browse: () -> Void
    @AppStorage("dialFavorites") private var favorites = ""
    @AppStorage("dialLastStation") private var last = "flash-fm"
    @Namespace private var covers
    @State private var route: DialRoute?
    @Environment(\.dynamicTypeSize) private var size

    private var favoriteIDs: [String] { favorites.split(separator: "|").map(String.init) }

    static func stations(in catalogue: Catalogue, favorites: [String], last: String, history: [FoundSong]) -> [Station] {
        let sources = Dictionary(uniqueKeysWithValues: catalogue.stations.map { ($0.id, $0) })
        let tracks = Dictionary(uniqueKeysWithValues: catalogue.tracks.map { ($0.id, $0) })
        let recent = history.prefix(12).compactMap { tracks[$0.catalogueTrackID ?? ""] }
            .flatMap(\.stationIds).filter { sources[$0]?.isRadio == true }
        let featured = catalogue.stations.filter { $0.featuredStationURL != nil }.map(\.id)
        var seen = Set<String>()
        let ordered = [last] + favorites + recent + featured
        let picks = ordered.compactMap { id -> Station? in
            guard let source = sources[id], seen.insert(id).inserted else { return nil }
            return source
        }
        return Array(picks.prefix(max(6, favorites.count + 1)))
    }

    var body: some View {
        let picks = Self.stations(in: catalogue, favorites: favoriteIDs, last: last, history: history)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your dial").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("All stations", action: browse).font(.subheadline.bold()).foregroundStyle(.tint)
            }.padding(.horizontal, 20)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(picks) { source in
                        let count = catalogue.tracks.filter {
                            $0.stationIds.contains(source.id) && collected.contains($0.id)
                        }.count
                        Button { route = DialRoute(source: source) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                StationCover(station: source, label: "RADIO")
                                    .matchedTransitionSource(id: source.id, in: covers)
                                    .overlay(alignment: .bottomTrailing) {
                                        if favoriteIDs.contains(source.id) {
                                            Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink)
                                                .padding(7).background(.black.opacity(0.8), in: Circle()).padding(6)
                                                .accessibilityLabel("Favorite")
                                        }
                                    }
                                Text(source.name).font(.subheadline.bold()).lineLimit(size.isAccessibilitySize ? nil : 2)
                                if count > 0 {
                                    Text("\(count) discovered").font(.caption).foregroundStyle(.secondary)
                                }
                            }.multilineTextAlignment(.leading).frame(width: size.isAccessibilitySize ? 180 : 118)
                        }.buttonStyle(CoverPressStyle()).accessibilityHint("Open radio dial")
                    }
                }.scrollTargetLayout()
            }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned).contentMargins(.horizontal, 20)
        }
        .sheet(item: $route) { RadioDial(store: .shared, route: $0).coverTransition(id: $0.id, in: covers) }
    }
}

struct HomeGreeting: View {
    let date: Date
    private var greeting: LocalizedStringKey {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(.caption.bold()).tracking(1.5).textCase(.uppercase).foregroundStyle(RadioPrint.amber)
            Text(greeting).font(.largeTitle.weight(.black)).fontWidth(.condensed).italic()
                .accessibilityAddTraits(.isHeader)
        }.padding(.horizontal, 20)
    }
}
