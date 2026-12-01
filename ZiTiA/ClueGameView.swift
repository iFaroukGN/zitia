import SwiftUI

struct ClueGameView: View {
    let finish: () -> Void
    @State private var round: ClueRound
    @AccessibilityFocusState private var cardFocused: Bool
    let discoveries: [ClueDiscovery]

    init(initial: ClueDiscovery, discoveries: [ClueDiscovery], finish: @escaping () -> Void) {
        self.finish = finish
        _round = State(initialValue: ClueRound(initial))
        self.discoveries = discoveries
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch round.stage {
                    case .compose:
                        Text(round.discovery.title).font(.largeTitle.bold())
                        Text(round.discovery.artist).font(.headline)
                        if round.discovery.stations.count > 1 {
                            Picker("Station", selection: $round.station) {
                                ForEach(round.discovery.stations, id: \.self) { Text($0).tag($0) }
                            }
                        } else {
                            Label(round.station, systemImage: "radio")
                        }
                        TextField("Write a clue for your friend", text: $round.clue, axis: .vertical)
                            .lineLimit(2...6)
                            .textFieldStyle(.roundedBorder)
                        Text("\(round.cardText.count) / 180 characters")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Preview card") { round.stage = .preview }
                            .foregroundStyle(Color(.systemBackground))
                            .buttonStyle(.borderedProminent).disabled(!round.canPreview)
                    case .preview:
                        card
                        Button("Hand over phone") { round.stage = .guess }
                            .foregroundStyle(Color(.systemBackground))
                            .buttonStyle(.borderedProminent)
                        #if CLUE_PICTURE_SHARING
                        ReviewShareButton(item: clueCard, title: "Clue card",
                                          filename: "clue-card.png", makePNG: clueCard.pngData) {
                            Label("Share picture", systemImage: "square.and.arrow.up")
                        }
                        #endif
                        Button("Edit clue") { round.stage = .compose }
                    case .guess:
                        card
                        TextField("Song title", text: $round.guess)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { round.submitGuess() }
                            .onChange(of: round.guess) { round.missed = false }
                        if round.missed {
                            Text("Try another title.").foregroundStyle(.secondary)
                        }
                        Button("Check guess") { round.submitGuess() }
                            .foregroundStyle(Color(.systemBackground))
                            .buttonStyle(.borderedProminent).disabled(!round.canGuess)
                        Button("Reveal answer") { round.stage = .revealed }
                    case .solved, .revealed:
                        Label(round.station, systemImage: "radio")
                        Text(round.discovery.title).font(.largeTitle.bold())
                        Text(round.discovery.artist).font(.headline)
                        Button("Write one back") { round.stage = .chooseDiscovery }
                            .foregroundStyle(Color(.systemBackground))
                            .buttonStyle(.borderedProminent)
                        Button("Done") { finish() }
                    case .chooseDiscovery:
                        ForEach(discoveries) { discovery in
                            Button {
                                round = ClueRound(discovery)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(discovery.title).font(.headline)
                                        Text(discovery.artist).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
                .frame(maxWidth: 540, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if [.compose, .preview, .chooseDiscovery].contains(round.stage) {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { finish() }
                    }
                }
            }
        }
        .tint(.accentColor)
    }

    private var clueCard: ClueCard {
        ClueCard(station: round.station, clue: round.cardText)
    }

    private var card: some View {
        clueCard
            .accessibilityFocused($cardFocused)
            .onAppear { cardFocused = round.stage == .guess }
    }

    private var heading: String {
        switch round.stage {
        case .compose: String(localized: "Write a clue")
        case .preview: String(localized: "Card preview")
        case .guess: String(localized: "Which song am I?")
        case .solved: String(localized: "You got it!")
        case .revealed: String(localized: "Answer revealed")
        case .chooseDiscovery: String(localized: "Pick a discovery")
        }
    }
}
