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
    private static let incomingCategory = "INCOMING_CALL"
    private static let incomingId = "incoming-call"

    func start() {
        center.delegate = self
        let callBack = UNNotificationAction(identifier: Self.callBack, title: "Call back",
                                            options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "phone.fill"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [callBack], intentIdentifiers: [],
                                   options: [.allowInCarPlay]),
            UNNotificationCategory(identifier: Self.incomingCategory, actions: [], intentIdentifiers: [],
                                   options: [.allowInCarPlay])
        ])
        center.requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            if let error { appLog("SipPhone: notification permission error: \(error)") }
            appLog("SipPhone: missed-call notifications \(granted ? "allowed" : "not allowed")")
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
        appLog("SipPhone: posting missed-call notification for \(record.number)")
        center.getNotificationSettings { settings in
            func text(_ s: UNNotificationSetting) -> String {
                switch s { case .enabled: return "on"; case .disabled: return "OFF"; default: return "n/a" }
            }
            let status: String
            switch settings.authorizationStatus {
            case .authorized: status = "allowed"
            case .denied: status = "DENIED"
            case .notDetermined: status = "never asked"
            case .provisional: status = "provisional (quiet)"
            case .ephemeral: status = "ephemeral"
            @unknown default: status = "unknown"
            }
            appLog("SipPhone: notification settings - permission \(status), banners \(text(settings.alertSetting)), lock screen \(text(settings.lockScreenSetting)), notification centre \(text(settings.notificationCenterSetting)), sound \(text(settings.soundSetting))")
        }
        center.add(request) { error in
            if let error { appLog("SipPhone: missed-call notification failed: \(error)") }
            else { appLog("SipPhone: missed-call notification delivered to iOS") }
        }
    }

    /// Fallback "Incoming call" banner for when the system call screen can't be used
    /// (the Simulator, or iOS refused the CallKit call). Only posted while the app isn't on screen,
    /// because the app's own call screen already shows the call then. Call on the main thread.
    func notifyIncoming(from caller: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "Incoming call"
        content.body = "\(caller) is calling – tap to answer"
        content.sound = .default
        content.categoryIdentifier = Self.incomingCategory
        appLog("SipPhone: posting incoming-call banner (no system call screen)")
        center.add(UNNotificationRequest(identifier: Self.incomingId, content: content, trigger: nil)) { error in
            if let error { appLog("SipPhone: incoming-call banner failed: \(error)") }
        }
    }

    /// Removes the incoming-call banner once the call is answered or over.
    func clearIncoming() {
        center.removeDeliveredNotifications(withIdentifiers: [Self.incomingId])
        center.removePendingNotificationRequests(withIdentifiers: [Self.incomingId])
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
            if response.notification.request.content.categoryIdentifier == Self.incomingCategory {
                // Opening the app is enough: its call screen is already ringing.
            } else if response.actionIdentifier == Self.callBack, let number {
                SipManager.shared.dial(number)
            } else {
                self.openRecents = true
            }
            completionHandler()
        }
    }
}
