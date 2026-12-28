import Foundation
import UserNotifications

/// Turns the engine's notices into local notifications. Used by the app and by the monitor
/// extension, which is what's running when most of them are due.
enum ScreenNotifier {
    static let promptID = "screen.prompt"

    static func post(_ notice: ScreenNotice, state: ScreenState, settings: ScreenSettings) {
        let center = UNUserNotificationCenter.current()
        switch notice {
        case .cancelBreakPrompt:
            center.removePendingNotificationRequests(withIdentifiers: [promptID])

        case .headsUp(let group, let grace):
            let body: String
            switch group {
            case ScreenGroup.watch.rawValue: body = "Finish what you're watching, then take a break. You've got about \(grace) minutes."
            case ScreenGroup.play.rawValue: body = "Finish this round, then take a break. About \(grace) minutes."
            default: body = "Time to wrap up and take a break."
            }
            send(id: "screen.headsUp", title: "Break coming up", body: body, category: "SCREEN_HEADSUP", kind: "headsUp")

        case .breakPrompt(let after):
            send(id: promptID, title: "Time for a break", body: "Tap for three ideas. Doing one earns Screen smart points.",
                 category: "SCREEN_PROMPT", kind: "prompt", after: after)

        case .reminder:
            send(id: "screen.reminder", title: "Still going?",
                 body: "Take your break now. If you keep going, your games and videos will pause in \(settings.blockAfter) minutes.",
                 category: "SCREEN_PROMPT", kind: "prompt")

        case .blocked:
            send(id: "screen.block", title: "Games and videos are paused",
                 body: "Do \(settings.learnBlock) minutes of Create and learn, or get moving, and they come back. Tap for ways to unlock.",
                 category: "SCREEN_PROMPT", kind: "unlock")

        case .quiet, .bed:
            send(id: "screen.bed", title: "Time for bed", body: "Screens are done for today. See you in the morning!", category: nil, kind: "bed")

        case .ceilingWarning(let left):
            send(id: "screen.ceiling", title: "Nearly at today's limit", body: "About \(max(1, left)) minutes of screen time left today.", category: nil, kind: "info")

        case .ceiling:
            send(id: "screen.ceiling", title: "That's today's screen time", body: "Create and learn apps still work. Tap if you need to ask for more.",
                 category: "SCREEN_PROMPT", kind: "ask")

        case .bedWarning:
            send(id: "screen.bedWarning", title: "Bedtime in 5 minutes", body: "Finish up what you're doing.", category: nil, kind: "info")

        case .lifted(let by):
            let how = by == ScreenEngine.LiftKind.learn.rawValue ? "Nice learning!" : by == ScreenEngine.LiftKind.physical.rawValue ? "Nice moving!" : "All sorted."
            send(id: "screen.block", title: "Unlocked", body: "\(how) You've got \(settings.liftMinutes) more minutes.", category: nil, kind: "info")

        case .learnNudge:
            send(id: "screen.block", title: "Learning's done for today", body: "Great work. To unlock now, get moving: your active minutes aren't done yet.",
                 category: "SCREEN_PROMPT", kind: "unlock")
        }
    }

    private static func send(id: String, title: String, body: String, category: String?, kind: String, after: Double = 0) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["screen": kind]
        if let category { content.categoryIdentifier = category }
        let trigger = after >= 1 ? UNTimeIntervalNotificationTrigger(timeInterval: after, repeats: false) : nil
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
            if let error { ScreenLog.add("notify", "could not post \(id): \(error.localizedDescription)") }
        }
    }

    /// The buttons on the heads-up and the break prompt. Registered by the app at launch.
    static var categories: Set<UNNotificationCategory> {
        let atBreak = UNNotificationAction(identifier: "SCREEN_AT_BREAK", title: "I'm at a break", options: [.foreground])
        let movie = UNNotificationAction(identifier: "SCREEN_MOVIE", title: "I'm watching a movie", options: [.foreground])
        let ideas = UNNotificationAction(identifier: "SCREEN_IDEAS", title: "Show me ideas", options: [.foreground])
        let approve = UNNotificationAction(identifier: "SCREEN_APPROVE", title: "Approve", options: [])
        let decline = UNNotificationAction(identifier: "SCREEN_DECLINE", title: "Decline", options: [])
        return [
            UNNotificationCategory(identifier: "SCREEN_HEADSUP", actions: [atBreak, movie], intentIdentifiers: []),
            UNNotificationCategory(identifier: "SCREEN_PROMPT", actions: [ideas], intentIdentifiers: []),
            UNNotificationCategory(identifier: "SCREEN_REQUEST", actions: [approve, decline], intentIdentifiers: []),
        ]
    }
}
