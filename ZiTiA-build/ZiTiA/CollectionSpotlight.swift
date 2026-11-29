import CoreSpotlight
import Foundation
import OSLog
import UniformTypeIdentifiers

/// The Collection screen and Spotlight use the same identity, including for legacy discoveries.
struct CollectedSong: Identifiable {
    let id: String
    let track: Track?
    let discovery: FoundSong?
    let title: String
    let artist: String
    let stations: [String]

    static func collection(found: [FoundSong], collected: Set<String>, catalogue: Catalogue?) -> [Self] {
        let tracks = catalogue?.tracks ?? []
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let radios = catalogue?.stations.filter(\.isRadio) ?? []
        var seen = Set<String>()
        var songs: [Self] = []

        func append(id: String, track: Track?, discovery: FoundSong?, title: String, artist: String) {
            guard seen.insert(id).inserted else { return }
            let stations = radios.filter { track?.stationIds.contains($0.id) == true }.map(\.name)
            songs.append(Self(id: id, track: track, discovery: discovery, title: title, artist: artist, stations: stations))
        }

        for song in found.sorted(by: { $0.foundAt > $1.foundAt }) {
            let track = song.catalogueTrackID.flatMap { byID[$0] }
            append(id: track.map { "track:" + $0.id } ?? "discovery:" + song.id, track: track,
                   discovery: song, title: track?.title ?? song.title, artist: track?.artist ?? song.artist)
        }
        for track in tracks where collected.contains(track.id) {
            append(id: "track:" + track.id, track: track, discovery: nil, title: track.title, artist: track.artist)
        }
        return songs
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || searchTerms.contains { $0.localizedStandardContains(query) }
    }

    var searchTerms: [String] {
        var seen = Set<String>()
        return ([title, artist] + stations + [discovery?.title, discovery?.artist].compactMap { $0 })
            .filter { seen.insert($0).inserted }
    }

    var searchableItem: CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .audio)
        // Home Screen search gives the visible item name more weight than keywords.
        let resultTitle = ([title, artist] + stations).joined(separator: " · ")
        attributes.title = resultTitle
        attributes.displayName = resultTitle
        attributes.artist = artist
        attributes.keywords = searchTerms
        attributes.contentDescription = ([artist] + stations).joined(separator: " · ")
        attributes.textContent = searchTerms.joined(separator: "\n")
        let item = CSSearchableItem(uniqueIdentifier: id, domainIdentifier: "fr.wonkrew.zitia.collection", attributeSet: attributes)
        item.expirationDate = .distantFuture
        return item
    }
}

extension CollectionStore {
    var collectionSongs: [CollectedSong] {
        CollectedSong.collection(found: foundSongs, collected: collected, catalogue: catalogue)
    }
}

@MainActor
final class CollectionSpotlight {
    private let index = CSSearchableIndex(name: "ZiTiACollection")
    private let manifestKey = "collectionSpotlightIdentifiers"
    private var indexedTerms: [String: [String]] = [:]
    private var needsUpdate = false
    private var updating = false

    func refresh(from store: CollectionStore) {
        needsUpdate = true
        guard !updating, CSSearchableIndex.isIndexingAvailable() else { return }
        updating = true
        Task {
            defer { updating = false }
            while needsUpdate {
                needsUpdate = false
                do {
                    try await update(store.collectionSongs)
                } catch {
                    indexedTerms.removeAll()
                    Logger(subsystem: "fr.wonkrew.zitia", category: "Spotlight")
                        .error("Collection indexing failed: \(error.localizedDescription, privacy: .public)")
                    // Uncommitted changes are retried on the next collection update or foreground entry.
                }
            }
        }
    }

    private func update(_ songs: [CollectedSong]) async throws {
        let defaults = UserDefaults.standard
        let known = Set(defaults.stringArray(forKey: manifestKey) ?? [])
        let current = Set(songs.map(\.id))
        let added = current.subtracting(known)
        if !added.isEmpty {
            // Remember in-flight additions so a later launch can remove them even after an interruption.
            defaults.set(Array(known.union(added)), forKey: manifestKey)
        }
        let changed = songs.filter { indexedTerms[$0.id] != $0.searchTerms }
        if !changed.isEmpty {
            try await index.indexSearchableItems(changed.map(\.searchableItem))
        }
        let removed = known.subtracting(current)
        if !removed.isEmpty {
            try await index.deleteSearchableItems(withIdentifiers: Array(removed))
            defaults.set(Array(current), forKey: manifestKey)
        }
        indexedTerms = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0.searchTerms) })
    }
}
