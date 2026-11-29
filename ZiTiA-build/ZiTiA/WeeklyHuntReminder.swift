import Combine
import Foundation
import UserNotifications

@MainActor
final class WeeklyHuntReminder: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "weeklyHuntReminderEnabled")
    @Published private(set) var isUpdating = false
    @Published private(set) var shouldOfferPermission = false
    @Published private(set) var permissionDenied = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var openHuntRequest = UUID()

    nonisolated private static let identifier = "weekly-station-hunt"
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func refresh() async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        let settings = await center.notificationSettings()
        shouldOfferPermission = settings.authorizationStatus == .notDetermined && !enabled
        permissionDenied = settings.authorizationStatus == .denied
        if permissionDenied {
            disable()
        } else if enabled {
            do {
                try await schedule()
                errorMessage = nil
            } catch {
                errorMessage = String(localized: "Couldn't schedule your reminder. Please try again.")
                disable()
            }
        }
    }

    func setEnabled(_ value: Bool) async {
        guard !isUpdating else { return }
        isUpdating = true
        errorMessage = nil
        defer { isUpdating = false }
        guard value else {
            disable()
            return
        }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            permissionDenied = (await center.notificationSettings()).authorizationStatus == .denied
            guard granted else {
                disable()
                return
            }
            try await schedule()
            enabled = true
            UserDefaults.standard.set(true, forKey: "weeklyHuntReminderEnabled")
        } catch {
            errorMessage = String(localized: "Couldn't schedule your reminder. Please try again.")
            disable()
        }
    }

    private func disable() {
        enabled = false
        UserDefaults.standard.set(false, forKey: "weeklyHuntReminderEnabled")
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
    }

    private func schedule() async throws {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your weekly station hunt is ready")
        content.body = String(localized: "Discover this week's station and scan two different songs to complete your hunt.")
        content.sound = .default
        // Omitting a time zone makes the reminder follow the device's local time.
        var date = DateComponents()
        date.calendar = Calendar(identifier: .gregorian)
        date.weekday = 2
        date.hour = 10
        date.minute = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: true)
        try await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.identifier == Self.identifier,
           response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            Task { @MainActor in self.openHuntRequest = UUID() }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
