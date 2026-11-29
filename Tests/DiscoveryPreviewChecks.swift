import Foundation

@main
struct DiscoveryPreviewChecks {
    @MainActor
    static func main() throws {
        func song(_ id: String, at date: Date, trackID: String? = "track") -> FoundSong {
            FoundSong(id: id, title: "Run Away With Me", artist: "Carly Rae Jepsen",
                      appleMusicURL: nil, catalogueTrackID: trackID, foundAt: date)
        }
        let data = Data("""
        {"stations":[
          {"id":"flash","name":"Flash FM"},
          {"id":"album","name":"The Album","kind":"album"},
          {"id":"other","name":"Other Radio"},
          {"id":"flash-copy","name":"Flash FM"}
        ],"tracks":[
          {"id":"track","title":"Run Away With Me","artist":"Carly Rae Jepsen",
           "stationIds":["flash","album","other","flash-copy"],"isrcs":[]}
        ]}
        """.utf8)
        let catalogue = try JSONDecoder().decode(Catalogue.self, from: data)
        let older = song("older", at: Date(timeIntervalSince1970: 100))
        let newer = song("newer", at: Date(timeIntervalSince1970: 200))
        let legacy = song("legacy", at: .distantPast)
        precondition(DiscoveryPreview.latest(in: [], catalogue: catalogue) == nil)
        precondition(DiscoveryPreview.latest(in: [legacy], catalogue: catalogue) == nil)
        let latest = DiscoveryPreview.latest(in: [newer, legacy, older], catalogue: catalogue)!
        precondition(latest.song.id == "newer", "Selection must follow dates rather than array order")
        precondition(latest.radioNames == ["Flash FM", "Other Radio"], "Exclude albums and duplicate credits")
        precondition(latest.announcement == "Here is a preview of Run Away With Me by Carly Rae Jepsen, featured on Flash FM and Other Radio.")
        let unknown = DiscoveryPreview.latest(in: [song("unknown", at: .now, trackID: nil)], catalogue: catalogue)!
        precondition(unknown.radioNames.isEmpty)
        precondition(unknown.announcement == "Here is a preview of Run Away With Me by Carly Rae Jepsen.")
        let noCatalogue = DiscoveryPreview.latest(in: [newer], catalogue: nil)!
        precondition(noCatalogue.radioNames.isEmpty, "Discovery playback must not require a catalogue match")
        let tied = song("aaa", at: newer.foundAt)
        precondition(DiscoveryPreview.latest(in: [newer, tied], catalogue: catalogue)?.song.id == "aaa")
        print("PASS: latest dated discovery, legacy entries, missing catalogue, radio filtering, deduplication, and spoken credits")
    }
}
