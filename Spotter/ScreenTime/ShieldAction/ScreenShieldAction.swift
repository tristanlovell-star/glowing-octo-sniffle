import ManagedSettings
import UserNotifications

/// Hears taps on the block screen. The main button opens Spotter on the right screen: it leaves a
/// note saying which, then asks the system to open the app (iOS 26.5 and later). On anything older
/// it posts a notification to tap instead.
final class ScreenShieldAction: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, completionHandler)
    }

    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, completionHandler)
    }

    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, completionHandler)
    }

    private func respond(to action: ShieldAction, _ done: @escaping (ShieldActionResponse) -> Void) {
        let reason = ScreenStore.state.blockReason ?? ""
        guard action == .primaryButtonPressed, reason == "ladder" || reason == "ceiling" else {
            done(.close)
            return
        }
        let what = reason == "ceiling" ? "ask" : "unlock"
        ScreenLog.add("shieldAction", "main button: \(what)")
        ScreenStore.askToOpen(what)
        if #available(iOS 26.5, *) {
            done(.openParentalControlsApp)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = reason == "ceiling" ? "Ask for more time" : "Ways to unlock"
        content.body = "Tap to open Spotter."
        content.userInfo = ["screen": what]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "screen.open", content: content, trigger: nil)) { _ in
            done(.close)
        }
    }
}
