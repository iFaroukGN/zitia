import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

extension MasteryRank {
    var ink: Color {
        switch self {
        case .listener: RadioPrint.blush
        case .regular: .mint
        case .fan: .cyan
        case .superfan: RadioPrint.coral
        case .legend: RadioPrint.amber
        }
    }

    var symbol: String {
        switch self {
        case .listener: "headphones"
        case .regular: "radio.fill"
        case .fan: "heart.fill"
        case .superfan: "star.fill"
        case .legend: "crown.fill"
        }
    }
}

private struct RadioSleeve: View {
    let station: Station?
    let ink: Color
    let symbol: String

    private var vinyl: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: [
                .black, .white.opacity(0.23), .black, .black, .white.opacity(0.1),
                .black, .white.opacity(0.28), .black, .black, .white.opacity(0.12), .black
            ], center: .center))
            .background(Color(white: 0.045), in: Circle())
            ForEach(0..<24, id: \.self) { i in
                Circle().strokeBorder(.white.opacity(i % 6 == 0 ? 0.23 : 0.08), lineWidth: 0.65)
                    .padding(4 + CGFloat(i) * 2.2)
            }
            Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1)
            Circle().fill(ink).scaleEffect(0.36)
            Circle().strokeBorder(.black.opacity(0.35), lineWidth: 2).scaleEffect(0.32)
            Circle().fill(.black).frame(width: 8, height: 8)
        }
    }

    private var seal: some View {
        ZStack {
            Image(systemName: "seal.fill").resizable().scaledToFit()
                .foregroundStyle(LinearGradient(colors: [
                    .white, ink, .white.opacity(0.94), ink, ink
                ], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().strokeBorder(.black.opacity(0.7), lineWidth: 1).padding(10)
            Image(systemName: symbol).resizable().scaledToFit()
                .foregroundStyle(.black).padding(21)
        }
        .frame(width: 72, height: 72)
        .rotationEffect(.degrees(12))
        .shadow(color: .black.opacity(0.4), radius: 4, y: 3)
    }

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width * 0.62
            ZStack {
                vinyl.frame(width: side * 0.98, height: side * 0.98)
                    .offset(x: side * 0.25)
                Group {
                    if let station {
                        StationCover(station: station, label: "RADIO")
                    } else {
                        RecordCover(title: "ZiTiA", subtitle: "", seed: "wrapped")
                            .overlay { Image(systemName: "waveform").font(.largeTitle.bold()) }
                    }
                }
                    .frame(width: side + 6, height: side + 6)
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.35)))
                    .shadow(color: .black.opacity(0.6), radius: 8, x: 5, y: 5)
                    .offset(x: -side * 0.25)
            }
            .rotationEffect(.degrees(-8))
            .shadow(color: .black.opacity(0.45), radius: 13, y: 12)
            .overlay(alignment: .bottomTrailing) {
                seal.offset(x: side * 0.065, y: 1)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1.37, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct RadioPoster: View, Transferable {
    enum Design {
        case award(StationMastery, MasteryRank)
        case wrapped(RadioRecap, String, Data?)
    }
    let design: Design

    var body: some View {
        Group {
            switch design {
            case let .award(mastery, rank):
                award(mastery, rank)
            case let .wrapped(recap, period, photo):
                wrapped(recap, period, photo)
            }
        }.foregroundStyle(.white).multilineTextAlignment(.leading)
    }

    private func award(_ mastery: StationMastery, _ rank: MasteryRank) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("ZiTiA").font(.title2.weight(.black)).italic()
                Spacer()
                Text("STATION MASTERY").font(.caption.bold()).tracking(1.5)
            }
            RadioSleeve(station: mastery.station, ink: rank.ink, symbol: rank.symbol)
                .padding(.vertical, 12)
            HStack(spacing: 10) {
                Text(mastery.station.name).font(.title3.bold())
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ForEach(MasteryRank.allCases) { tier in
                        Capsule().fill(tier.rawValue <= rank.rawValue ? rank.ink : .white.opacity(0.22))
                            .frame(width: 13, height: 5)
                    }
                }.accessibilityHidden(true)
            }
            Text(rank.name.uppercased())
                .font(.system(size: 86, weight: .black)).fontWidth(.compressed).italic()
                .tracking(-1.5).lineLimit(1).minimumScaleFactor(0.28)
                .foregroundStyle(rank.ink).padding(.trailing, 6)
            Divider().overlay(Color.white.opacity(0.36)).padding(.bottom, 14)
            HStack {
                Image(systemName: "waveform").foregroundStyle(rank.ink).accessibilityHidden(true)
                Text("\(mastery.count) / \(mastery.total) discovered")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                Spacer()
                Text(verbatim: String(format: "%02d / %02d", rank.rawValue + 1, MasteryRank.allCases.count))
                    .font(.caption.monospaced().bold()).foregroundStyle(rank.ink)
                    .accessibilityHidden(true)
            }
        }
        .padding(24)
        .background { sleeveBackdrop(mastery.station, ink: rank.ink) }
    }

    private func sleeveBackdrop(_ station: Station?, ink: Color) -> some View {
        GeometryReader { bounds in
            ZStack {
                Color(red: 0.055, green: 0.044, blue: 0.085)
                if let art = station?.coverAssetName {
                    Image(art).resizable().scaledToFill()
                        .frame(width: bounds.size.width, height: bounds.size.height)
                        .blur(radius: 36, opaque: true)
                        .opacity(0.78)
                }
                RadialGradient(colors: [ink.opacity(0.58), .clear], center: .leading,
                               startRadius: 0, endRadius: bounds.size.width * 0.85)
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.65), location: 0),
                    .init(color: .clear, location: 0.36),
                    .init(color: Color(red: 0.05, green: 0.035, blue: 0.09), location: 0.7),
                    .init(color: .black, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .clipped()
        }
    }

    private func stat(_ label: Text, _ value: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(RadioPrint.amber)
                .frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                label.font(.caption.bold()).textCase(.uppercase).tracking(1)
                    .foregroundStyle(.white.opacity(0.7))
                Text(value).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func wrapped(_ recap: RadioRecap, _ period: String, _ photo: Data?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("ZiTiA WRAPPED").font(.title3.weight(.black)).fontWidth(.condensed).italic()
                    Spacer()
                    Text(period).font(.caption.bold()).tracking(1).textCase(.uppercase)
                }
                RadioSleeve(station: recap.favorite, ink: RadioPrint.amber, symbol: "waveform")
                    .padding(.vertical, 12)
                if let station = recap.favorite {
                    Label(station.name, systemImage: "radio").font(.title3.bold())
                        .accessibilityLabel("Favorite station").accessibilityValue(station.name)
                }
                Text(recap.personality.uppercased())
                    .font(.system(size: 76, weight: .black)).fontWidth(.compressed).italic()
                    .tracking(-1).lineLimit(1).minimumScaleFactor(0.25)
                    .foregroundStyle(RadioPrint.amber).padding(.trailing, 5)
                    .padding(.vertical, 6)
            }
            .padding([.horizontal, .top], 24)
            .background { sleeveBackdrop(recap.favorite, ink: RadioPrint.amber) }

            VStack(alignment: .leading, spacing: 16) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Label("\(recap.songs.count) songs", systemImage: "music.note")
                        Spacer()
                        Label("\(recap.streak)-day streak", systemImage: "flame.fill")
                    }
                    VStack(alignment: .leading) {
                        Label("\(recap.songs.count) songs", systemImage: "music.note")
                        Label("\(recap.streak)-day streak", systemImage: "flame.fill")
                    }
                }
                .font(.headline.monospacedDigit())
                .padding(.vertical, 12)
                .overlay(alignment: .top) { Divider().overlay(.white.opacity(0.35)) }
                .overlay(alignment: .bottom) { Divider().overlay(.white.opacity(0.35)) }
                if let artist = recap.artist { stat(Text("Most discovered artist"), artist, icon: "music.mic") }
                if let first = recap.songs.first {
                    let sameTrack = recap.rare.map { $0.id == first.catalogueTrackID } ?? false
                    let label = sameTrack
                        ? Text("\(Text("First discovery")) · \(Text("Rarest discovery"))")
                        : Text("First discovery")
                    stat(label, first.title + " · " + first.artist, icon: sameTrack ? "sparkles" : "record.circle")
                    if let rare = recap.rare, !sameTrack {
                        stat(Text("Rarest discovery"), rare.title + " · " + rare.artist, icon: "sparkles")
                    }
                }
                if let photo, let image = UIImage(data: photo) {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel("Most memorable screenshot")
                }
            }
            .padding([.horizontal, .bottom], 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black)
    }

    nonisolated static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { poster in try await poster.pngData() }
    }

    @MainActor func pngData() throws -> Data {
        let renderer = ImageRenderer(content: self.frame(width: 400)
            .environment(\.dynamicTypeSize, .large).environment(\.colorScheme, .dark))
        renderer.scale = 3
        guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    var preview: some View {
        VStack(spacing: 16) {
            self.clipShape(RoundedRectangle(cornerRadius: 12))
            shareButton
        }.frame(maxWidth: 440)
    }

    var shareButton: some View {
        ReviewShareButton(item: self, title: "ZiTiA", filename: "zitia-radio.png", makePNG: pngData) {
            Label("Share card", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
        }.buttonStyle(.borderedProminent).foregroundStyle(.black)
    }
}

struct RankProgress: View {
    let mastery: StationMastery

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(MasteryRank.allCases) { rank in
                    let earned = mastery.earned.contains(rank)
                    VStack(spacing: 5) {
                        Image(systemName: earned ? rank.symbol : "lock.fill")
                            .font(.caption.bold()).foregroundStyle(earned ? rank.ink : Color.secondary)
                        Capsule().fill(earned ? rank.ink : Color.primary.opacity(0.18))
                            .frame(height: 4)
                    }
                }
            }.accessibilityHidden(true)
            if let next = mastery.next {
                Text("\(next.required(mastery.total) - mastery.count) more for \(next.name)")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("All five awards unlocked").font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(mastery.earned.count) / \(MasteryRank.allCases.count) awards")
    }
}

