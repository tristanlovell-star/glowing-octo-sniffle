import XCTest
@testable import Spotter

/// The screen time coach's rules, driven the way the system drives them: one usage step at a time.
final class ScreenEngineTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Brisbane")!
        return c
    }()

    /// Monday 14 December 2026 at the given time.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 14) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func rules() -> ScreenSettings {
        var s = ScreenSettings()
        s.rulesOn = true
        return s
    }

    /// Uses one group without stopping from `start`, a step every five minutes, up to `minutes` of use.
    @discardableResult
    private func use(_ group: ScreenGroup, from: Int = 0, to minutes: Int, start: Date, _ s: inout ScreenState, _ settings: ScreenSettings) -> [ScreenNotice] {
        var all: [ScreenNotice] = []
        var minute = from + 5
        while minute <= minutes {
            let now = start.addingTimeInterval(Double(minute - from) * 60)
            all += ScreenEngine.apply(.usage(group, minute), to: &s, settings: settings, now: now, calendar: calendar)
            minute += 5
        }
        return all
    }

    func testWatchingPastTheBudgetWalksTheWholeLadder() {
        var settings = rules()
        settings.stretch = 600 // only the budget matters here
        var s = ScreenState()
        // School day budget is 60 minutes. Nothing happens before it.
        XCTAssertEqual(use(.watch, to: 55, start: at(15), &s, settings), [])
        // At 60: a heads-up, with the break prompt booked for 25 minutes later.
        let due = ScreenEngine.apply(.usage(.watch, 60), to: &s, settings: settings, now: at(16), calendar: calendar)
        XCTAssertEqual(due, [.headsUp(group: "watch", grace: 25), .breakPrompt(after: 25 * 60)])
        XCTAssertEqual(s.phase, .headsUp)
        // Still watching: prompt time passes at 16:25, reminder ten minutes after that, block ten after that.
        let rest = use(.watch, from: 60, to: 105, start: at(16), &s, settings)
        XCTAssertEqual(rest, [.reminder, .blocked])
        XCTAssertEqual(s.blockReason, "ladder")
        XCTAssertEqual(s.counts.prompts, 1)
        XCTAssertEqual(s.counts.shields, 1)
        XCTAssertEqual(s.minutes["watch"], 105, "blocked at the step after the reminder's ten minutes")
    }

    func testScrollGetsThePromptStraightAway() {
        var settings = rules()
        settings.stretch = 600
        var s = ScreenState()
        let notices = use(.scroll, to: 60, start: at(15), &s, settings)
        XCTAssertEqual(notices, [.breakPrompt(after: 0)])
        XCTAssertEqual(s.phase, .prompted)
    }

    func testStoppingCountsAsABreakAndGivesFreshTime() {
        var settings = rules()
        settings.stretch = 600
        var s = ScreenState()
        use(.play, to: 60, start: at(15), &s, settings)
        XCTAssertEqual(s.phase, .headsUp)
        // Nothing for 40 minutes, then Spotter is opened.
        let later = ScreenEngine.apply(.tick, to: &s, settings: settings, now: at(16, 40), calendar: calendar)
        XCTAssertEqual(later, [], "the prompt had already gone out, so there's nothing to cancel")
        XCTAssertEqual(s.phase, .idle)
        XCTAssertEqual(s.counts.breaks, 1)
        XCTAssertEqual(s.breaks.count, 1)
        XCTAssertEqual(s.grantedUntil, 90)
        // Playing again doesn't prompt until that fresh half hour is used.
        XCTAssertEqual(use(.play, from: 60, to: 85, start: at(17), &s, settings), [])
        XCTAssertEqual(use(.play, from: 85, to: 90, start: at(17, 25), &s, settings).first, .headsUp(group: "play", grace: 10))
    }

    func testALongUnbrokenStretchIsDueBeforeTheBudget() {
        var settings = rules()
        settings.budget = ScreenDayValues(school: 240, weekend: 240, holiday: 240)
        var s = ScreenState()
        let notices = use(.watch, to: 45, start: at(10), &s, settings)
        XCTAssertEqual(notices.first, .headsUp(group: "watch", grace: 25))
        XCTAssertEqual(s.minutes["watch"], 45)
    }

    func testAStretchWithABreakInItIsNotDue() {
        var settings = rules()
        settings.budget = ScreenDayValues(school: 240, weekend: 240, holiday: 240)
        var s = ScreenState()
        XCTAssertEqual(use(.watch, to: 25, start: at(10), &s, settings), [])
        // Half an hour off, then another 25 minutes.
        XCTAssertEqual(use(.watch, from: 25, to: 50, start: at(11), &s, settings), [])
        XCTAssertEqual(s.phase, .idle)
    }

    func testTenMinutesOfLearningLiftsTheBlock() {
        var settings = rules()
        settings.stretch = 600
        var s = ScreenState()
        use(.watch, to: 110, start: at(14), &s, settings)
        XCTAssertEqual(s.blockReason, "ladder")
        XCTAssertEqual(ScreenEngine.apply(.usage(.learn, 5), to: &s, settings: settings, now: at(16, 10), calendar: calendar), [])
        let lifted = ScreenEngine.apply(.usage(.learn, 10), to: &s, settings: settings, now: at(16, 15), calendar: calendar)
        XCTAssertEqual(lifted, [.lifted(by: "learn")])
        XCTAssertNil(s.blockReason)
        XCTAssertEqual(s.grantedUntil, s.passive + 30)
    }

    func testLearningPastTheDailyTargetNeedsTheExerciseGoalToo() {
        var settings = rules()
        settings.stretch = 600
        var s = ScreenState()
        // Thirty minutes of learning already done this morning.
        ScreenEngine.apply(.usage(.learn, 30), to: &s, settings: settings, now: at(9), calendar: calendar)
        use(.watch, to: 110, start: at(14), &s, settings)
        XCTAssertEqual(s.blockReason, "ladder")
        let nudge = ScreenEngine.apply(.usage(.learn, 40), to: &s, settings: settings, now: at(16, 20), calendar: calendar)
        XCTAssertEqual(nudge, [.learnNudge])
        XCTAssertEqual(s.blockReason, "ladder")
        // Once the app has seen the exercise goal met, the next learning step lifts it.
        ScreenEngine.apply(.goalMet(true), to: &s, settings: settings, now: at(16, 21), calendar: calendar)
        let lifted = ScreenEngine.apply(.usage(.learn, 45), to: &s, settings: settings, now: at(16, 25), calendar: calendar)
        XCTAssertEqual(lifted, [.lifted(by: "learn")])
    }

    func testTheDailyCeilingBlocksAndOnlyAParentLiftsIt() {
        var settings = rules()
        settings.budget = ScreenDayValues(school: 600, weekend: 600, holiday: 600)
        settings.stretch = 6000
        var s = ScreenState()
        let notices = use(.play, to: 120, start: at(9), &s, settings)
        XCTAssertEqual(notices, [.ceilingWarning(left: 5), .cancelBreakPrompt, .ceiling])
        XCTAssertEqual(s.blockReason, "ceiling")
        // Evidence doesn't lift it.
        ScreenEngine.apply(.lift(.physical, minutes: nil), to: &s, settings: settings, now: at(11, 30), calendar: calendar)
        XCTAssertEqual(s.blockReason, "ceiling")
        // A parent saying yes to 20 more minutes does.
        let more = ScreenEngine.apply(.extra(20), to: &s, settings: settings, now: at(11, 40), calendar: calendar)
        XCTAssertTrue(more.contains(.lifted(by: "parent")))
        XCTAssertNil(s.blockReason)
        XCTAssertEqual(ScreenEngine.ceiling(at(11, 40), settings: settings, state: s, calendar), 140)
    }

    func testBedtimeBlocksAndTheMorningStartsFresh() {
        let settings = rules()
        var s = ScreenState()
        use(.watch, to: 30, start: at(17), &s, settings)
        // School-night bedtime is 8:00 pm.
        XCTAssertEqual(ScreenEngine.apply(.bedWarning, to: &s, settings: settings, now: at(19, 55), calendar: calendar), [.bedWarning])
        let bed = ScreenEngine.apply(.tick, to: &s, settings: settings, now: at(20, 0), calendar: calendar)
        XCTAssertTrue(bed.contains(.bed))
        XCTAssertEqual(s.blockReason, "bed")
        // Past midnight it's a new day but still bedtime.
        ScreenEngine.apply(.tick, to: &s, settings: settings, now: at(1, 0, day: 15), calendar: calendar)
        XCTAssertEqual(s.blockReason, "bed")
        XCTAssertEqual(s.passive, 0)
        // After wake-up the block is gone.
        ScreenEngine.apply(.tick, to: &s, settings: settings, now: at(6, 45, day: 15), calendar: calendar)
        XCTAssertNil(s.blockReason)
    }

    func testOnlyTwoLiftsInWindDownThenQuietUntilMorning() {
        var settings = rules()
        settings.stretch = 6000
        settings.budget = ScreenDayValues(school: 10, weekend: 10, holiday: 10)
        settings.bedtime = ScreenDayValues(school: 23 * 60, weekend: 23 * 60, holiday: 23 * 60)
        settings.graceScroll = 0
        settings.reminderAfter = 5
        settings.blockAfter = 5
        var s = ScreenState()
        // Wind-down starts at 7:00 pm. Scroll until blocked, lift, twice.
        use(.scroll, to: 25, start: at(19), &s, settings)
        XCTAssertEqual(s.blockReason, "ladder")
        ScreenEngine.apply(.lift(.physical, minutes: nil), to: &s, settings: settings, now: at(19, 30), calendar: calendar)
        XCTAssertEqual(s.windDownLifts, 1)
        use(.scroll, from: 25, to: 70, start: at(19, 30), &s, settings)
        XCTAssertEqual(s.blockReason, "ladder")
        ScreenEngine.apply(.lift(.physical, minutes: nil), to: &s, settings: settings, now: at(20, 20), calendar: calendar)
        XCTAssertEqual(s.windDownLifts, 2)
        // When that last half hour is used, it goes quiet with no prompt.
        let last = use(.scroll, from: 70, to: 105, start: at(20, 20), &s, settings)
        XCTAssertEqual(last, [.quiet])
        XCTAssertEqual(s.blockReason, "quiet")
        // A parent can still lift it.
        ScreenEngine.apply(.lift(.parent, minutes: 15), to: &s, settings: settings, now: at(21), calendar: calendar)
        XCTAssertNil(s.blockReason)
    }

    func testObservationWeekMeasuresButNeverPromptsOrBlocks() {
        var settings = ScreenSettings()
        settings.rulesOn = false
        var s = ScreenState()
        XCTAssertEqual(use(.watch, to: 180, start: at(9), &s, settings), [])
        XCTAssertEqual(s.minutes["watch"], 180)
        XCTAssertFalse(s.isBlocked)
        XCTAssertFalse(ScreenEngine.apply(.tick, to: &s, settings: settings, now: at(22), calendar: calendar).contains(.bed))
    }

    func testMovieModePutsThePromptBackButNotPastBedtime() {
        var settings = rules()
        settings.stretch = 600
        var s = ScreenState()
        use(.watch, to: 60, start: at(18), &s, settings)
        XCTAssertEqual(s.phase, .headsUp)
        // At 7:00 pm, "90 minutes left" would run past the 8:00 pm bedtime: capped at 7:55.
        let notices = ScreenEngine.apply(.movie(90), to: &s, settings: settings, now: at(19), calendar: calendar)
        XCTAssertEqual(notices, [.cancelBreakPrompt, .breakPrompt(after: 55 * 60)])
        XCTAssertEqual(s.counts.movies, 1)
    }

    func testSettingsFromAnOlderVersionStillLoad() {
        let old = #"{"version": 4, "rulesOn": true, "stretch": 30}"#.data(using: .utf8)
        let settings = ScreenSettings.tolerant(from: old, defaults: ScreenSettings())
        XCTAssertEqual(settings.version, 4)
        XCTAssertTrue(settings.rulesOn)
        XCTAssertEqual(settings.stretch, 30)
        XCTAssertEqual(settings.liftMinutes, 30)
        XCTAssertEqual(ScreenSettings.tolerant(from: Data("junk".utf8), defaults: ScreenSettings()), ScreenSettings())
    }
}

