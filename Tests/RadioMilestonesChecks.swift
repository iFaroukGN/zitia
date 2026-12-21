import Foundation

@main struct RadioMilestonesChecks {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "ZiTiA/gta-vi.json"))
        let catalogue = try JSONDecoder().decode(Catalogue.self, from: data)
        let empty = StationMastery.gallery(catalogue, collected: [])
        precondition(empty.allSatisfy { $0.earned.isEmpty && $0.total > 0 })
        let complete = StationMastery.gallery(catalogue, collected: Set(catalogue.tracks.map(\.id)))
        precondition(complete.allSatisfy { $0.earned.last == .legend })
        precondition(MasteryRank.allCases.map { $0.required(31) } == [1, 8, 16, 24, 31])
        let station = empty.first!.station
        let tracks = catalogue.tracks.filter { $0.stationIds.contains(station.id) && $0.artistCreditType == nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func date(_ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
        }
        func song(_ index: Int, _ date: Date) -> FoundSong {
            let track = tracks[index]
            return FoundSong(id: track.id, title: track.title, artist: track.artist, appleMusicURL: nil,
                             catalogueTrackID: track.id, foundAt: date)
        }
        let history = RadioRecap.discoveries([
            song(0, date(3, 10)), song(0, date(3, 7)), song(1, date(3, 8)), song(2, date(3, 9)),
            song(3, date(3, 9)), song(4, date(4, 1)), song(5, .distantPast), song(6, date(6, 1))
        ], now: date(5, 1))
        let month = RadioRecap(discoveries: history, catalogue: catalogue,
                               period: calendar.dateInterval(of: .month, for: date(3, 7))!, calendar: calendar)
        precondition(month.songs.count == 4 && month.streak == 3 && month.songs.first?.id == tracks[0].id)
        precondition(month.favorite?.id == station.id && month.rare != nil && month.artist != nil)
        let year = RadioRecap(discoveries: history, catalogue: catalogue,
                              period: calendar.dateInterval(of: .year, for: date(3, 7))!, calendar: calendar)
        precondition(year.songs.count == 5 && year.streak == 3)
        print("Passed mastery and recap checks for \(empty.count) eligible stations")
    }
}