struct MasteryLink: View {
    let mastery: StationMastery

    var body: some View {
        NavigationLink {
            MasteryDetail(mastery: mastery)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(mastery.earned.last?.name ?? String(localized: "Station mastery")).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                }
                RankProgress(mastery: mastery)
            }
            .padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(CoverPressStyle())
    }
}

struct MasteryDetail: View {
    let mastery: StationMastery
    @State private var selected: MasteryRank?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let rank = selected ?? mastery.earned.last {
                    RadioPoster(design: .award(mastery, rank)).preview
                        .id(rank).transition(.opacity)
                } else {
                    StationCover(station: mastery.station, label: "RADIO").frame(width: 155, height: 155)
                    Text("Scan your first song from this station to earn Listener.")
                }
                ForEach(MasteryRank.allCases) { rank in
                    let earned = mastery.earned.contains(rank)
                    Button { selected = rank } label: {
                        HStack {
                            Image(systemName: earned ? rank.symbol : "lock.fill").frame(width: 26)
                            (size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())) {
                                Text(rank.name).bold()
                                if !size.isAccessibilitySize { Spacer() }
                                Text("\(rank.required(mastery.total)) / \(mastery.total)").monospacedDigit()
                            }
                            if rank == (selected ?? mastery.earned.last) { Image(systemName: "checkmark.circle.fill") }
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .foregroundStyle(earned ? rank.ink : Color.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(CoverPressStyle()).disabled(!earned)
                    .accessibilityAddTraits(rank == (selected ?? mastery.earned.last) ? .isSelected : [])
                }
            }.padding(20)
                .animation(reduced ? nil : .smooth(duration: 0.24), value: selected)
                .sensoryFeedback(.selection, trigger: selected)
        }.navigationTitle(mastery.station.name).navigationBarTitleDisplayMode(.inline)
            .modifier(CatalogueBackdrop(tint: RadioPrint.midnight))
    }
}

