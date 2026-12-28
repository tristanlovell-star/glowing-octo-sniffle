import Foundation
import UIKit

/// Keeps a kid's device and the family server in step: reports today's totals, and picks up
/// settings a parent changed, answers to requests, and time used on the kid's other device.
/// Works without the app's main store, because a silent push can wake the app in the background.
@MainActor
enum ScreenSync {
    static weak var store: AppStore?
    private static var running = false

    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    static func run() async {
        let coach = ScreenCoach.shared
        coach.refresh()
        guard coach.isSetUp, !running else { return }
        running = true
        defer { running = false }
        await checkHealth()
        finishMeasuredPick()
        guard Keychain.familyToken != nil, ServerConfig.url != nil else { return }

        var local = ScreenLocal.current
        let state = coach.state
        let counts = state.counts
        var body: [String: Any] = [
            "device": coach.deviceID,
            "kind": isPad ? "pad" : "phone",
            "day": state.day.isEmpty ? ScreenEngine.dayKey(Date()) : state.day,
            "minutes": state.minutes,
            "counts": ["prompts": counts.prompts, "breaks": counts.breaks, "movies": counts.movies,
                       "shields": counts.shields, "lifts": counts.lifts, "requests": counts.requests],
            "picks": local.picks,
            "blocked": state.blockReason ?? "",
            "blockedSince": state.blocks["ladder"] ?? 0,
            "setUp": true,
            "goalMet": state.exerciseGoalMet,
            "acks": local.doneCommands,
            "credits": local.pendingCredits.map { ["id": $0.id, "points": $0.points, "title": $0.title, "emoji": $0.emoji] },
            "creditAcks": local.takenCredits,
        ]
        if coach.settings.version > 0,
           let settings = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(coach.settings))) as? [String: Any] {
            body["settings"] = settings
        }
        guard let reply = try? await FamilyClient().screenReport(body) else { return }

        if let settings = reply.settings, settings.version > coach.settings.version {
            ScreenLog.add("sync", "settings \(coach.settings.version) -> \(settings.version)")
            coach.apply(settings)
        }
        coach.send(.elsewhere(reply.elsewhere))
        if isPad { coach.send(.goalMet(reply.goalMetElsewhere)) }
        for command in reply.commands where !local.doneCommands.contains(command.id) {
            ScreenLog.add("sync", "command \(command.type) \(command.minutes)")
            switch command.type {
            case "lift": coach.send(.lift(.parent, minutes: command.minutes > 0 ? command.minutes : nil))
            case "evidence": coach.send(.lift(.physical, minutes: nil))
            case "extra": coach.send(.extra(max(command.minutes, 5)))
            case "reblock": coach.send(.reblock)
            default: break
            }
            local.doneCommands.append(command.id)
        }
        local.doneCommands = Array(local.doneCommands.suffix(60))
        // The server has the iPad's points now; the iPhone collects them.
        local.pendingCredits = []
        if let store, !store.data.screenCompanion {
            for credit in reply.credits where !local.takenCredits.contains(credit.id) {
                store.addScreenSmart(points: credit.points, title: credit.title, emoji: credit.emoji, id: credit.id)
                local.takenCredits.append(credit.id)
            }
            local.takenCredits = Array(local.takenCredits.suffix(60))
        }
        local.requests = reply.requests
        local.game = reply.game
        if let store {
            local.exerciseGoal = store.data.kid.activeMinutesGoal
            local.stepsGoal = store.data.kid.stepsGoal
            local.age = store.data.kid.age
        }
        ScreenLocal.current = local

        // The kid's other device is blocked: has there been enough movement since to lift it?
        if !isPad, reply.blockedElsewhere > 0, !ScreenEngine.inWindDown(Date(), settings: coach.settings) {
            let evidence = await ScreenHealth.evidence(since: Date(timeIntervalSince1970: reply.blockedElsewhere))
            if enough(evidence, coach.settings) { try? await FamilyClient().screenLiftOtherDevices() }
        }
        coach.refresh()
    }

    static func enough(_ evidence: ScreenHealth.Evidence, _ settings: ScreenSettings) -> Bool {
        evidence.exercise >= settings.liftExercise || evidence.steps >= settings.liftSteps || evidence.longestWorkout >= settings.liftWorkout
    }

    /// Reads Health for the day's exercise goal and, when blocked, for movement since the block began.
    static func checkHealth() async {
        let coach = ScreenCoach.shared
        guard !isPad, coach.isSetUp, ScreenHealth.isAvailable else { return }
        let goal = ScreenLocal.current.exerciseGoal
        let day = await ScreenHealth.today()
        coach.send(.goalMet(goal > 0 && day.exercise >= goal))
        guard let since = coach.state.blocks["ladder"] else { return }
        let settings = coach.settings
        var line: String
        if ScreenEngine.inWindDown(Date(), settings: settings) {
            // Nothing energetic is asked for this late: learning, a photo or a grown-up unlocks.
            line = "It's wind-down time: a learning block or a grown-up unlocks."
        } else {
            let evidence = await ScreenHealth.evidence(since: Date(timeIntervalSince1970: since))
            if enough(evidence, settings) {
                ScreenLog.add("health", "movement lifts the block")
                coach.send(.lift(.physical, minutes: nil))
                return
            }
            line = "Moving so far: \(evidence.exercise) of \(settings.liftExercise) active minutes, \(evidence.steps.formatted()) of \(settings.liftSteps.formatted()) steps."
        }
        var state = ScreenStore.state
        if state.blocks["ladder"] != nil, state.evidenceLine != line {
            state.evidenceLine = line
            ScreenStore.state = state
            coach.state = state
        }
    }

    // MARK: Picked activities and Screen smart points

    /// Points an activity picked right now would earn: most for stopping at the heads-up or
    /// tapping "I'm at a break", less after the reminder, one when nobody asked, none once blocked.
    static func pointsForPick(_ state: ScreenState, now: Date = Date()) -> Int {
        if state.blocks["ladder"] != nil || state.blocks["ceiling"] != nil { return 0 }
        switch state.phase {
        case .headsUp: return 3
        case .prompted: return state.atBreakTapped ? 3 : 2
        case .reminded: return 1
        case .idle: break
        }
        if let last = state.breaks.last, !last.credited, now.timeIntervalSince1970 - last.at < 3600 {
            return last.tapped ? 3 : last.reminded ? 1 : 2
        }
        return 1
    }

    static func pick(_ activity: ScreenActivity, measured: Bool) {
        let coach = ScreenCoach.shared
        let points = pointsForPick(coach.state)
        if coach.state.phase == .headsUp { coach.send(.atBreak) }
        var state = ScreenStore.state
        if let index = state.breaks.indices.last, !state.breaks[index].credited {
            state.breaks[index].credited = true
            ScreenStore.state = state
        }
        ScreenLocal.change {
            $0.pick = ScreenPick(activity: activity, at: Date().timeIntervalSince1970, points: points, measured: measured, learnAtStart: coach.state.learn)
        }
        coach.refresh()
    }

    /// Seconds until a ticked activity can be marked done: a minimum time applies before points.
    static func waitLeft(_ pick: ScreenPick, now: Date = Date()) -> Int {
        let needed = Double(min(max(pick.activity.minutes, 3), 10)) * 60
        return max(0, Int(pick.at + needed - now.timeIntervalSince1970))
    }

    /// Marks the picked activity done and hands out its points.
    static func finishPick() {
        guard let pick = ScreenLocal.current.pick else { return }
        let state = ScreenCoach.shared.state
        // Carrying on with games or videos after picking means it wasn't really a break.
        let keptGoing = state.lastPassiveStep > pick.at + 120
        let points = keptGoing ? 0 : pick.points
        ScreenLocal.change {
            $0.pick = nil
            $0.picks[pick.activity.title, default: 0] += 1
            $0.skips[pick.activity.id] = 0
        }
        ScreenLog.add("app", "activity done, \(points) points")
        guard points > 0 else { return }
        let title = "Screen smart: " + pick.activity.title
        if let store, !store.data.screenCompanion {
            store.addScreenSmart(points: points, title: title, emoji: pick.activity.emoji)
        } else {
            ScreenLocal.change { $0.pendingCredits.append(ScreenCredit(id: UUID().uuidString, points: points, title: title, emoji: pick.activity.emoji)) }
        }
    }

    /// A learning block is timed by the device: finish it once the minutes are there.
    static func finishMeasuredPick() {
        guard let pick = ScreenLocal.current.pick, pick.measured else { return }
        let coach = ScreenCoach.shared
        if coach.state.learn - pick.learnAtStart >= coach.settings.learnBlock { finishPick() }
    }
}

