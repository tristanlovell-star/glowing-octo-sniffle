import Foundation

/// The rules of the screen time coach, as plain functions over `ScreenState`. No Apple frameworks,
/// so it runs the same in the app, in the monitor extension and in tests.
///
/// The system reports use in steps (every `step` minutes of a group). Each step that arrives is
/// also the sign that use is continuing, which is what moves the ladder on.
enum ScreenEngine {
    /// Minutes between the usage steps the app asks the system for.
    static let step = 5
    /// How long with no Watch, Play or Scroll counts as a real break.
    static let breakGap = 15.0 * 60

    enum LiftKind: String { case learn, physical, photo, parent }

    enum Event {
        /// A group's use today has reached this many minutes.
        case usage(ScreenGroup, Int)
        /// Nothing happened; just bring the state up to the clock.
        case tick
        case bedWarning
        /// "I'm at a break" was tapped.
        case atBreak
        /// "I'm watching a movie" with this many minutes left.
        case movie(Int)
        case lift(LiftKind, minutes: Int?)
        /// A parent said yes to more time.
        case extra(Int)
        /// A parent reversed an automatic approval.
        case reblock
        case elsewhere(Int)
        case goalMet(Bool)
    }

    static func dayKey(_ date: Date, _ calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func minuteOfDay(_ date: Date, _ calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// Budgets go by today: Saturday and Sunday are weekend days.
    static func dayKind(_ date: Date, settings: ScreenSettings, _ calendar: Calendar = .current) -> ScreenDayKind {
        if settings.holiday { return .holiday }
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 || weekday == 7 ? .weekend : .school
    }

    /// Evening times go by tomorrow: Friday and Saturday nights are weekend nights.
    static func nightKind(_ date: Date, settings: ScreenSettings, _ calendar: Calendar = .current) -> ScreenDayKind {
        if settings.holiday { return .holiday }
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 6 || weekday == 7 ? .weekend : .school
    }

    static func inWindDown(_ date: Date, settings: ScreenSettings, _ calendar: Calendar = .current) -> Bool {
        let minute = minuteOfDay(date, calendar)
        return minute < settings.wake || minute >= settings.windDown[nightKind(date, settings: settings, calendar)]
    }

    static func inBed(_ date: Date, settings: ScreenSettings, _ calendar: Calendar = .current) -> Bool {
        let minute = minuteOfDay(date, calendar)
        return minute < settings.wake || minute >= settings.bedtime[nightKind(date, settings: settings, calendar)]
    }

    static func budget(_ date: Date, settings: ScreenSettings, _ calendar: Calendar = .current) -> Int {
        settings.budget[dayKind(date, settings: settings, calendar)]
    }

    static func ceiling(_ date: Date, settings: ScreenSettings, state: ScreenState, _ calendar: Calendar = .current) -> Int {
        settings.ceiling[dayKind(date, settings: settings, calendar)] + state.ceilingExtra
    }

    /// Minutes of Watch, Play and Scroll left before a break is next due.
    static func minutesLeft(_ state: ScreenState, settings: ScreenSettings, now: Date, _ calendar: Calendar = .current) -> Int {
        max(0, max(budget(now, settings: settings, calendar), state.grantedUntil) - state.passive)
    }

    @discardableResult
    static func apply(_ event: Event, to s: inout ScreenState, settings: ScreenSettings, now: Date,
                      calendar: Calendar = .current) -> [ScreenNotice] {
        var out: [ScreenNotice] = []
        let t = now.timeIntervalSince1970
        if s.day != dayKey(now, calendar) {
            // A new day: everything starts again. Bedtime is put back by the clock check below.
            s = ScreenState()
            s.day = dayKey(now, calendar)
        }

        switch event {
        case .usage(let group, let minute):
            guard minute > (s.minutes[group.rawValue] ?? 0) else { break }
            s.minutes[group.rawValue] = minute
            if group == .learn {
                learned(&s, settings, now, calendar, &out)
            } else {
                used(group, &s, settings, now, calendar, &out)
            }

        case .tick:
            break

        case .bedWarning:
            if settings.rulesOn, s.blocks["bed"] == nil { out.append(.bedWarning) }

        case .atBreak:
            s.atBreakTapped = true
            if s.phase == .headsUp {
                s.phase = .prompted
                s.phaseAt = t
                s.promptAt = t
                out.append(.cancelBreakPrompt)
            }

        case .movie(let asked):
            guard s.phase == .headsUp || s.phase == .prompted else { break }
            let minutes = min(max(asked, 5), settings.movieMax)
            s.phase = .headsUp
            s.promptAt = cappedByBedtime(t + Double(minutes) * 60, now, settings, calendar)
            s.counts.movies += 1
            out.append(.cancelBreakPrompt)
            out.append(.breakPrompt(after: max(60, s.promptAt - t)))

        case .lift(let kind, let minutes):
            let parent = kind == .parent
            guard s.blocks["ladder"] != nil || (parent && (s.blocks["quiet"] != nil || s.blocks["ceiling"] != nil)) else { break }
            let give = minutes ?? settings.liftMinutes
            s.blocks["ladder"] = nil
            if parent {
                s.blocks["quiet"] = nil
                if s.blocks["ceiling"] != nil { raiseCeiling(&s, settings, now, calendar, by: give) }
            }
            s.grantedUntil = s.passive + give
            s.counts.lifts += 1
            s.evidenceLine = ""
            if inWindDown(now, settings: settings, calendar) { s.windDownLifts += 1 }
            out.append(.lifted(by: kind.rawValue))

        case .extra(let minutes):
            s.blocks["ladder"] = nil
            s.blocks["quiet"] = nil
            if s.passive + minutes > ceiling(now, settings: settings, state: s, calendar) {
                raiseCeiling(&s, settings, now, calendar, by: minutes)
            }
            s.blocks["ceiling"] = nil
            s.grantedUntil = max(s.grantedUntil, s.passive) + minutes
            s.phase = .idle
            s.recentSteps = []
            out.append(.cancelBreakPrompt)
            out.append(.lifted(by: LiftKind.parent.rawValue))

        case .reblock:
            if settings.rulesOn, s.blocks["ladder"] == nil {
                s.blocks["ladder"] = t
                s.learnAtBlock = s.learn
                s.grantedUntil = 0
                out.append(.blocked)
            }

        case .elsewhere(let minutes):
            s.elsewhere = max(0, minutes)

        case .goalMet(let met):
            s.exerciseGoalMet = met
        }

        clock(&s, settings, now, calendar, &out)
        return out
    }

    // MARK: Pieces

    private static func used(_ group: ScreenGroup, _ s: inout ScreenState, _ settings: ScreenSettings, _ now: Date,
                             _ calendar: Calendar, _ out: inout [ScreenNotice]) {
        let t = now.timeIntervalSince1970
        let previous = s.lastPassiveStep
        s.lastPassiveStep = t
        guard settings.rulesOn else { return }

        // A long gap since the last step means they stopped for a while.
        if previous > 0, t - previous >= breakGap + Double(step) * 60 {
            if s.phase != .idle { finishBreak(&s, settings, at: previous, &out) }
            s.recentSteps = []
        }
        s.recentSteps = Array((s.recentSteps + [t]).suffix(40))

        let limit = ceiling(now, settings: settings, state: s, calendar)
        if s.passive >= limit {
            if s.blocks["ceiling"] == nil {
                s.blocks["ceiling"] = t
                s.counts.shields += 1
                s.phase = .idle
                out.append(.cancelBreakPrompt)
                out.append(.ceiling)
            }
            return
        }
        if s.passive >= limit - 5, !s.ceilingWarned {
            s.ceilingWarned = true
            out.append(.ceilingWarning(left: limit - s.passive))
        }
        guard s.blocks.isEmpty else { return }

        if s.phase == .idle {
            let due = s.passive >= max(budget(now, settings: settings, calendar), s.grantedUntil) || unbroken(s, settings, t)
            guard due else { return }
            if inWindDown(now, settings: settings, calendar), s.windDownLifts >= 2 {
                // Two lifts used this evening: quiet until morning, with no more prompts.
                s.blocks["quiet"] = t
                s.counts.shields += 1
                out.append(.quiet)
                return
            }
            let grace = settings.grace(group.rawValue)
            s.counts.prompts += 1
            s.dueGroup = group.rawValue
            s.atBreakTapped = false
            s.phaseAt = t
            if grace <= 0 {
                s.phase = .prompted
                s.promptAt = t
                out.append(.breakPrompt(after: 0))
            } else {
                s.phase = .headsUp
                s.promptAt = cappedByBedtime(t + Double(grace) * 60, now, settings, calendar)
                out.append(.headsUp(group: group.rawValue, grace: grace))
                out.append(.breakPrompt(after: max(60, s.promptAt - t)))
            }
            return
        }
        if s.phase == .headsUp, t >= s.promptAt {
            s.phase = .prompted
            s.phaseAt = s.promptAt
        }
        if s.phase == .prompted, t >= s.phaseAt + Double(settings.reminderAfter) * 60 {
            s.phase = .reminded
            s.phaseAt = t
            out.append(.reminder)
        } else if s.phase == .reminded, t >= s.phaseAt + Double(settings.blockAfter) * 60 {
            s.blocks["ladder"] = t
            s.counts.shields += 1
            s.learnAtBlock = s.learn
            s.learnNudged = false
            s.phase = .idle
            s.recentSteps = []
            out.append(.blocked)
        }
    }

    private static func learned(_ s: inout ScreenState, _ settings: ScreenSettings, _ now: Date,
                                _ calendar: Calendar, _ out: inout [ScreenNotice]) {
        guard s.blocks["ladder"] != nil, s.learn - s.learnAtBlock >= settings.learnBlock else { return }
        // Until the day's learning is done a learning block always lifts. After that it only
        // does if the day's exercise is done too.
        if s.learn - settings.learnBlock < settings.learnTarget || s.exerciseGoalMet {
            s.blocks["ladder"] = nil
            s.grantedUntil = s.passive + settings.liftMinutes
            s.counts.lifts += 1
            s.evidenceLine = ""
            if inWindDown(now, settings: settings, calendar) { s.windDownLifts += 1 }
            out.append(.lifted(by: LiftKind.learn.rawValue))
        } else if !s.learnNudged {
            s.learnNudged = true
            out.append(.learnNudge)
        }
    }

    private static func finishBreak(_ s: inout ScreenState, _ settings: ScreenSettings, at: Double, _ out: inout [ScreenNotice]) {
        if s.phase == .headsUp { out.append(.cancelBreakPrompt) }
        s.breaks = Array((s.breaks + [ScreenBreak(at: at, tapped: s.atBreakTapped, reminded: s.phase == .reminded)]).suffix(12))
        s.counts.breaks += 1
        s.phase = .idle
        s.atBreakTapped = false
        s.grantedUntil = s.passive + settings.liftMinutes
        s.recentSteps = []
    }

    /// Time-based changes that don't need a usage step: bedtime, and a prompt cycle that ended in a break.
    private static func clock(_ s: inout ScreenState, _ settings: ScreenSettings, _ now: Date,
                              _ calendar: Calendar, _ out: inout [ScreenNotice]) {
        let t = now.timeIntervalSince1970
        guard settings.rulesOn else {
            s.blocks = [:]
            s.phase = .idle
            return
        }
        if inBed(now, settings: settings, calendar) {
            if s.blocks["bed"] == nil {
                s.blocks["bed"] = t
                s.phase = .idle
                out.append(.cancelBreakPrompt)
                out.append(.bed)
            }
        } else {
            s.blocks["bed"] = nil
            if !inWindDown(now, settings: settings, calendar) { s.blocks["quiet"] = nil }
        }
        if s.phase == .headsUp, t >= s.promptAt {
            s.phase = .prompted
            s.phaseAt = s.promptAt
        }
        if s.phase != .idle, s.lastPassiveStep > 0, t - s.lastPassiveStep >= breakGap + Double(step) * 60 {
            finishBreak(&s, settings, at: s.lastPassiveStep, &out)
        }
    }

    private static func unbroken(_ s: ScreenState, _ settings: ScreenSettings, _ t: Double) -> Bool {
        let needed = max(1, settings.stretch / step)
        guard s.recentSteps.count >= needed else { return false }
        return t - s.recentSteps[s.recentSteps.count - needed] <= Double((needed - 1) * step + 10) * 60
    }

    private static func raiseCeiling(_ s: inout ScreenState, _ settings: ScreenSettings, _ now: Date, _ calendar: Calendar, by minutes: Int) {
        let base = settings.ceiling[dayKind(now, settings: settings, calendar)]
        s.ceilingExtra = max(s.ceilingExtra, s.passive + minutes - base)
        s.ceilingWarned = false
        s.blocks["ceiling"] = nil
    }

    /// Nothing is put off past five minutes before bedtime.
    private static func cappedByBedtime(_ time: Double, _ now: Date, _ settings: ScreenSettings, _ calendar: Calendar) -> Double {
        let minute = minuteOfDay(now, calendar)
        let bed = settings.bedtime[nightKind(now, settings: settings, calendar)]
        guard minute < bed else { return time }
        let latest = now.timeIntervalSince1970 + Double(bed - 5 - minute) * 60
        return max(now.timeIntervalSince1970 + 60, min(time, latest))
    }
}
