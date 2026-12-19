import Foundation
import UserNotifications
import UIKit

/// Missed-call notifications, like the Phone app: a banner on the Lock and Home Screen,
/// a badge on the app icon with the number of unseen missed calls, and a "Call back" button.
final class MissedCallNotifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = MissedCallNotifier()

    /// Set when the user taps a missed-call notification, so the app opens on Recents.
    @Published var openRecents = false

    private let center = UNUserNotificationCenter.current()
    private static let category = "MISSED_CALL"
    private static let callBack = "CALL_BACK"

    func start() {
        center.delegate = self
        let callBack = UNNotificationAction(identifier: Self.callBack, title: "Call back",
                                            options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "phone.fill"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [callBack], intentIdentifiers: [],
                                   options: [.allowInCarPlay])
        ])
        center.requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            if let error { NSLog("SipPhone: notification permission error: \(error)") }
            NSLog("SipPhone: missed-call notifications \(granted ? "allowed" : "not allowed")")
        }
    }

    func notifyMissed(_ record: CallRecord, name: String, unseen: Int) {
        let content = UNMutableNotificationContent()
        content.title = name.isEmpty ? record.number : name
        content.body = name.isEmpty ? "Missed call" : "Missed call · \(record.number)"
        content.sound = .default
        content.badge = NSNumber(value: unseen)
        content.categoryIdentifier = Self.category
        content.threadIdentifier = "missed-calls"
        content.userInfo = ["number": record.number]
        let request = UNNotificationRequest(identifier: record.id.uuidString, content: content, trigger: nil)
        center.add(request) { error in
            if let error { NSLog("SipPhone: missed-call notification failed: \(error)") }
        }
    }

    /// Clears the app-icon badge and the missed-call banners (when Recents is opened).
    func clearMissed() {
        center.removeAllDeliveredNotifications()
        center.setBadgeCount(0) { _ in }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Show the banner even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let number = response.notification.request.content.userInfo["number"] as? String
        DispatchQueue.main.async {
            if response.actionIdentifier == Self.callBack, let number {
                SipManager.shared.dial(number)
            } else {
                self.openRecents = true
            }
            completionHandler()
        }
    }
}
