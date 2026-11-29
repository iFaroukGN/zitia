import Foundation

/// Metadata for the most recently dated discovery, independent of playback.
@MainActor
struct DiscoveryPreview {
    let song: FoundSong
    let radioNames: [String]

    static func latest(in songs: [FoundSong], catalogue: Catalogue?) -> DiscoveryPreview? {
        // Undated legacy entries cannot establish which song was discovered last.
        guard let song = songs.filter({ $0.foundAt > .distantPast }).sorted(by: {
            $0.foundAt == $1.foundAt ? $0.id < $1.id : $0.foundAt > $1.foundAt
        }).first else { return nil }
        let track = catalogue?.tracks.first { $0.id == song.catalogueTrackID }
        var seen = Set<String>()
        let radios = (catalogue?.stations ?? []).filter {
            $0.isRadio && (track?.stationIds.contains($0.id) ?? false) && seen.insert($0.name).inserted
        }.map(\.name)
        return DiscoveryPreview(song: song, radioNames: radios)
    }

    var announcement: String {
        if radioNames.isEmpty {
            return String(localized: "Here is a preview of \(song.title) by \(song.artist).")
        }
        let language = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        let stations = radioNames.formatted(.list(type: .and).locale(language))
        return String(localized: "Here is a preview of \(song.title) by \(song.artist), featured on \(stations).")
    }
}