struct MasteryGallery: View {
    @Namespace private var covers
    @Environment(\.dynamicTypeSize) private var size
    @ObservedObject var store: CollectionStore
    var body: some View {
        let medals = StationMastery.gallery(store.catalogue, collected: store.collected)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text("\(medals.flatMap(\.earned).count) / \(medals.count * MasteryRank.allCases.count) awards")
                    .font(.title.bold()).italic()
                ForEach(medals) { medal in
                    NavigationLink {
                        MasteryDetail(mastery: medal)
                            .coverTransition(id: medal.id, in: covers)
                    } label: {
                        (size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))) {
                            StationCover(station: medal.station, label: "RADIO")
                                .frame(width: 74, height: 74)
                                .matchedTransitionSource(id: medal.id, in: covers)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(medal.station.name).font(.headline)
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                                }
                                if let rank = medal.earned.last {
                                    Text(rank.name).font(.subheadline.bold()).foregroundStyle(rank.ink)
                                }
                                RankProgress(mastery: medal)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .padding(16).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(CoverPressStyle())
                }
            }.padding(20)
        }.navigationTitle("Station mastery").modifier(CatalogueBackdrop(tint: RadioPrint.midnight))
    }
}

struct WrappedScreen: View {
    @ObservedObject var store: CollectionStore
    @ObservedObject var diary: RadioDiary
    let scrapbook: [ScrapbookSong]
    @Environment(\.calendar) private var calendar
    @State private var annual = false
    @State private var anchor = Date()
    @State private var memoryID: UUID?
    @State private var photo: Data?
    @State private var loadedID: UUID?

