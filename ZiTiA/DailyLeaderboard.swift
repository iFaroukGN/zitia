import SwiftUI
import GameKit
import Combine

@MainActor
final class DailyLeaderboard: ObservableObject {
    static let shared = DailyLeaderboard()
    enum Board: String {
        case daily = "fr.wonkrew.zitia.daily"
        case lifetime = "fr.wonkrew.zitia.alltime"
    }

    @Published private(set) var total = 0
    private var queued: Board?
    private var refreshQueued = false

    private var account: String {
        GKLocalPlayer.local.isAuthenticated ? GKLocalPlayer.local.gamePlayerID : "guest"
    }

    private func ledger(_ id: String) -> LifetimePoints {
        guard let data = UserDefaults.standard.data(forKey: "daily.points." + id),
              let value = try? JSONDecoder().decode(LifetimePoints.self, from: data) else { return LifetimePoints() }
        return value
    }

    private func store(_ value: LifetimePoints, for id: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: "daily.points." + id)
        }
        if account == id { total = value.total }
    }

    func record(_ game: SoloQuiz) {
        guard let day = game.day, game.completed == game.length else { return }
        let id = account
        let key = "daily.points.lastRecorded"
        guard UserDefaults.standard.integer(forKey: key) < day else { return }
        var value = ledger(id)
        value.record(game)
        store(value, for: id)
        UserDefaults.standard.set(day, forKey: key)
    }
    @Published private(set) var unavailable = false
    private var started = false
    private var submitting = false
    private var showAfterLogin: Board?

    func connect(show: Board? = nil) {
        if let game = DailyProgress.saved.game { record(game) }
        total = ledger(account).total
        if GKLocalPlayer.local.isAuthenticated {
            update(show: show)
            return
        }
        if let show { showAfterLogin = show }
        guard !started else { return }
        started = true
        GKLocalPlayer.local.authenticateHandler = { [weak self] controller, _ in
            Task { @MainActor in
                guard let self else { return }
                if let controller {
                    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .first { $0.activationState == .foregroundActive }
                    scene?.keyWindow?.rootViewController?.present(controller, animated: true)
                } else if GKLocalPlayer.local.isAuthenticated {
                    self.update(show: self.showAfterLogin)
                    self.showAfterLogin = nil
                } else {
                    self.unavailable = true
                    self.started = false
                }
            }
        }
    }

    private func update(show: Board?) {
        guard !submitting else {
            refreshQueued = true
            if let show { queued = show }
            return
        }
        submitting = true
        Task {
            defer {
                submitting = false
                if refreshQueued {
                    refreshQueued = false
                    let next = queued
                    queued = nil
                    connect(show: next)
                }
            }
            let id = account
            guard id != "guest" else { return }
            // Claim offline completions once, then keep each Game Center account separate.
            var value = ledger(id)
            let guest = ledger("guest")
            if !guest.pending.isEmpty {
                value.mergeOffline(guest)
                store(value, for: id)
                UserDefaults.standard.removeObject(forKey: "daily.points.guest")
            }
            total = value.total
            var failed = false
            for kind in [Board.daily, .lifetime] {
                let progress = DailyProgress.saved
                let today = DailySchedule.day()
                let pending = progress.lastCompleted == today && progress.submittedDay != today
                if kind == .daily && !pending && show != .daily { continue }
                do {
                    guard let board = try await GKLeaderboard.loadLeaderboards(IDs: [kind.rawValue]).first,
                          account == id else { failed = true; continue }
                    switch kind {
                    case .daily:
                        guard let start = board.startDate, DailySchedule.day(start) == today,
                              today == DailySchedule.day() else { failed = true; continue }
                        if pending, let game = progress.game, game.day == today, game.completed == game.length {
                            try await board.submitScore(game.score, context: today, player: GKLocalPlayer.local)
                            var latest = DailyProgress.saved
                            if latest.lastCompleted == today {
                                latest.submittedDay = today
                                latest.persist()
                            }
                        }
                    case .lifetime:
                        let (localEntry, _, _) = try await board.loadEntries(for: .global, timeScope: .allTime,
                                                                  range: NSRange(location: 1, length: 1))
                        guard account == id else { return }
                        var points = ledger(id)
                        if let remote = localEntry {
                            points.reconcile(score: remote.score, through: remote.context)
                            store(points, for: id)
                        }
                        if !points.pending.isEmpty {
                            try await board.submitScore(points.total, context: points.latest, player: GKLocalPlayer.local)
                            var latest = ledger(id)
                            latest.reconcile(score: points.total, through: points.latest)
                            store(latest, for: id)
                        }
                    }
                    if show == kind && account == id {
                        GKAccessPoint.shared.trigger(leaderboardID: kind.rawValue, playerScope: .global, timeScope: .allTime) {}
                    }
                } catch { failed = true }
            }
            unavailable = failed
        }
    }
}
