import SwiftUI

/// The Info.plist lists every orientation (Xcode requires that), but the game itself stays in portrait.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        .portrait
    }
}

@main
struct HighRollerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coop = CoopSession()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(coop)
                .preferredColorScheme(.dark)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }
}