    private func title(_ date: Date) -> String {
        annual ? date.formatted(.dateTime.year()) : date.formatted(.dateTime.month(.wide).year())
    }

    var body: some View {
        let now = Date()
        let history = RadioRecap.discoveries(store.foundSongs, now: now)
        let unit: Calendar.Component = annual ? .year : .month
        let periods = Set((history.map(\.foundAt) + [now]).compactMap { calendar.dateInterval(of: unit, for: $0)?.start }).sorted(by: >)
        let requested = calendar.dateInterval(of: unit, for: anchor)?.start
        let start = periods.first { $0 == requested } ?? periods.first ?? now
        ScrollView {
            VStack(spacing: 18) {
                Picker("Period", selection: $annual) {
                    Text("Monthly").tag(false)
                    Text("Annual").tag(true)
                }.pickerStyle(.segmented)
                Picker("Discoveries", selection: Binding(get: { start }, set: { anchor = $0 })) {
                    ForEach(periods, id: \.self) { date in Text(title(date)).tag(date) }
                }.pickerStyle(.menu).font(.headline)
                if let interval = calendar.dateInterval(of: unit, for: start) {
                    let recap = RadioRecap(discoveries: history, catalogue: store.catalogue, period: interval, calendar: calendar)
                    if recap.songs.isEmpty {
                        ContentUnavailableView("No discoveries this period", systemImage: "waveform",
                            description: Text("Scan songs to start your recap, or choose another period."))
                    } else {
                        let previous = calendar.date(byAdding: unit, value: -1, to: start) ?? start
                        let previousCount = history.filter { $0.foundAt >= previous && $0.foundAt < start }.count
                        summary(recap, period: title(start))
                        RecapComparison(recap: recap, previous: title(previous), count: previousCount)
                            .id(interval)
                    }
                }
            }.frame(maxWidth: 440).padding(20).frame(maxWidth: .infinity)
        }.navigationTitle("ZiTiA Wrapped").navigationBarTitleDisplayMode(.inline).modifier(CatalogueBackdrop(tint: RadioPrint.midnight))
            .onChange(of: start) { memoryID = nil }
            .onChange(of: annual) { memoryID = nil }
    }

