import Combine
import Foundation
import ShazamKit

struct Catalogue: Decodable {
    let stations: [Station]
    let tracks: [Track]
}
struct Station: Decodable, Identifiable {
    let id: String
    let name: String
    var isRadio: Bool { kind != "album" && kind != "dj_playlist" }
    let featuredStationURL: URL?
    let kind: String?
    let trackOrder: [String]?
    let coverAssetName: String?
    let coverLogoAssetName: String?
}
struct TrackAlias: Decodable {
    let title: String
    let artist: String
}
struct Track: Decodable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let stationIds: [String]
    let isrcs: [String]
    let appleMusicIDs: [String]?
    let spotifyURL: URL?
    let deezerURL: URL?
    let artistCreditType: String?
    let reviewedAliases: [TrackAlias]?
}

struct FoundSong: Codable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let appleMusicURL: URL?
    var artworkURL: URL? = nil
    let catalogueTrackID: String?
    let foundAt: Date
}

struct HuntProgress: Codable {
    let week: Int
    let stationID: String
    var tracks: Set<String>
}

struct StationHunt {
    static let goal = 2
    // January 5, 1970 was a Monday. UTC keeps the hunt consistent across time zones.
    static let epoch = Date(timeIntervalSince1970: 4 * 86_400)
    static let weekLength: TimeInterval = 7 * 86_400
    let week: Int
    let station: Station

    init?(date: Date, stations: [Station]) {
        guard !stations.isEmpty else { return nil }
        week = Int(floor(date.timeIntervalSince(Self.epoch) / Self.weekLength))
        // SplitMix64 gives every device the same random selection for a UTC week.
        // Swift's built-in Hasher uses a different seed for each process.
        var seed = UInt64(bitPattern: Int64(week)) &+ 0x9E3779B97F4A7C15
        seed = (seed ^ (seed >> 30)) &* 0xBF58476D1CE4E5B9
        seed = (seed ^ (seed >> 27)) &* 0x94D049BB133111EB
        seed ^= seed >> 31
        let orderedStations = stations.sorted { $0.id < $1.id }
        station = orderedStations[Int(seed % UInt64(orderedStations.count))]
    }

    func tracks(in progress: HuntProgress?) -> Set<String> {
        guard let progress, progress.week == week, progress.stationID == station.id else { return [] }
        return progress.tracks
    }
}

