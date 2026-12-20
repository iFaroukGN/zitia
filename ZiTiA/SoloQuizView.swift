import SwiftUI
import MusicKit
import AVFoundation

struct SoloQuizView: View {
    let catalogue: Catalogue
    var daily = false
    @State private var progress = DailyProgress.saved
    @ObservedObject private var leaderboard = DailyLeaderboard.shared
    @State private var today = DailySchedule.day()

    private var finishedToday: Bool { daily && progress.lastCompleted == today }

    private var shareText: String {
        let score = String(localized: "\(quiz.score) pts") + " · \(quiz.correct)/\(quiz.length)"
        guard let day = quiz.day else { return "ZiTiA · " + String(localized: "Guess the Song") + " · " + score }
        let date = Date(timeIntervalSince1970: Double(day) * 86400).ISO8601Format().prefix(10)
        let squares = quiz.history.map { $0.points > 0 ? "🩷" : "🟠" }.joined()
        return "ZiTiA · " + String(localized: "Daily Challenge") + " · " + date + "\n" + squares + "\n" + score + " · 🔥 \(progress.streak)"
    }

    private var dailyIntro: some View {
        GeometryReader { bounds in
            let reset = Date(timeIntervalSince1970: Double(today + 1) * 86400)
            let saved = progress.game?.day == today ? progress.game : nil
            let size = min(250, bounds.size.height * (textSize.isAccessibilitySize ? 0.16 : 0.32))
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 10)
                    RecordCover(title: "", subtitle: "", seed: "daily-\(today)")
                        .frame(width: size, height: size)
                        .overlay {
                            Image(systemName: finishedToday ? "checkmark" : "headphones")
                                .font(.system(size: size * 0.24, weight: .medium)).foregroundStyle(.white)
                        }
                        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                    Spacer(minLength: 18)
                    VStack(spacing: 10) {
                        if let saved {
                            Text("\(saved.score) pts").font(.largeTitle.bold())
                            ProgressView(value: Double(saved.completed), total: Double(saved.length))
                            Text("\(saved.completed) / \(saved.length)").font(.headline)
                        } else {
                            Text("5 songs · Same for everyone").font(.title2.bold())
                            Label("4 choices · 15 seconds per song", systemImage: "timer")
                                .font(.subheadline.weight(.medium))
                            Text("Listen to each Apple Music preview and pick the title. Earn 500 points for a correct answer and up to 500 more for speed.")
                                .font(.body).foregroundStyle(.primary.opacity(0.88))
                        }
                    }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 20)
                    VStack(spacing: 0) {
                        HStack {
                            Label { Text("Daily streak") } icon: { Image(systemName: "flame.fill").foregroundStyle(.orange) }
                            Spacer()
                            Text(progress.currentStreak(on: today).formatted()).bold()
                        }.padding(.horizontal, 16).frame(minHeight: 56)
                        Divider().padding(.leading, 50)
                        boardRow(.daily, title: "Daily leaderboard", icon: "trophy")
                        Divider().padding(.leading, 50)
                        boardRow(.lifetime, title: "All-Time Points", icon: "chart.bar.fill")
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
                    if leaderboard.unavailable { Text("Game Center unavailable").font(.caption).padding(.top, 8) }
                    Spacer(minLength: 16)
                    ViewThatFits(in: .horizontal) {
                        HStack { Text("Resets in"); Text(reset, style: .timer) }.fixedSize()
                        VStack { Text("Resets in"); Text(reset, style: .timer) }
                    }.font(.subheadline.monospacedDigit())
                    if !finishedToday { Text("One run per day").font(.footnote).foregroundStyle(.secondary).padding(.top, 5) }
                }
                .frame(maxWidth: 520).padding(.horizontal, 20).padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: bounds.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private func boardRow(_ board: DailyLeaderboard.Board, title: LocalizedStringKey, icon: String) -> some View {
        Button { leaderboard.connect(show: board) } label: {
            HStack {
                Label { Text(title).multilineTextAlignment(.leading) } icon: {
                    Image(systemName: icon).foregroundStyle(.tint)
                }
                Spacer()
                if board == .lifetime { Text(leaderboard.total.formatted()).bold() }
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).frame(minHeight: 56).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss
    private enum Phase { case intro, loading, playing, feedback, results, denied, unavailable }
    @State private var phase = Phase.intro
    @State private var quiz = SoloQuiz()
    @State private var pool: [SoloQuiz.Entry] = []
    @State private var player: AVPlayer?
    @State private var session = PreviewAudioSession()
    @State private var elapsed = 0.0
    @State private var request = 0

    @AppStorage("soloQuiz.best") private var best = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var activeID: String?
    @State private var running = false
    @State private var duration = 0.0
    @State private var replayError = false
    var body: some View {
        Group {
            if phase == .results {
                results
            } else if phase == .intro && daily {
                dailyIntro
            } else if phase == .playing || phase == .feedback {
                roundScreen
            } else {
                ScrollView {
                    VStack(spacing: 18) {
                        switch phase {
                        case .intro:
                            mysteryCover
                            Text("10 songs · 4 choices · 15 seconds each").font(.title2.bold())
                            Text("Listen to each Apple Music preview and pick the title. Earn 500 points for a correct answer and up to 500 more for speed.").foregroundStyle(.secondary)
                            if best > 0 { bestLabel }
                        case .loading:
                            header
                            ProgressView("Looking for a preview…").padding(.top, 60)
                        case .denied, .unavailable:
                            ContentUnavailableView {
                                Label("Preview unavailable", systemImage: "music.note")
                            } description: {
                                Text(phase == .denied ? String(localized: "Apple Music access is needed for previews.") :
                                        String(localized: "Couldn’t load some previews. Check your connection and try again."))
                            } actions: {
                                Button("Try again") { load() }.buttonStyle(.bordered)
                            }
                        default: EmptyView()
                        }
                    }
                    .frame(maxWidth: 520).padding(20).frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if phase == .intro || phase == .feedback || phase == .results {
                primaryAction.padding(.horizontal, 20).padding(.vertical, 12)
                    .frame(maxWidth: .infinity).background(.bar)
            }
        }
        .background {
            if phase == .playing || phase == .feedback, let song = quiz.answer {
                CoverBackdrop(colors: RecordCover.palette(for: song.id), artwork: song.artwork, fallback: nil)
                    .overlay(Color.black.opacity(0.35).ignoresSafeArea())
            }
        }
        .modifier(CatalogueBackdrop(tint: RecordCover.palette(for: "collection")[1]))
        .transformEnvironment(\.colorScheme) { scheme in
            if phase == .feedback || phase == .playing { scheme = .dark }
        }
        .navigationTitle(daily ? Text("Daily Challenge") : Text("Guess the Song"))
        .task {
            guard daily else { return }
            leaderboard.connect()
            while !Task.isCancelled {
                let next = Double(today + 1) * 86400
                do { try await Task.sleep(for: .seconds(max(1, next - Date().timeIntervalSince1970))) }
                catch { return }
                refreshDay()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if phase == .results {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: shareText) {
                        Label("Share score", systemImage: "square.and.arrow.up")
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task(id: request) { if phase == .loading { await playRound() } }
        .task(id: player) { if let player { await monitorPreview(player) } }
        .onChange(of: scene) { _, value in
            if daily && value == .active { refreshDay() }
            if value != .active { player?.pause() }
            else if phase == .playing || phase == .loading || running { player?.play() }
        }
        .onDisappear {
            if daily && phase == .playing { finish(nil) }
            stop()
        }
    }

    private var primaryAction: some View {
        Button {
            switch phase {
            case .intro:
                if daily {
                    refreshDay()
                    progress = DailyProgress.saved
                    if progress.game?.day == today, let saved = progress.game {
                        quiz = saved
                    } else { quiz = SoloQuiz(day: today) }
                    if finishedToday {
                        phase = .results
                        Task { try? await session.activate() }
                        return
                    }
                    guard let url = Bundle.main.url(forResource: "DailySongs", withExtension: "json"),
                          let data = try? Data(contentsOf: url),
                          let entries = try? JSONDecoder().decode([SoloQuiz.Entry].self, from: data)
                    else { phase = .unavailable; return }
                    pool = DailySchedule.songs(entries, day: today)
                    load()
                    return
                }
                let stations = catalogue.stations.filter(\.isRadio)
                pool = catalogue.tracks.compactMap { track in
                    guard let radio = stations.first(where: { track.stationIds.contains($0.id) }) else { return nil }
                    return SoloQuiz.Entry(title: track.title, artist: track.artist, station: radio.name)
                }
                start()
            case .results: if daily { leaderboard.connect(show: .daily) } else { start() }
            case .feedback:
                if quiz.completed == quiz.length { clearPlayer(); phase = .results }
                else { load() }
            default: break
            }
        } label: {
            Group {
                if phase == .intro && finishedToday { Text("See results") }
                else if phase == .intro && daily && progress.game?.day == today { Text("Resume") }
                else if phase == .results && daily { Label("Daily leaderboard", systemImage: "trophy") }
                else if phase == .intro { Label("Start game", systemImage: "play.fill") }
                else if phase == .results { Label("Play again", systemImage: "arrow.clockwise") }
                else if quiz.completed == quiz.length { Text("See results") }
                else { Text("Next song") }
            }.font(.headline).foregroundStyle(Color(uiColor: .systemBackground)).frame(maxWidth: 340)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
    }

    @Environment(\.dynamicTypeSize) private var textSize

    @State private var roundPosition = ScrollPosition(edge: .top)

    private var roundScreen: some View {
        GeometryReader { bounds in
            let width = min(520, max(0, bounds.size.width - 40))
            let compact = textSize.isAccessibilitySize || bounds.size.height < 580
            let size = min(width, compact ? 120 : min(310, bounds.size.height * 0.36))
            ScrollView {
                VStack(spacing: 0) {
                    header
                    if let song = quiz.answer {
                        roundCover(song, size: size).padding(.vertical, 16)
                    }
                    if phase == .playing {
                        HStack(spacing: 14) {
                            let remaining = max(0, SoloQuiz.limit - elapsed)
                            ProgressView(value: remaining, total: SoloQuiz.limit)
                                .animation(reduced ? nil : .linear(duration: 0.1), value: elapsed)
                                .accessibilityHidden(true)
                            Text("\(Int(ceil(remaining))) s")
                                .font(.headline.monospacedDigit()).fixedSize()
                        }
                        .tint(elapsed >= SoloQuiz.limit - 3 ? RadioPrint.amber : Color.accentColor)
                        .foregroundStyle(elapsed >= SoloQuiz.limit - 3 ? RadioPrint.amber : Color.primary)
                        .padding(.bottom, 16)
                        choices(rowHeight: min(80, max(52, bounds.size.height * 0.093)))
                            .transition(.opacity)
                    } else if let song = quiz.answer {
                        reveal(song)
                            .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: width)
                .padding(.top, 14).padding(.bottom, 22)
                .frame(maxWidth: .infinity, minHeight: bounds.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollPosition($roundPosition)
            .onChange(of: phase) { _, _ in
                roundPosition.scrollTo(edge: .top)
            }
            .onAppear { roundPosition.scrollTo(edge: .top) }
        }
    }

    private let letters = ["a.circle", "b.circle", "c.circle", "d.circle"]

    private func choices(rowHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(quiz.choices.enumerated()), id: \.element.id) { index, choice in
                if index > 0 { Divider().padding(.leading, 58) }
                Button { finish(choice.id) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: letters[index]).font(.title2).foregroundStyle(.tint)
                        Text(choice.title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 10).padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }.buttonStyle(QuizChoiceStyle())
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }

    private func roundCover(_ song: SoloQuiz.Entry, size: CGFloat) -> some View {
        // Load the art during playback, keeping it hidden until the answer is final.
        ZStack {
            cover(song, size: size)
                .opacity(phase == .feedback ? 1 : 0)
                .scaleEffect(reduced || phase == .feedback ? 1 : 0.94)
            if phase == .playing {
                mysteryCover.frame(width: size, height: size)
                    .transition(reduced ? AnyTransition.opacity : .scale(scale: 1.04).combined(with: .opacity))
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
    }

    private var mysteryCover: some View {
        RecordCover(title: "", subtitle: "", seed: quiz.answer?.id ?? "collection")
            .frame(maxWidth: phase == .playing ? 310 : 210)
            .overlay {
                Image(systemName: phase == .playing ? "waveform" : "headphones")
                    .font(.system(size: 48, weight: .medium)).foregroundStyle(.white)
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: phase == .playing && !reduced)
                    .accessibilityHidden(true)
            }
            .shadow(color: .black.opacity(phase == .intro ? 0.2 : 0), radius: 12, y: 6)
    }

    private var header: some View {
        VStack(spacing: 12) {
            (textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())) {
                Text("Song \(quiz.completed + (phase == .feedback ? 0 : 1)) of \(quiz.length)")
                if !textSize.isAccessibilitySize { Spacer() }
                Text("\(quiz.score) pts").fixedSize(horizontal: true, vertical: false)
                    .contentTransition(reduced ? .identity : .numericText(value: Double(quiz.score)))
                    .animation(reduced ? nil : .smooth(duration: 0.3), value: quiz.score)
            }.font(.headline).monospacedDigit()
            roundStrip
        }
    }

    private var roundStrip: some View {
        HStack(spacing: 5) {
            ForEach(0..<quiz.length, id: \.self) { i in
                if i < quiz.completed {
                    let hit = quiz.history[i].points > 0
                    Image(systemName: hit ? "checkmark" : "xmark")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 18)
                        .background(hit ? Color.accentColor : RadioPrint.amber, in: Capsule())
                        .transition(reduced ? AnyTransition.identity : .scale(scale: 0.65).combined(with: .opacity))
                } else {
                    let current = i == quiz.completed && phase != .feedback
                    Capsule().fill(.white.opacity(current ? 1 : 0.25))
                        .frame(height: current ? 8 : 5)
                }
            }
        }.frame(height: 18).accessibilityHidden(true)
        .animation(reduced ? nil : .spring(duration: 0.32, bounce: 0.12), value: quiz.completed)
    }

    private func cover(_ song: SoloQuiz.Entry, size: CGFloat) -> some View {
        RecordCover(title: song.title, subtitle: song.artist, seed: song.id, artworkURL: song.artwork)
            .frame(width: size, height: size)
    }

    private func reveal(_ song: SoloQuiz.Entry) -> some View {
        let hit = quiz.picked == song.id
        return VStack(spacing: 12) {
            if let points = quiz.points, hit {
                Label("Correct! +\(points)", systemImage: "checkmark.circle.fill")
                    .font(.title3.bold()).foregroundStyle(Color.accentColor)
            } else if quiz.picked == nil {
                Label("Time’s up", systemImage: "timer").font(.title3.bold())
            }
            VStack(spacing: 0) {
                answerRow(song, correct: true)
                if let wrong = quiz.choices.first(where: { $0.id == quiz.picked && !hit }) {
                    Divider().padding(.leading, 56)
                    answerRow(wrong, correct: false)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
            VStack(spacing: 6) {
                if duration > 0 {
                    ProgressView(value: min(elapsed, duration), total: duration)
                    HStack { Text(clock(elapsed)); Spacer(); Text(clock(duration)) }.font(.caption.monospacedDigit())
                }
                controls(song)
            }
        }
    }

    private func answerRow(_ entry: SoloQuiz.Entry, correct: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.title2).foregroundStyle(correct ? Color.accentColor : RadioPrint.amber)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(correct ? LocalizedStringKey("Correct answer") : LocalizedStringKey("Your answer"))
                    if let index = quiz.choices.firstIndex(where: { $0.id == entry.id }) {
                        Image(systemName: letters[index])
                    }
                }.font(.subheadline.bold()).foregroundStyle(correct ? Color.accentColor : RadioPrint.amber)
                Text(entry.title).font(correct ? .title2.bold() : .headline)
                if correct {
                    Text(entry.artist).font(.body)
                    Label(entry.station, systemImage: "radio").font(.subheadline).foregroundStyle(.secondary)
                }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(.horizontal, 18).padding(.vertical, 13).accessibilityElement(children: .combine)
    }

    private func clock(_ time: Double) -> String {
        String(format: "%d:%02d", Int(time) / 60, Int(time) % 60)
    }

    private func controls(_ song: SoloQuiz.Entry) -> some View {
        let playing = activeID == song.id && running
        return VStack {
            HStack {
                if phase == .feedback {
                    Button { replay(song) } label: {
                        Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
                    }.accessibilityLabel("Replay")
                }
                Button {
                    if activeID != song.id || player == nil { replay(song) }
                    else if running { player?.pause(); running = false }
                    else { player?.play(); running = true }
                } label: {
                    Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: phase == .feedback ? 50 : 34)).frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel(playing ? Text("Pause") : Text("Play"))
                .accessibilityHint(Text(song.title))
                if phase == .feedback { Color.clear.frame(width: 44, height: 1).accessibilityHidden(true) }
            }.buttonStyle(.plain).foregroundStyle(.tint)
            if replayError && activeID == song.id { Text("Try again").font(.caption) }
        }
    }

    private var bestLabel: some View {
        Label("Personal best · \(best) pts", systemImage: "trophy.fill").font(.subheadline.bold()).foregroundStyle(.tint)
    }

    private var results: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    Text("\(quiz.score) pts")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .monospacedDigit()
                    if daily {
                        Label("Daily streak · \(progress.currentStreak(on: today))", systemImage: "flame.fill")
                            .font(.subheadline.bold()).foregroundStyle(RadioPrint.amber)
                    } else { bestLabel }
                }
                roundStrip
                VStack(spacing: 0) {
                    (textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 4))) {
                        metric("Accuracy", "\(quiz.correct)/\(quiz.length)", detail: (Double(quiz.correct) / Double(quiz.length)).formatted(.percent))
                        metric("Avg. time", quiz.average.formatted(.number.precision(.fractionLength(1))) + " s")
                        metric("Best streak", quiz.longestStreak.formatted())
                    }.padding(.vertical, 16).padding(.horizontal, 6)
                    if daily {
                        Divider()
                        boardRow(.lifetime, title: "All-Time Points", icon: "chart.bar.fill")
                        if leaderboard.unavailable { Text("Game Center unavailable").font(.caption).padding(.bottom, 12) }
                    }
                }
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your tracklist").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        ForEach(quiz.history) { result in
                            if result.id != quiz.history.first?.id { Divider().padding(.leading, 80) }
                            resultRow(result)
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
                }
            }
            .frame(maxWidth: 520).padding(20).frame(maxWidth: .infinity)
        }
    }

    private func metric(_ label: LocalizedStringKey, _ value: String, detail: String? = nil) -> some View {
        VStack(spacing: 5) {
            Text(value).font(.title3.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label)).accessibilityValue(Text(detail ?? value))
    }

    private func resultRow(_ result: SoloQuiz.Result) -> some View {
        let hit = result.points > 0
        let color = hit ? Color.accentColor : RadioPrint.amber
        return HStack(spacing: 12) {
            if !textSize.isAccessibilitySize {
                cover(result.song, size: 54)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: hit ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.black, color)
                            .font(.system(size: 20, weight: .bold))
                            .padding(2).background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                            .offset(x: 5, y: 5).accessibilityHidden(true)
                    }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(result.song.title).font(.headline)
                Text(result.song.artist).font(.subheadline).foregroundStyle(.secondary)
                Group {
                    if hit { Text(verbatim: "+" + String(localized: "\(result.points) pts")) }
                    else if let title = result.wrongTitle { Text("You chose \(title)") }
                    else if result.timedOut == true { Text("Time’s up") }
                    else { Text("Incorrect") }
                }.font(.footnote.weight(.semibold)).foregroundStyle(color)
            }.fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            controls(result.song)
        }.padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 14)
    }

    private func clearPlayer() {
        player?.pause()
        player = nil
        activeID = nil
        running = false
        replayError = false
        duration = 0
        elapsed = 0
    }

    private func replay(_ song: SoloQuiz.Entry) {
        guard let url = song.preview else { return }
        clearPlayer()
        activeID = song.id
        player = AVPlayer(url: url)
        running = true
        player?.play()
    }

    private func monitorPreview(_ audio: AVPlayer) async {
        var stalled = 0
        while !Task.isCancelled && player === audio {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            guard player === audio, scene == .active, running else { continue }
            let time = audio.currentTime().seconds
            if let length = audio.currentItem?.duration.seconds, length.isFinite { duration = length }
            if time.isFinite && time > elapsed { elapsed = time; stalled = 0 }
            else { stalled += 1 }
            if audio.currentItem?.status == .failed || stalled >= 100 || (duration > 0 && elapsed >= duration - 0.05) {
                replayError = audio.currentItem?.status == .failed || stalled >= 100
                running = false
                audio.pause()
                player = nil
                return
            }
        }
    }
    private func refreshDay() {
        guard daily, today != DailySchedule.day() else { return }
        today = DailySchedule.day()
        request += 1
        stop()
        phase = .intro
        quiz = SoloQuiz()
        progress = DailyProgress.saved
    }

    private func start() {
        quiz = SoloQuiz()
        load()
    }

    private func load() {
        clearPlayer()
        phase = .loading
        request += 1
    }

    private func stop() {
        clearPlayer()
        session.deactivate()
    }

    private func finish(_ id: String?) {
        guard phase == .playing else { return }
        let time = player?.currentTime().seconds ?? elapsed
        quiz.submit(id, elapsed: time.isFinite ? time : elapsed)
        if daily {
            guard quiz.day == DailySchedule.day() else { refreshDay(); return }
            leaderboard.record(quiz)
            progress.save(quiz)
            progress.persist()
            if quiz.completed == quiz.length { leaderboard.connect() }
        } else if quiz.completed == quiz.length { best = max(best, quiz.score) }
        activeID = quiz.answer?.id
        running = true
        let feedback: UINotificationFeedbackGenerator.FeedbackType =
            quiz.picked == nil ? .warning : (quiz.points == 0 ? .error : .success)
        UINotificationFeedbackGenerator().notificationOccurred(feedback)
        withAnimation(reduced ? nil : .spring(duration: 0.32, bounce: 0.04)) { phase = .feedback }
    }

    private func previewMatch(_ entry: SoloQuiz.Entry) async throws -> Song? {
        if daily {
            for id in entry.musicIDs {
                try Task.checkCancellation()
                let request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id))
                if let song = try? await request.response().items.first, song.previewAssets?.first?.url != nil { return song }
            }
        }
        return try await PreviewCatalog.matchingSongs(title: entry.title, artist: entry.artist)
            .first { $0.previewAssets?.first?.url != nil }
    }

    private func playRound() async {
        let authorization = await MusicAuthorization.request()
        guard !Task.isCancelled else { return }
        guard authorization == .authorized else { phase = .denied; return }
        do {
            try await session.activate()
            let candidates = daily ? Array(pool.dropFirst(quiz.completed).prefix(1)) : pool.shuffled().filter { !quiz.used.contains($0.id) }
            for var entry in candidates.prefix(20) {
                try Task.checkCancellation()
                let match = try await previewMatch(entry)
                try Task.checkCancellation()
                guard let match,
                      let url = match.previewAssets?.first?.url else { continue }
                entry.preview = url
                entry.artwork = match.artwork?.url(width: 600, height: 600)
                quiz.prepare(entry, from: pool)
                guard quiz.choices.count == 4 else { break }
                let audio = AVPlayer(url: url)
                player = audio
                elapsed = 0
                if scene == .active { audio.play() }
                var stalled = 0
                while player === audio {
                    try await Task.sleep(for: .milliseconds(100))
                    guard player === audio, phase != .feedback else { return }
                    guard scene == .active else { continue }
                    let time = audio.currentTime().seconds
                    if time.isFinite && time >= SoloQuiz.limit {
                        phase = .playing
                        finish(nil)
                        return
                    }
                    if audio.currentItem?.status == .failed || stalled >= 100 { break }
                    if time.isFinite && time > elapsed {
                        elapsed = time
                        phase = .playing
                        stalled = 0
                    } else { stalled += 1 }
                }
                audio.pause()
                player = nil
                phase = .loading
            }
        } catch {
            if Task.isCancelled { return }
        }
        stop()
        phase = .unavailable
    }
}

private struct QuizChoiceStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.98 : 1)
            .background(Color.accentColor.opacity(configuration.isPressed ? 0.2 : 0))
            .animation(reduced || configuration.isPressed ? nil : .smooth(duration: 0.18),
                       value: configuration.isPressed)
    }
}
