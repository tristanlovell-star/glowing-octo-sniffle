import UIKit
import UserNotifications

/// Handles push notifications: passes this phone's address to the family server, lets cheers show as
/// a banner even while the app is open, and routes the screen time coach's notifications.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories(ScreenNotifier.categories)
        // On a kid's device the coach wants to hear about new movement, even in the background.
        if UserDefaults.standard.bool(forKey: "screen.setUp") {
            ScreenHealth.startObserving { await ScreenSync.run() }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { try? await FamilyClient().updateMe(pushToken: token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}

    /// The family server wakes a kid's device quietly when a parent changes something.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard userInfo["screen"] != nil, UserDefaults.standard.bool(forKey: "screen.setUp") else {
            completionHandler(.noData)
            return
        }
        ScreenLog.add("push", "woken by the family server")
        Task { @MainActor in
            await ScreenSync.run()
            completionHandler(.newData)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Cheers from the family and the coach's prompts show while the app is open; the rest
        // timer's own alert doesn't need to.
        let isPush = notification.request.trigger is UNPushNotificationTrigger
        let isCoach = notification.request.content.userInfo["screen"] != nil
        completionHandler(isPush || isCoach ? [.banner, .sound] : [])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let kind = info["screen"] as? String ?? ""
        let request = info["request"] as? String
        let action = response.actionIdentifier
        guard !kind.isEmpty else {
            completionHandler()
            return
        }
        Task { @MainActor in
            let coach = ScreenCoach.shared
            switch action {
            case "SCREEN_APPROVE", "SCREEN_DECLINE":
                // Answered from the notification itself, without opening the app.
                if let request {
                    let task = UIApplication.shared.beginBackgroundTask()
                    try? await FamilyClient().screenAnswer(request, approve: action == "SCREEN_APPROVE")
                    UIApplication.shared.endBackgroundTask(task)
                }
            case "SCREEN_AT_BREAK":
                coach.send(.atBreak)
                coach.open = "break"
            case "SCREEN_MOVIE":
                coach.open = "movie"
            default:
                switch kind {
                case "prompt": coach.open = "break"
                case "unlock": coach.open = "unlock"
                case "ask": coach.open = "ask"
                case "request", "family":
                    ScreenParentModel.shared.wantsFamily = true
                    if let store = ScreenSync.store, store.data.mode == .adult {
                        ScreenParentModel.shared.wantsFamily = false
                        store.showFamily = true
                    }
                default: break
                }
            }
            completionHandler()
        }
    }
}