@MainActor final class CollectionStore: ObservableObject {
    static let shared = CollectionStore()
    let spotlight = CollectionSpotlight()
    @Published var collected: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(collected), forKey: "collectedTracks")
            spotlight.refresh(from: self)
        }
    }
    @Published var foundSongs: [FoundSong] {
        didSet {
            if let data = try? JSONEncoder().encode(foundSongs) {
                UserDefaults.standard.set(data, forKey: "foundSongs")
                spotlight.refresh(from: self)
            }
        }
    }
    @Published private(set) var huntProgress: HuntProgress?
    private lazy var huntStations: [Station] = {
        guard let catalogue else { return [] }
        let eligibleTracks = catalogue.tracks.filter { $0.artistCreditType == nil }
        return catalogue.stations.filter { station in
            station.isRadio && eligibleTracks.lazy.filter { $0.stationIds.contains(station.id) }
                .prefix(StationHunt.goal).count == StationHunt.goal
        }.sorted { $0.id < $1.id }
    }()

    func hunt(on date: Date) -> StationHunt? {
        StationHunt(date: date, stations: huntStations)
    }

    private func recordHuntScan(_ track: Track, at date: Date) -> Bool {
        guard let hunt = hunt(on: date), track.artistCreditType == nil,
              track.stationIds.contains(hunt.station.id) else { return false }
        var tracks = hunt.tracks(in: huntProgress)
        guard tracks.count < StationHunt.goal, tracks.insert(track.id).inserted else { return false }
        let progress = HuntProgress(week: hunt.week, stationID: hunt.station.id, tracks: tracks)
        guard let data = try? JSONEncoder().encode(progress) else { return false }
        UserDefaults.standard.set(data, forKey: "weeklyStationHunt")
        huntProgress = progress
        return tracks.count == StationHunt.goal
    }

    let catalogue: Catalogue?
    init() {
        if let data = UserDefaults.standard.data(forKey: "weeklyStationHunt") {
            huntProgress = try? JSONDecoder().decode(HuntProgress.self, from: data)
        }
        if let data = UserDefaults.standard.data(forKey: "foundSongs"),
           let saved = try? JSONDecoder().decode([FoundSong].self, from: data) {
            foundSongs = saved
        } else { foundSongs = [] }
        collected = Set(UserDefaults.standard.stringArray(forKey: "collectedTracks") ?? [])
        if let url = Bundle.main.url(forResource: "gta-vi", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            catalogue = try? JSONDecoder().decode(Catalogue.self, from: data)
        } else { catalogue = nil }
        reconcileDiscoveries()
        spotlight.refresh(from: self)
    }
    private func reconcileDiscoveries() {
        guard let tracks = catalogue?.tracks else { return }
        for song in foundSongs where song.catalogueTrackID == nil {
            let matches = tracks.filter { metadataMatches($0, title: song.title, artist: song.artist) }
            guard matches.count == 1, let track = matches.first else { continue }
            collected.insert(track.id)
            if let index = foundSongs.firstIndex(where: { $0.id == song.id }) {
                foundSongs[index] = FoundSong(id: song.id, title: song.title, artist: song.artist,
                    appleMusicURL: song.appleMusicURL, artworkURL: song.artworkURL, catalogueTrackID: track.id, foundAt: song.foundAt)
            }
        }
    }
    func save(_ item: SHMatchedMediaItem, track: Track?) -> (id: String, isNew: Bool, completedHunt: Bool)? {
        guard let title = item.title.flatMap({ $0.isEmpty ? nil : $0 }) ?? track?.title,
              let artist = item.artist.flatMap({ $0.isEmpty ? nil : $0 }) ?? track?.artist else { return nil }
        // Prefer a stable catalogue ID for catalogue tracks. For other songs,
        // use a provider URL if available and fall back to title plus artist.
        let key = track.map { "track:" + $0.id } ?? item.appleMusicURL.map { "url:" + $0.absoluteString }
            ?? "metadata:" + (title + "|" + artist).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let song = FoundSong(id: key, title: title, artist: artist,
                             appleMusicURL: item.appleMusicURL, artworkURL: item.artworkURL, catalogueTrackID: track?.id,
                             foundAt: Date())
        let existingIndex = foundSongs.firstIndex { ($0.catalogueTrackID.map { "track:" + $0 } ?? $0.id) == key }
        let isNew = existingIndex == nil && !(track.map { collected.contains($0.id) } ?? false)
        if let index = existingIndex {
            // Keep the original discovery date, while retaining a newer provider link.
            let old = foundSongs[index]
            foundSongs[index] = FoundSong(id: key, title: title, artist: artist,
                appleMusicURL: item.appleMusicURL ?? old.appleMusicURL, artworkURL: item.artworkURL ?? old.artworkURL,
                catalogueTrackID: track?.id ?? old.catalogueTrackID, foundAt: old.foundAt)
        } else { foundSongs.insert(song, at: 0) }
        let completedHunt = track.map { recordHuntScan($0, at: song.foundAt) } ?? false
        return (existingIndex.map { foundSongs[$0].id } ?? key, isNew, completedHunt)
    }
    func updateArtwork(_ url: URL, track: Track? = nil, foundSongID: String? = nil) {
        let index = foundSongs.firstIndex { song in
            if let track { return song.catalogueTrackID == track.id }
            return song.id == foundSongID
        }
        if let index {
            let old = foundSongs[index]
            foundSongs[index] = FoundSong(id: old.id, title: old.title, artist: old.artist,
                appleMusicURL: old.appleMusicURL, artworkURL: url,
                catalogueTrackID: old.catalogueTrackID, foundAt: old.foundAt)
        } else if let track, collected.contains(track.id) {
            foundSongs.insert(FoundSong(id: "track:" + track.id, title: track.title, artist: track.artist,
                appleMusicURL: nil, artworkURL: url, catalogueTrackID: track.id, foundAt: .distantPast), at: foundSongs.endIndex)
        }
    }
    func artistMissionSongTitle(for track: Track) -> String? {
        func normalized(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        let artist = normalized(track.artist)
        let title = normalized(track.title)
        guard !artist.isEmpty, !title.isEmpty else { return nil }
        func qualifies(_ candidateArtist: String, _ candidateTitle: String) -> Bool {
            let other = normalized(candidateTitle)
            return normalized(candidateArtist) == artist && !other.isEmpty && other != title
        }
        let tracks = catalogue?.tracks ?? []
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        for song in foundSongs.sorted(by: { $0.foundAt < $1.foundAt }) {
            guard song.catalogueTrackID != track.id else { continue }
            let matched = song.catalogueTrackID.flatMap { byID[$0] }
            let candidateTitle = matched?.title ?? song.title
            if qualifies(matched?.artist ?? song.artist, candidateTitle) {
                return candidateTitle
            }
        }
        // Some older collections have only catalogue IDs.
        return tracks.first { collected.contains($0.id) && qualifies($0.artist, $0.title) }?.title
    }
    func match(_ item: SHMatchedMediaItem) -> Track? {
        guard let tracks = catalogue?.tracks else { return nil }
        if let appleMusicID = item.appleMusicID, !appleMusicID.isEmpty {
            let matches = tracks.filter { ($0.appleMusicIDs ?? []).contains(appleMusicID) }
            if matches.count == 1 { return matches.first }
            if matches.count > 1 { return nil }
        }
        if let isrc = item.isrc, !isrc.isEmpty {
            let matches = tracks.filter { $0.isrcs.contains { $0.caseInsensitiveCompare(isrc) == .orderedSame } }
            if matches.count == 1 { return matches.first }
            if matches.count > 1 { return nil }
        }
        // The titles and artists are source-verified. Exact metadata matching is
        // provisional until each recording has been tested with ShazamKit.
        guard let title = item.title, let artist = item.artist else { return nil }
        let matches = tracks.filter { metadataMatches($0, title: title, artist: artist) }
        return matches.count == 1 ? matches.first : nil
    }
    private func metadataMatches(_ track: Track, title: String, artist: String) -> Bool {
        guard track.artistCreditType == nil else { return false }
        func normalized(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: "‘", with: "'")
                .replacingOccurrences(of: "ʼ", with: "'")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func normalizedTitle(_ value: String) -> String {
            var result = normalized(value)
            if track.stationIds.contains("gta-vi-the-album-deluxe") {
                // Apple Music singles may append only the soundtrack name. Keep
                // version information such as remix, live, and featured artists.
                let suffix = #"\s*(?:\(from\s+gta\s*vi\s*:\s*the album\)|\[from\s+gta\s*vi\s*:\s*original score\])\s*$"#
                result = result.replacingOccurrences(of: suffix, with: "", options: [.regularExpression, .caseInsensitive])
            }
            return result
        }
        func isSame(_ t: String, _ a: String) -> Bool {
            normalizedTitle(t) == normalizedTitle(title) && normalized(a) == normalized(artist)
        }
        return isSame(track.title, track.artist) || (track.reviewedAliases ?? []).contains { isSame($0.title, $0.artist) }
    }
}

