import SwiftUI
import Intents

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Start the SIP core as early as possible: iOS may launch the app in the
        // background just to deliver a VoIP push for an incoming call.
        SipManager.shared.start()
        MissedCallNotifier.shared.start()
        return true
    }

    /// Siri calls ("call 203 with SipPhone") are resolved inside the app, no Intents extension needed.
    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        intent is INStartCallIntent ? CallIntentHandler.shared : nil
    }

    func application(_ application: UIApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        CallIntentHandler.dial(from: userActivity)
    }
}

@main
struct SipPhoneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var sip = SipManager.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(sip)
                // Siri, a tap on a SipPhone call in the Phone app's Recents, or CarPlay asked for a call.
                .onContinueUserActivity(NSStringFromClass(INStartCallIntent.self)) { activity in
                    _ = CallIntentHandler.dial(from: activity)
                }
                .task { CallIntentHandler.requestSiriAccessIfNeeded() }
        }
    }
}
