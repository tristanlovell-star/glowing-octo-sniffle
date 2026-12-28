import SwiftUI
import UIKit

/// The few places the lab hooks into the app outside its own screen. Everything here is compiled
/// only into the SpotterLab target.
enum LabBoot {
    private static var watchers: [NSObjectProtocol] = []

    /// At launch, including launches the system makes in the background.
    static func start() {
        let state = UIApplication.shared.applicationState == .background ? "in the background" : "by the user"
        LabLog.add("app", "Spotter launched \(state)")
        LabHealthProbe.shared.startIfOn()
        let center = NotificationCenter.default
        watchers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            LabLog.add("app", "Spotter came to the front")
            // Opened by the block screen's main button within the last 30 seconds?
            let asked = LabStore.suggestionsAskedAt
            if asked > 0 {
                LabStore.suggestionsAskedAt = 0
                if Date().timeIntervalSince1970 - asked < 30 {
                    LabLog.add("app", "opened from the block screen's button")
                    LabRouter.shared.showSuggestions = true
                }
            }
        })
        watchers.append(center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            LabLog.add("app", "Spotter is closing")
        })
    }

    /// A silent push from the family server (question 9). Returns true if it was one of the lab's.
    static func handlePush(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let lab = userInfo["lab"] as? [String: Any] else { return false }
        let action = lab["action"] as? String ?? ""
        let app = UIApplication.shared
        let state = app.applicationState == .active ? "open" : app.applicationState == .background ? "background" : "inactive"
        LabLog.add("push", "silent push arrived: action=\(action) app=\(state) unlockedData=\(app.isProtectedDataAvailable)")
        switch action {
        case "lift":
            LabShields.lift()
            LabLog.add("push", "shield lifted; shieldStillOn=\(LabShields.isOn)")
        case "shield":
            LabShields.apply()
            LabLog.add("push", "shield applied; shieldOn=\(LabShields.isOn)")
        default:
            let value = lab["value"] as? Int ?? 0
            LabStore.remoteValue = value
            LabLog.add("push", "setting written: \(value)")
        }
        return true
    }

    /// A tap on the notification the block screen posted.
    static func handleNotificationTap(_ userInfo: [AnyHashable: Any]) {
        guard userInfo["labRoute"] != nil else { return }
        LabLog.add("app", "opened from the block screen's notification")
        LabRouter.shared.showSuggestions = true
    }
}

final class LabRouter: ObservableObject {
    static let shared = LabRouter()
    @Published var showSuggestions = false
}

/// Stands in for the suggestions screen, so we can see whether a route from the block screen lands here.
private struct LabSuggestions: ViewModifier {
    @ObservedObject private var router = LabRouter.shared

    func body(content: Content) -> some View {
        content.sheet(isPresented: $router.showSuggestions) {
            VStack(spacing: 16) {
                Text("💡").font(.system(size: 60))
                Text("Suggestions would go here").font(.title2.bold())
                Text("Lab placeholder. Getting here from the block screen is the thing being tested.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Close") { router.showSuggestions = false }.buttonStyle(.borderedProminent)
            }
            .padding(30)
            .onAppear { LabLog.add("app", "suggestions placeholder shown") }
        }
    }
}

extension View {
    func labSuggestions() -> some View { modifier(LabSuggestions()) }
}
