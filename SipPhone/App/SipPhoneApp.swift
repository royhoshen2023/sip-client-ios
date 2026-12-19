import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Start the SIP core as early as possible: iOS may launch the app in the
        // background just to deliver a VoIP push for an incoming call.
        SipManager.shared.start()
        MissedCallNotifier.shared.start()
        return true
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
        }
    }
}
