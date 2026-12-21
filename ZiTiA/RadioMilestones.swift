import Foundation

enum MasteryRank: Int, CaseIterable, Identifiable {
    case listener, regular, fan, superfan, legend
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .listener: String(localized: "Listener")
        case .regular: String(localized: "Regular")
        case .fan: String(localized: "Fan")
        case .superfan: String(localized: "Superfan")
        case .legend: String(localized: "Radio Legend")
        }
    }

    func required(_ total: Int) -> Int {
        max(1, (total * rawValue + 3) / 4)
    }
}

struct StationMastery: Identifiable {
    let station: Station
    let count: Int
    let total: Int
    var id: String { station.id }
    var earned: [MasteryRank] { MasteryRank.allCases.filter { count >= $0.required(total) } }
    var next: MasteryRank? { MasteryRank.allCases.first { count < $0.required(total) } }

    static func gallery(_ catalogue: Catalogue?, collected: Set<String>) -> [Self] {
        guard let catalogue else { return [] }
        return catalogue.stations.filter(\.isRadio).compactMap { station -> Self? in
            let tracks = catalogue.tracks.filter { $0.artistCreditType == nil && $0.stationIds.contains(station.id) }
            guard !tracks.isEmpty else { return nil }
            return Self(station: station, count: tracks.filter { collected.contains($0.id) }.count, total: tracks.count)
        }.sorted { a, b in
            let difference = a.count * b.total - b.count * a.total
            return difference == 0 ? a.station.name < b.station.name : difference > 0
        }
    }
}

struct RadioRecap {
    let songs: [FoundSong]
    let favorite: Station?
    let artist: String?
    let rare: Track?
    let rarityCount: Int
    let streak: Int
    let stationCount: Int

    var personality: String {
        if stationCount >= 5 { return String(localized: "Dial Explorer") }
        if streak >= 3 { return String(localized: "Daily Listener") }
        if stationCount == 1 && songs.count >= 3 { return String(localized: "Station Loyalist") }
        return String(localized: "Song Scout")
    }

    static func discoveries(_ history: [FoundSong], now: Date) -> [FoundSong] {
        var seen = Set<String>()
        return history.filter { $0.foundAt != .distantPast && $0.foundAt <= now }
            .sorted { $0.foundAt == $1.foundAt ? $0.id < $1.id : $0.foundAt < $1.foundAt }
            .filter { seen.insert($0.catalogueTrackID.map { "track:" + $0 } ?? $0.id).inserted }
    }

    init(discoveries: [FoundSong], catalogue: Catalogue?, period: DateInterval, calendar: Calendar) {
        let entries = discoveries.filter { $0.foundAt >= period.start && $0.foundAt < period.end }
        songs = entries
        let tracks = catalogue?.tracks ?? []
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let matched = entries.compactMap { byID[$0.catalogueTrackID ?? ""] }
        let stations = catalogue?.stations.filter(\.isRadio) ?? []
        let counts = Dictionary(grouping: matched.flatMap(\.stationIds), by: { $0 }).mapValues(\.count)
        let heard = stations.filter { counts[$0.id] != nil }
        stationCount = heard.count
        favorite = heard.sorted {
            let a = counts[$0.id, default: 0], b = counts[$1.id, default: 0]
            return a == b ? $0.name < $1.name : a > b
        }.first

        let credits = entries.map { byID[$0.catalogueTrackID ?? ""]?.artist ?? $0.artist }
        let artists = Dictionary(grouping: credits, by: { $0 }).mapValues(\.count)
        artist = artists.keys.sorted {
            let a = artists[$0, default: 0], b = artists[$1, default: 0]
            return a == b ? $0 < $1 : a > b
        }.first
        let frequency = Dictionary(grouping: tracks, by: \.artist).mapValues(\.count)
        let pick = matched.filter { $0.artistCreditType == nil }.min {
            frequency[$0.artist, default: 0] < frequency[$1.artist, default: 0]
        }
        rare = pick
        rarityCount = frequency[pick?.artist ?? "", default: 0]

        var previous: Date?
        var run = 0, longest = 0
        for song in entries {
            let day = calendar.startOfDay(for: song.foundAt)
            if day == previous { continue }
            if let previous, calendar.dateComponents([.day], from: previous, to: day).day == 1 {
                run += 1
            } else { run = 1 }
            previous = day
            longest = max(longest, run)
        }
        streak = longest
    }
}
