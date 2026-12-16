import AppIntents

// Actions for Shortcuts, Siri and the Action Button. A Shortcuts automation ("at 7:30 on weekdays",
// "when I arrive at work") can run Start Listening so the day begins without a tap.

struct StartListeningIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Listening"
    static var description = IntentDescription("Opens Earshot and starts listening for conversations.")
    // iOS only lets an app turn the microphone on while it's on screen.
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.resume()
        return .result()
    }
}

struct PauseListeningIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause Listening"
    static var description = IntentDescription("Pauses Earshot. Nothing is recorded until it's resumed.")

    @Parameter(title: "Minutes", description: "Resume automatically after this long. Leave empty to stay paused.")
    var minutes: Int?

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.pause(minutes: minutes)
        return .result()
    }
}

struct MarkMomentIntent: AppIntent {
    static var title: LocalizedStringResource = "Mark This Moment"
    static var description = IntentDescription("Flags what's being said right now as important, so it stands out in the notes.")

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.mark()
        return .result()
    }
}

struct SendDayPackIntent: AppIntent {
    static var title: LocalizedStringResource = "Send Day Pack Now"
    static var description = IntentDescription("Finishes today's notes and emails the day pack without waiting for the usual time.")

    @MainActor
    func perform() async throws -> some IntentResult {
        await AppModel.shared.pack(AppModel.shared.todayKey, manual: true)
        return .result()
    }
}

struct EarshotShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartListeningIntent(), phrases: ["Start \(.applicationName)", "Start listening with \(.applicationName)"],
                    shortTitle: "Start Listening", systemImageName: "ear")
        AppShortcut(intent: PauseListeningIntent(), phrases: ["Pause \(.applicationName)"],
                    shortTitle: "Pause Listening", systemImageName: "pause.circle")
        AppShortcut(intent: MarkMomentIntent(), phrases: ["Mark this moment in \(.applicationName)", "\(.applicationName) mark this"],
                    shortTitle: "Mark This Moment", systemImageName: "flag")
        AppShortcut(intent: SendDayPackIntent(), phrases: ["Send my \(.applicationName) day pack"],
                    shortTitle: "Send Day Pack", systemImageName: "envelope")
    }
}
