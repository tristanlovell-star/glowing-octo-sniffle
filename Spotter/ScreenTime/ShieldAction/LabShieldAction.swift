import ManagedSettings
import UserNotifications

/// Hears taps on the lab block screen's buttons. The main button tries whichever route the lab
/// screen has chosen, so each documented way of getting from the block screen into Spotter can be
/// tried in turn.
final class LabShieldAction: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, on: "app", completionHandler)
    }

    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, on: "website", completionHandler)
    }

    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, on: "category", completionHandler)
    }

    private func respond(to action: ShieldAction, on kind: String, _ done: @escaping (ShieldActionResponse) -> Void) {
        switch action {
        case .primaryButtonPressed:
            let route = LabStore.shieldRoute
            LabLog.add("shieldAction", "main button tapped on \(kind); trying \(route)")
            if LabStore.shieldNotifies {
                notify { done(self.response(for: route)) }
            } else {
                done(response(for: route))
            }
        case .secondaryButtonPressed:
            LabLog.add("shieldAction", "second button tapped on \(kind); closing")
            done(.close)
        @unknown default:
            LabLog.add("shieldAction", "unknown button on \(kind)")
            done(.none)
        }
    }

    private func response(for route: String) -> ShieldActionResponse {
        switch route {
        case "defer": return .defer
        case "none": return ShieldActionResponse.none
        case "openApp", "openAppIdeas":
            if #available(iOS 26.5, *) {
                // The app isn't told why it was opened, so leave it a note to read as it comes forward.
                if route == "openAppIdeas" { LabStore.suggestionsAskedAt = Date().timeIntervalSince1970 }
                return .openParentalControlsApp
            }
            LabLog.add("shieldAction", "openApp needs iOS 26.5; closing instead")
            return .close
        default: return .close
        }
    }

    /// A notification that opens Spotter's suggestions placeholder when tapped.
    private func notify(then done: @escaping () -> Void) {
        let content = UNMutableNotificationContent()
        content.title = "Ideas for your break"
        content.body = "Tap to see what you could do instead."
        content.userInfo = ["labRoute": "suggestions"]
        let request = UNNotificationRequest(identifier: "lab.suggestions", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            LabLog.add("shieldAction", error == nil ? "notification posted" : "notification failed: \(error!.localizedDescription)")
            done()
        }
    }
}
