import Foundation

struct SoloQuiz: Codable {
    var day: Int? = nil
    var length: Int { day == nil ? Self.rounds : 5 }
    static let rounds = 10
    static let limit = 15.0

    struct Entry: Identifiable, Codable {
        let title: String
        let artist: String
        var musicIDs: [String] = []
        var station = ""
        var preview: URL?
        var artwork: URL?
        var id: String {
            title.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    struct Result: Identifiable, Codable {
        let song: Entry
        let seconds: Double
        let points: Int
        let wrongTitle: String?
        let timedOut: Bool?
        var id: String { song.id }
    }

    private(set) var history: [Result] = []
    var completed: Int { history.count }
    var average: Double { history.reduce(0) { $0 + $1.seconds } / Double(max(1, completed)) }
    var longestStreak: Int {
        var run = 0
        var best = 0
        for result in history {
            run = result.points > 0 ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }
    private(set) var correct = 0
    private(set) var score = 0
    private(set) var points: Int?
    private(set) var picked: String?
    private(set) var answer: Entry?
    private(set) var choices: [Entry] = []
    private(set) var used: Set<String> = []

    mutating func prepare(_ entry: Entry, from pool: [Entry]) {
        answer = entry
        picked = nil
        points = nil
        var ids: Set<String> = [entry.id]
        choices = [entry]
        let options = day.map { DailySchedule.order(pool, seed: $0 * 10 + completed) } ?? pool.shuffled()
        for other in options where ids.insert(other.id).inserted {
            choices.append(other)
            if choices.count == 4 { break }
        }
        if let day { choices = DailySchedule.order(choices, seed: day + completed * 100) }
        else { choices.shuffle() }
    }

    mutating func submit(_ id: String?, elapsed: Double) {
        guard let answer, points == nil, completed < length else { return }
        used.insert(answer.id)
        picked = elapsed < Self.limit ? id : nil
        let hit = picked == answer.id
        if hit { correct += 1 }
        let earned = hit ? 500 + Int((500 * (1 - max(0, elapsed) / Self.limit)).rounded()) : 0
        points = earned
        let wrong = hit ? nil : choices.first { $0.id == picked }?.title
        history.append(Result(song: answer, seconds: min(Self.limit, elapsed), points: earned,
                              wrongTitle: wrong, timedOut: picked == nil))
        score += earned
    }
}

// UTC day numbers also identify the Game Center recurrence.
enum DailySchedule {
    static func day(_ date: Date = Date()) -> Int {
        Int(floor(date.timeIntervalSince1970 / 86400))
    }

    // Explicit Fisher-Yates and fixed arithmetic keep permutations stable across Swift releases.
    static func order(_ entries: [SoloQuiz.Entry], seed: Int) -> [SoloQuiz.Entry] {
        var items = entries.sorted { $0.id < $1.id }
        var state = UInt64(truncatingIfNeeded: seed)
        for i in items.indices.dropFirst().reversed() {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            items.swapAt(i, Int((state >> 32) % UInt64(i + 1)))
        }
        return items
    }

    static func songs(_ pool: [SoloQuiz.Entry], day: Int) -> [SoloQuiz.Entry] {
        var seen = Set<String>()
        let eligible = pool.filter { !$0.musicIDs.isEmpty }.sorted { $0.musicIDs[0] < $1.musicIDs[0] }
            .filter { seen.insert($0.id).inserted }
        return order(eligible, seed: day)
    }
}

struct DailyProgress: Codable {
    var game: SoloQuiz?
    var lastCompleted: Int?
    var streak = 0
    var submittedDay: Int?

    func currentStreak(on day: Int) -> Int {
        guard let lastCompleted, (0...1).contains(day - lastCompleted) else { return 0 }
        return streak
    }

    mutating func save(_ quiz: SoloQuiz) {
        guard let day = quiz.day, day != lastCompleted else { return }
        game = quiz
        if quiz.completed == quiz.length {
            streak = currentStreak(on: day) + 1
            lastCompleted = day
        }
    }
}

extension DailyProgress {
    static var saved: Self {
        guard let data = UserDefaults.standard.data(forKey: "daily.progress"),
              let progress = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return progress
    }

    func persist() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "daily.progress")
        }
    }
}

// A Game Center score is an absolute total. Its context records the last included UTC day.
struct LifetimePoints: Codable {
    private(set) var syncedDay = -1
    private(set) var syncedScore = 0
    private(set) var pending: [Int: Int] = [:]
    var total: Int { syncedScore + pending.values.reduce(0, +) }
    var latest: Int { pending.keys.max() ?? syncedDay }

    mutating func record(_ game: SoloQuiz) {
        guard let day = game.day, game.completed == game.length, day > syncedDay else { return }
        pending[day] = game.score
    }

    mutating func mergeOffline(_ other: Self) {
        for (day, score) in other.pending where day > syncedDay && pending[day] == nil {
            pending[day] = score
        }
    }

    mutating func reconcile(score: Int, through day: Int) {
        guard day >= syncedDay, score >= syncedScore else { return }
        syncedScore = score
        syncedDay = day
        pending = pending.filter { $0.key > day }
    }
}