/// The suggestion rules and the pieces around the engine.
final class ScreenCoachTests: XCTestCase {
    func testWindDownOffersOnlyCalmIdeasPlusALearningBlock() {
        var context = ScreenIdeas.Context()
        context.windDown = true
        context.daylight = false
        let chosen = ScreenIdeas.choose(from: [], context: context)
        XCTAssertEqual(chosen.ideas.count, 3)
        XCTAssertFalse(chosen.ideas.contains { $0.activity.kind == .move || $0.activity.outdoor })
        XCTAssertTrue(chosen.ideas.contains { $0.onScreen }, "a learning block is still offered after wind-down")
        XCTAssertEqual(ScreenIdeas.lean(context).0, .calm)
    }

    func testBehindOnMovingLeadsWithMovingAndSaysWhy() {
        var context = ScreenIdeas.Context()
        context.steps = 5600
        context.stepsGoal = 8000
        context.exercise = 10
        context.exerciseGoal = 60
        context.learn = 30
        context.dayFraction = 0.9
        let (lean, why) = ScreenIdeas.lean(context)
        XCTAssertEqual(lean, .move)
        XCTAssertTrue(why.contains("2,400 steps"), why)
        let chosen = ScreenIdeas.choose(from: [], context: context)
        XCTAssertEqual(chosen.ideas.first?.activity.kind, .move)
    }