extension AppStore {
    /// Screen smart can't earn more than this in a day, so a learning app left open can't farm points.
    static let screenSmartCap = 6

    var screenSmartToday: Int {
        data.kidBonuses.filter { $0.id.hasPrefix("screen-") && Calendar.current.isDateInToday($0.day) }.map(\.points).reduce(0, +)
    }

    /// Screen smart points are ordinary Spotter points: they count toward levels and pocket money.
    func addScreenSmart(points: Int, title: String, emoji: String, id: String = UUID().uuidString) {
        guard !data.kidBonuses.contains(where: { $0.id == "screen-" + id }) else { return }
        let earned = min(points, max(0, Self.screenSmartCap - screenSmartToday))
        guard earned > 0 else { return }
        data.kidBonuses.append(KidBonus(id: "screen-" + id, day: Calendar.current.startOfDay(for: Date()), title: title,
                                        emoji: emoji, points: earned, from: "Screen smart"))
        kidCelebration = Celebration(emoji: emoji, title: "Screen smart!", points: earned, big: earned >= 3)
    }

    /// Runs the coach's sync, then shares the new points with the family.
    func syncScreen() async {
        guard data.mode == .kid, demoScreen == nil else { return }
        ScreenSync.store = self
        await ScreenSync.run()
    }
}
