import Foundation
// Run against a compiled ZiTiA.app; see SIRI.md for the command.
guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift LocalizationChecks.swift /path/to/ZiTiA.app")
}
let app = CommandLine.arguments[1]
let expected: [(String, String, String, String)] = [
    ("en", "Collection", "1 song", "2 songs"),
    ("fr", "Collection", "1 morceau", "2 morceaux"),
    ("es", "Colección", "1 canción", "2 canciones"),
    ("pt-BR", "Coleção", "1 música", "2 músicas"),
    ("de", "Sammlung", "1 Song", "2 Songs"),
    ("it", "Raccolta", "1 brano", "2 brani")
]
for (language, collection, one, two) in expected {
    let bundle = Bundle(path: "\(app)/\(language).lproj")!
    let locale = Locale(identifier: language)
    precondition(String(localized: "Collection", bundle: bundle, locale: locale) == collection)
    for (count, wanted) in [(1, one), (2, two)] {
        let actual = String(localized: "\(count) songs", bundle: bundle, locale: locale)
        precondition(actual == wanted, "\(language): \(actual) != \(wanted)")
    }
    let title = "Run Away With Me", artist = "Carly Rae Jepsen"
    let sentence = String(localized: "Collected \(title) by \(artist).", bundle: bundle, locale: locale)
    precondition(sentence.contains(title) && sentence.contains(artist) && !sentence.contains("%@"))
    let permission = bundle.localizedString(forKey: "NSMicrophoneUsageDescription", value: nil, table: "InfoPlist")
    precondition(permission.contains("ZiTiA") && permission != "NSMicrophoneUsageDescription")
    print("PASS \(language): \(collection); \(one); \(two); \(sentence)")
}
let fallback = Bundle.preferredLocalizations(from: expected.map(\.0), forPreferences: ["nl", "en"])
precondition(fallback == ["en"], "Unsupported languages must fall back to English")
let brazil = Bundle.preferredLocalizations(from: expected.map(\.0), forPreferences: ["pt-BR"])
precondition(brazil == ["pt-BR"])
print("PASS: language selection, English fallback, plurals, interpolation, and localized permission text")