    func testABigDayOfSportLeadsWithLearning() {
        var context = ScreenIdeas.Context()
        context.exercise = 95
        context.exerciseGoal = 60
        context.learn = 10
        let chosen = ScreenIdeas.choose(from: [], context: context)
        XCTAssertEqual(ScreenIdeas.lean(context).0, .mind)
        XCTAssertEqual(chosen.ideas.first?.id, ScreenIdeas.learnBlockID)
        XCTAssertTrue(chosen.why.contains("sport"), chosen.why)
    }

    func testIdeasJustShownAreNotShownAgainStraightAway() {
        var context = ScreenIdeas.Context()
        context.hasLearnApps = false
        let first = ScreenIdeas.choose(from: [], context: context).ideas.map(\.id)
        context.lastShown = first
        let second = ScreenIdeas.choose(from: [], context: context).ideas.map(\.id)
        XCTAssertEqual(first.count, 3)
        XCTAssertTrue(Set(first).isDisjoint(with: second), "\(first) then \(second)")
    }

    func testNoOutdoorIdeasAfterDarkAndNoneTooOldForTheKid() {
        var context = ScreenIdeas.Context()
        context.daylight = false
        context.age = 6
        for turn in 0..<8 {
            let ideas = ScreenIdeas.choose(from: [], context: context, turn: turn).ideas
            XCTAssertFalse(ideas.contains { $0.activity.outdoor || $0.activity.minAge > 6 })
        }
    }

