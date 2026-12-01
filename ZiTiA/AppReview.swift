import Foundation
import OSLog
import StoreKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A successful action earns a chance to ask once its screen has settled.
@MainActor
enum AppReview {
    static var writeReviewURL: URL? {
        guard let appID = Bundle.main.object(forInfoDictionaryKey: "ZiTiAAppStoreID") as? String,
              !appID.isEmpty, appID.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(appID)?action=write-review")
    }

    private static let cooldown: TimeInterval = 120 * 24 * 60 * 60
    private static let lastAttemptKey = "appReview.lastAttempt"
    private static let attemptedVersionsKey = "appReview.attemptedVersions"
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ZiTiA", category: "AppReview")

    static func hasCollectionMilestone(_ songs: [FoundSong], calendar: Calendar = .current) -> Bool {
        var firstDiscoveries: [String: Date] = [:]
        // Artwork records for older collections can have a placeholder date.
        for song in songs where song.foundAt != .distantPast {
            let id = song.catalogueTrackID.map { "track:" + $0 } ?? song.id
            firstDiscoveries[id] = min(firstDiscoveries[id] ?? song.foundAt, song.foundAt)
        }
        let days = Set(firstDiscoveries.values.map { calendar.startOfDay(for: $0) })
        return firstDiscoveries.count >= 3 && days.count >= 2
    }

    static func requestWhenSettled(using requestReview: RequestReviewAction) async {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              canRequest(version: version) else { return }
        do { try await Task.sleep(for: .seconds(3)) } catch { return }
        guard !Task.isCancelled, !SongCollector.shared.isListening, canRequest(version: version) else { return }
        #if os(iOS)
        guard UIApplication.shared.connectedScenes.contains(where: { scene in
            guard let scene = scene as? UIWindowScene, scene.activationState == .foregroundActive,
                  let root = scene.keyWindow?.rootViewController else { return false }
            return root.presentedViewController == nil
        }) else { return }
        #endif

        let defaults = UserDefaults.standard
        let attemptedVersions = defaults.stringArray(forKey: attemptedVersionsKey) ?? []
        defaults.set(Date.now, forKey: lastAttemptKey)
        defaults.set(attemptedVersions + [version], forKey: attemptedVersionsKey)
        logger.info("Requested an App Store review")
        requestReview()
    }

    private static func canRequest(version: String) -> Bool {
        let defaults = UserDefaults.standard
        guard !(defaults.stringArray(forKey: attemptedVersionsKey) ?? []).contains(version) else { return false }
        guard let lastAttempt = defaults.object(forKey: lastAttemptKey) as? Date else { return true }
        return Date.now.timeIntervalSince(lastAttempt) >= cooldown
    }
}