    @ViewBuilder private func summary(_ recap: RadioRecap, period: String) -> some View {
        let ids = Set(recap.songs.map { $0.catalogueTrackID.map { "track:" + $0 } ?? $0.id })
        let photos = scrapbook.filter { ids.contains($0.id) }.compactMap { song -> RadioMemory? in
            guard let memory = diary.memory(for: song.keys), memory.screenshotFilename != nil else { return nil }
            return memory
        }
        let memory = photos.first { $0.id == memoryID }
        let url = memory.flatMap { diary.screenshotURL(for: $0) }
        let ready = memory == nil || loadedID == memory?.id
        let poster = RadioPoster(design: .wrapped(recap, period, ready && memory != nil ? photo : nil))
        poster.clipShape(RoundedRectangle(cornerRadius: 18))
        if !photos.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Most memorable screenshot").font(.headline)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        Button { memoryID = nil } label: {
                            VStack(spacing: 5) {
                                Image(systemName: "nosign").font(.title3)
                                Text("No screenshot").font(.caption.weight(.medium))
                                    .multilineTextAlignment(.center)
                            }
                            .padding(6).frame(minWidth: 92, minHeight: 80)
                            .background(.thinMaterial)
                        }
                        .accessibilityLabel("No screenshot")
                        .modifier(PhotoChoice(selected: memoryID == nil))
                        ForEach(photos) { item in
                            if let url = diary.screenshotURL(for: item) {
                                Button { memoryID = item.id } label: {
                                    Color.clear.frame(width: 92, height: 80)
                                        .overlay { ScrapbookScreenshot(url: url) }.clipped()
                                }
                                .accessibilityLabel(scrapbook.first { $0.keys.contains(item.songID) }?.title ?? item.songID)
                                .modifier(PhotoChoice(selected: item.id == memoryID))
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                if memory != nil {
                    if !ready { ProgressView("Loading screenshot…") }
                    else if photo == nil { Text("Screenshot unavailable.") }
                    else { Text("Your shared card includes the screenshot below.").font(.footnote) }
                }
            }
        } else {
            Text("Add a screenshot to one of these songs in Scrapbook to feature it here.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        poster.shareButton
            .disabled(!ready || (memory != nil && photo == nil))
            .task(id: url) {
                loadedID = nil
                photo = nil
                guard let url else { loadedID = memory?.id; return }
                let data = await Task.detached { try? Data(contentsOf: url) }.value
                guard !Task.isCancelled else { return }
                photo = data
                loadedID = memory?.id
            }
    }
}

private struct PhotoChoice: ViewModifier {
    let selected: Bool

    func body(content: Content) -> some View {
        content.buttonStyle(CoverPressStyle()).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.black, Color.accentColor)
                        .padding(6).accessibilityHidden(true)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct RecapComparison: View {
    let recap: RadioRecap
    let previous: String
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let change = appeared || reduced ? recap.songs.count - count : 0
            HStack(spacing: 8) {
                Text(verbatim: change.formatted(.number.sign(strategy: .always(includingZero: false))))
                    .font(.subheadline.bold().monospacedDigit())
                    .contentTransition(reduced ? .identity : .numericText())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                Text("\(count) discoveries · \(previous)").font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            DisclosureGroup("How your recap works") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Each song counts once, on its first recorded discovery date. Streaks use consecutive local days. Your favorite station has the most matching discoveries, not necessarily the most listening time.")
                    Text("Five or more stations make you a Dial Explorer. Otherwise, a three-day streak makes you a Daily Listener, and three or more songs with one station make you a Station Loyalist. Everyone else starts as a Song Scout.")
                    if let rare = recap.rare {
                        Text("Rarity uses artist credits in the ZiTiA catalogue. \(rare.artist) appears on \(recap.rarityCount) tracks. The earliest discovery breaks ties.")
                    } else {
                        Text("Station and rarity highlights need matching catalogue songs.")
                    }
                }.font(.subheadline).foregroundStyle(.secondary).padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .onAppear { withAnimation(reduced ? nil : .smooth(duration: 0.36)) { appeared = true } }
    }
}