    @MainActor
    func testStoppingEarlyEarnsMoreAndBeingBlockedEarnsNothing() {
        var state = ScreenState()
        XCTAssertEqual(ScreenSync.pointsForPick(state), 1, "unprompted")
        state.phase = .headsUp
        XCTAssertEqual(ScreenSync.pointsForPick(state), 3)
        state.phase = .prompted
        XCTAssertEqual(ScreenSync.pointsForPick(state), 2)
        state.phase = .reminded
        XCTAssertEqual(ScreenSync.pointsForPick(state), 1)
        state.phase = .idle
        state.blocks["ladder"] = 1
        XCTAssertEqual(ScreenSync.pointsForPick(state), 0)
        state.blocks = [:]
        state.breaks = [ScreenBreak(at: Date().timeIntervalSince1970 - 600, tapped: true, reminded: false)]
        XCTAssertEqual(ScreenSync.pointsForPick(state), 3, "a break taken after tapping I'm at a break")
    }

    func testServerAnswersAreReadEvenWithPiecesMissing() {
        let reply = ScreenReply(Data(#"{"settings":{"version":3,"rulesOn":true,"budget":{"school":30,"weekend":90,"holiday":90}},"elsewhere":20,"commands":[{"id":"a","at":1,"type":"extra","minutes":15}],"requests":[{"id":"r","at":1798442607233,"type":"more","minutes":20,"note":"x","status":"waiting","check":null}],"game":null}"#.utf8))
        XCTAssertEqual(reply.settings?.version, 3)
        XCTAssertEqual(reply.settings?.budget.school, 30)
        XCTAssertEqual(reply.settings?.liftMinutes, 30, "missing settings keep their defaults")
        XCTAssertEqual(reply.elsewhere, 20)
        XCTAssertEqual(reply.commands.first?.type, "extra")
        XCTAssertEqual(reply.requests.first?.what, "20 more minutes (x)")
        XCTAssertNil(reply.game)

        let kids = ScreenKidOverview.list(Data(#"{"kids":[{"id":"k","settings":null,"today":null,"devices":[],"days":[{"day":"2026-12-20","minutes":{"watch":100},"prompts":1,"breaks":0,"movies":0,"shields":0,"lifts":0,"requests":0,"picks":{}},{"day":"2026-12-27","minutes":{"watch":40,"play":20,"learn":30},"prompts":2,"breaks":2,"movies":0,"shields":0,"lifts":0,"requests":0,"picks":{"Read a book":2}}],"requests":[]}]}"#.utf8))
        XCTAssertEqual(kids.count, 1)
        XCTAssertNil(kids[0].settings)
        let week = kids[0].week(endingAt: "2026-12-28")
        XCTAssertEqual(week.thisWeek, 60)
        XCTAssertEqual(week.lastWeek, 100)
        XCTAssertEqual(week.breaks, 2)
        XCTAssertEqual(week.topPicks, ["Read a book"])
    }
}
