import CoreSpotlight
import Foundation

@main
struct CollectionSpotlightChecks {
    @MainActor
    static func main() throws {
        let catalogue = try JSONDecoder().decode(Catalogue.self, from: Data("""
        {"stations":[{"id":"a","name":"Flash FM"},{"id":"b","name":"Night Radio"},
                     {"id":"album","name":"The Album","kind":"album"}],"tracks":[
          {"id":"shared","title":"Song One","artist":"Artist One","stationIds":["a","b","album"],"isrcs":[]},
          {"id":"legacy","title":"Old Gold","artist":"Singer","stationIds":["b"],"isrcs":[]},
          {"id":"missing","title":"Uncollected","artist":"Singer","stationIds":["a"],"isrcs":[]}
        ]}
        """.utf8))
        let discovery = FoundSong(id: "url:original", title: "Song One (Edit)", artist: "Artist 1",
                                  appleMusicURL: nil, catalogueTrackID: "shared", foundAt: .now)
        let duplicate = FoundSong(id: "track:shared", title: "Song One", artist: "Artist One",
                                  appleMusicURL: nil, catalogueTrackID: "shared", foundAt: .distantPast)
        let other = FoundSong(id: "metadata:été|artist", title: "Été", artist: "Outside Artist",
                              appleMusicURL: nil, catalogueTrackID: nil, foundAt: .now)
        let collection = CollectedSong.collection(found: [duplicate, discovery, other],
                                                  collected: ["shared", "legacy"], catalogue: catalogue)
        precondition(collection.count == 3)
        let hit = collection.first { $0.id == "track:shared" }!
        precondition(hit.discovery?.id == discovery.id)
        let item = hit.searchableItem
        precondition(item.uniqueIdentifier == hit.id)
        precondition(item.attributeSet.title == "Song One · Artist One · Flash FM · Night Radio")
        precondition(item.attributeSet.artist == "Artist One")
        let keywords = Set(item.attributeSet.keywords ?? [])
        precondition(keywords == ["Song One", "Artist One", "Flash FM", "Night Radio", "Song One (Edit)", "Artist 1"])
        precondition(hit.matches("flash") && hit.matches("one") && !hit.matches("The Album"))
        let legacy = collection.first { $0.id == "track:legacy" }!
        precondition(legacy.discovery == nil && legacy.matches("Night Radio"))
        let unmatched = collection.first { $0.id == "discovery:" + other.id }!
        precondition(unmatched.track == nil && unmatched.matches("été") && unmatched.stations.isEmpty)
        precondition(!collection.contains { $0.matches("Uncollected") })
        print("PASS: collected-only indexing, result identity, legacy IDs, discovery aliases, and radio station keywords")
    }
}
