import Foundation

struct ClueDiscovery: Identifiable {
    let id: String
    let title: String
    let artist: String
    let stations: [String]
    let firstStation: String

    init?(id: String, title: String, artist: String, stations: [String]) {
        guard let firstStation = stations.first else { return nil }
        self.id = id
        self.title = title
        self.artist = artist
        self.stations = stations
        self.firstStation = firstStation
    }
}

struct ClueRound {
    enum Stage { case compose, preview, guess, solved, revealed, chooseDiscovery }

    let discovery: ClueDiscovery
    var station: String
    var clue = ""
    var guess = ""
    var missed = false
    var stage = Stage.compose

    init(_ discovery: ClueDiscovery) {
        self.discovery = discovery
        self.station = discovery.firstStation
    }

    var cardText: String { clue.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canPreview: Bool { (1...180).contains(cardText.count) }
    var canGuess: Bool { !Self.answerKey(guess).isEmpty }

    mutating func submitGuess() {
        guard stage == .guess, canGuess else { return }
        if Self.answerKey(guess) == Self.answerKey(discovery.title) {
            stage = .solved
        } else {
            missed = true
        }
    }

    private static func answerKey(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }
}
