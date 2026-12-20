import Foundation

@main
struct SoloQuizChecks {
    static func main() throws {
        let pool = (0..<12).map { SoloQuiz.Entry(title: "Song \($0)", artist: "A") }
            + [SoloQuiz.Entry(title: "SÓNG 0", artist: "B")]
        var quiz = SoloQuiz()
        quiz.prepare(pool[11], from: pool)
        // Replacing a failed preview must not cost a turn.
        for index in 0..<10 {
            let entry = pool[index]
            quiz.prepare(entry, from: pool)
            let ids = Set(quiz.choices.map(\.id))
            precondition(ids.count == 4 && ids.contains(entry.id))
            let pick = index == 2 ? ids.first { $0 != entry.id } : entry.id
            let wrongTitle = quiz.choices.first { $0.id == pick }?.title
            quiz.submit(pick, elapsed: index == 3 ? 15 : index == 1 ? 7.5 : 0)
            quiz.submit(entry.id, elapsed: 0)
            precondition(quiz.completed == index + 1)
            precondition(quiz.history[index].wrongTitle == (index == 2 ? wrongTitle : nil))
            precondition(quiz.history[index].timedOut == (index == 3))
        }
        precondition(quiz.used.count == 10 && quiz.correct == 8 && quiz.score == 7750)
        precondition(quiz.history.count == 10 && quiz.longestStreak == 6 && quiz.average == 2.25)
        quiz.prepare(pool[10], from: pool)
        quiz.submit(pool[10].id, elapsed: 0)
        precondition(quiz.completed == 10 && quiz.score == 7750)
        let data = try Data(contentsOf: URL(fileURLWithPath: "ZiTiA/DailySongs.json"))
        let songs = try JSONDecoder().decode([SoloQuiz.Entry].self, from: data)
        precondition(DailySchedule.day(Date(timeIntervalSince1970: 86399)) == 0)
        precondition(DailySchedule.day(Date(timeIntervalSince1970: 86400)) == 1)
        var points = LifetimePoints()
        points.record(quiz)
        precondition(points.total == 0)
        var progress = DailyProgress()
        for day in [20000, 20001, 20003] {
            let first = DailySchedule.songs(songs, day: day)
            let second = DailySchedule.songs(songs.reversed(), day: day)
            precondition(first.count >= 5 && first.map(\.id) == second.map(\.id))
            precondition(first.prefix(5).map(\.id) != DailySchedule.songs(songs, day: day + 1).prefix(5).map(\.id))
            var daily = SoloQuiz(day: day)
            for i in 0..<5 {
                var other = daily
                daily.prepare(first[i], from: first)
                other.prepare(second[i], from: second)
                precondition(daily.choices.map(\.id) == other.choices.map(\.id))
                precondition(Set(daily.choices.map(\.id)).count == 4)
                daily.submit(first[i].id, elapsed: 0)
                let previous = points.total
                points.record(daily)
                points.record(daily)
                precondition(points.total == previous + (i == 4 ? 5000 : 0))
                progress.save(daily)
                progress = try JSONDecoder().decode(DailyProgress.self, from: JSONEncoder().encode(progress))
                daily = progress.game!
                precondition(daily.completed == i + 1)
            }
            progress.save(daily)
            precondition(daily.score == 5000 && daily.completed == daily.length)
            precondition(progress.streak == (day == 20001 ? 2 : 1))
            precondition(progress.currentStreak(on: day + 2) == 0)
        }
        precondition(points.total == 15000)
        var account = LifetimePoints()
        account.reconcile(score: 1234, through: 19999)
        account.mergeOffline(points)
        account.mergeOffline(points)
        precondition(account.total == 16234)
        // A previous upload succeeded but its acknowledgment never arrived.
        account.reconcile(score: 11234, through: 20001)
        precondition(account.total == 16234 && account.pending.count == 1)
        account = try JSONDecoder().decode(LifetimePoints.self, from: JSONEncoder().encode(account))
        account.reconcile(score: 16234, through: 20003)
        account.record(progress.game!)
        account.reconcile(score: 11234, through: 20001)
        precondition(account.total == 16234 && account.pending.isEmpty)
        print("Solo, daily and lifetime checks passed")
    }
}
