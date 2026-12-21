import SwiftUI

struct StationPassport: View {
    let station: Station
    let tracks: [Track]
    @ObservedObject var store: CollectionStore
    let select: (Station) -> Void

    // Editorial pairings based on the bundled track lists, not official affiliations.
    private static let profiles: [String: (LocalizedStringKey, LocalizedStringKey, String)] = [
        "afrobank-fm": ("Afrobeats · Amapiano", "Rolling bass and bright percussion carry the dance floor from Lagos to Johannesburg.", "worldwide-fm"),
        "back-country-radio": ("Country", "Steel guitars and the stories that keep you company on a long drive.", "v-rock"),
        "circoloco-records-radio": ("House · Techno", "Deep grooves for the hours between closing time and sunrise.", "the-vault-radio"),
        "cocoteo-fm": ("Reggaeton · Dembow", "A bass-heavy ride through Caribbean club music.", "radio-la-ola"),
        "dirty-south-classics": ("Southern hip-hop", "Big hooks and trunk-rattling beats from the Southern rap archives.", "vice-city-rap-radio"),
        "emotion-98-3": ("Soft rock · 98.3 FM", "Slow dances, soft harmonies and songs for the drive home.", "vice-city-fm"),
        "flash-fm": ("Pop · Dance", "A rush of pop hooks and glossy dance singles.", "vice-city-fm"),
        "gloriana-blues-radio": ("Blues", "Electric guitar answers some of the biggest voices in the blues.", "leonida-jazz-radio"),
        "honey-fm": ("R&B · Soul", "Silky slow jams meet the swing of classic R&B.", "emotion-98-3"),
        "kaleidoscope-fm": ("Global grooves", "Follow unexpected connections between voices and rhythms from around the world.", "worldwide-fm"),
        "leonida-jazz-radio": ("Jazz · Fusion", "Broken beats and live improvisation share the spotlight.", "worldwide-fm"),
        "radio-la-ola": ("Salsa · Tropical", "Brass and percussion bring a Caribbean street party to the dial.", "cocoteo-fm"),
        "radio-on-u": ("Dub · Reggae", "Echoes drift over deep bass lines and offbeat guitar.", "kaleidoscope-fm"),
        "stockyard-fm": ("Dance · Indie electronic", "Live bands and club producers find common ground on the dance floor.", "circoloco-records-radio"),
        "symphony-fm": ("Classical", "Orchestral drama for a quieter stretch of road.", "leonida-jazz-radio"),
        "the-chamber-106-6": ("Metal · 106.6 FM", "Thrash riffs and heavy metal anthems at full throttle.", "v-rock"),
        "the-vault-radio": ("Electronic · House", "A deep dig through hypnotic club cuts.", "stockyard-fm"),
        "vice-city-rap-radio": ("Hip-hop · Trap", "Contemporary rap with a Southern pulse.", "dirty-south-classics"),
        "vice-city-fm": ("New wave · Synth-pop", "Shimmering synths and eighties hooks light up the boulevard.", "flash-fm"),
        "v-rock": ("Hard rock", "Power chords and guitar solos built for the open highway.", "the-chamber-106-6"),
        "worldwide-fm": ("Soul · Electronic", "Jazz, soul and dance music spill into each other.", "leonida-jazz-radio"),
        "the-wipe-talk-radio": ("Talk radio", "A break from music for the voices of Leonida.", "")
    ]

    var body: some View {
        let eligible = tracks.filter { $0.artistCreditType == nil }
        let found = eligible.filter { store.collected.contains($0.id) }
        let ids = Set(found.map(\.id))
        let dates = store.foundSongs.filter {
            $0.foundAt != .distantPast && ids.contains($0.catalogueTrackID ?? "")
        }.sorted { $0.foundAt < $1.foundAt }
        let artists = Dictionary(grouping: found, by: \.artist).sorted {
            $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
        }
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                let profile = Self.profiles[station.id]
                if let profile {
                    Text(profile.0).font(.headline)
                    Text(profile.1).foregroundStyle(.secondary)
                }
                if !eligible.isEmpty {
                    Divider()
                    MasteryLink(mastery: StationMastery(station: station, count: found.count, total: eligible.count))
                }
                if let first = dates.first, let last = dates.last {
                    Divider()
                    milestone("First discovery", song: first)
                    if first.id != last.id { milestone("Latest discovery", song: last) }
                    if Set(dates.compactMap(\.catalogueTrackID)).count == eligible.count {
                        LabeledContent("Completed", value: last.foundAt.formatted(date: .abbreviated, time: .omitted))
                    }
                }
                if let top = artists.first {
                    Divider()
                    Text("Most discovered artists").font(.headline)
                    ForEach(artists.prefix(3), id: \.key) { artist in
                        VStack(spacing: 5) {
                            LabeledContent(artist.key, value: artist.value.count.formatted())
                            ProgressView(value: Double(artist.value.count), total: Double(top.value.count))
                                .accessibilityHidden(true)
                        }
                    }
                } else if !eligible.isEmpty {
                    Text("Scan songs during gameplay to fill your passport.").foregroundStyle(.secondary)
                }
                if let profile, let other = store.catalogue?.stations.first(where: { $0.id == profile.2 }) {
                    Divider()
                    Button { select(other) } label: {
                        HStack(spacing: 12) {
                            StationCover(station: other, label: "RADIO").frame(width: 56, height: 56)
                            Text("Similar station · \(other.name)").font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").accessibilityHidden(true)
                        }.contentShape(Rectangle())
                    }.buttonStyle(CoverPressStyle())
                }
            }.multilineTextAlignment(.leading).font(.subheadline).padding(.top, 12).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Station passport", systemImage: "book.closed.fill").font(.headline)
        }.padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func milestone(_ label: LocalizedStringKey, song: FoundSong) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "record.circle").foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.caption.bold()).foregroundStyle(.secondary)
                Text(song.title).font(.headline)
                Text(song.foundAt, style: .date).font(.caption)
            }
        }.accessibilityElement(children: .combine)
    }
}
