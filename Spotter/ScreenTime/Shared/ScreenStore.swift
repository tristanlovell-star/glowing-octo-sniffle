import FamilyControls
import Foundation
import ManagedSettings

/// Settings, today's state and the app groups, kept where the app and the extensions can all
/// reach them, plus the one place that turns an event into state, shields and notifications.
enum ScreenStore {
    static let shield = ManagedSettingsStore(named: ManagedSettingsStore.Name("spotterScreen"))

    static var settings: ScreenSettings {
        get { ScreenSettings.tolerant(from: ScreenShared.defaults.data(forKey: "screen.settings"), defaults: ScreenSettings()) }
        set { ScreenShared.defaults.set(try? JSONEncoder().encode(newValue), forKey: "screen.settings") }
    }

    static var state: ScreenState {
        get { ScreenState.tolerant(from: ScreenShared.defaults.data(forKey: "screen.state"), defaults: ScreenState()) }
        set { ScreenShared.defaults.set(try? JSONEncoder().encode(newValue), forKey: "screen.state") }
    }

    /// The kid's first name, for friendlier messages.
    static var name: String {
        get { ScreenShared.defaults.string(forKey: "screen.name") ?? "" }
        set { ScreenShared.defaults.set(newValue, forKey: "screen.name") }
    }

    // MARK: App groups (opaque tokens; they never leave the device)

    static func selection(_ group: ScreenGroup) -> FamilyActivitySelection {
        guard let data = ScreenShared.defaults.data(forKey: "screen.selection." + group.rawValue),
              let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else {
            return FamilyActivitySelection()
        }
        return selection
    }

    static func save(_ selection: FamilyActivitySelection, for group: ScreenGroup) {
        if let data = try? JSONEncoder().encode(selection) {
            ScreenShared.defaults.set(data, forKey: "screen.selection." + group.rawValue)
        }
    }

    static func count(_ group: ScreenGroup) -> Int {
        let s = selection(group)
        return s.applicationTokens.count + s.categoryTokens.count + s.webDomainTokens.count
    }

    // MARK: Events

    /// When the app last asked the system to watch usage. Steps that arrive in the first moments
    /// after are the system catching up on earlier use, not fresh use.
    static var registeredAt: Double {
        get { ScreenShared.defaults.double(forKey: "screen.registeredAt") }
        set { ScreenShared.defaults.set(newValue, forKey: "screen.registeredAt") }
    }

    /// Applies one event: updates today's state, sets or clears the shield, posts notifications.
    @discardableResult
    static func handle(_ event: ScreenEngine.Event, source: String, now: Date = Date()) -> [ScreenNotice] {
        var current = state
        let rules = settings
        let wasBlocked = current.blockReason
        let notices = ScreenEngine.apply(event, to: &current, settings: rules, now: now)
        state = current
        if current.blockReason != wasBlocked { ScreenLog.add(source, "block: \(wasBlocked ?? "none") -> \(current.blockReason ?? "none")") }
        applyShield(current, rules)
        for notice in notices {
            ScreenLog.add(source, "notice: \(notice)")
            ScreenNotifier.post(notice, state: current, settings: rules)
        }
        return notices
    }

    /// A catch-up step: remember the minutes, but don't start prompting off the back of it.
    static func noteUsage(_ group: ScreenGroup, _ minute: Int, now: Date = Date()) {
        var current = state
        if current.day != ScreenEngine.dayKey(now) {
            current = ScreenState()
            current.day = ScreenEngine.dayKey(now)
        }
        current.minutes[group.rawValue] = max(current.minutes[group.rawValue] ?? 0, minute)
        state = current
    }

    static func applyShield(_ state: ScreenState, _ settings: ScreenSettings) {
        guard settings.rulesOn, state.isBlocked else {
            shield.shield.applications = nil
            shield.shield.applicationCategories = nil
            shield.shield.webDomains = nil
            shield.shield.webDomainCategories = nil
            shield.application.denyAppRemoval = settings.rulesOn ? true : nil
            return
        }
        var apps = Set<ApplicationToken>()
        var categories = Set<ActivityCategoryToken>()
        var domains = Set<WebDomainToken>()
        for group in ScreenGroup.passive {
            let picked = selection(group)
            apps.formUnion(picked.applicationTokens)
            categories.formUnion(picked.categoryTokens)
            domains.formUnion(picked.webDomainTokens)
        }
        // Anything a parent put in Create and learn stays open even if its category is blocked.
        let learn = selection(.learn).applicationTokens
        shield.shield.applications = apps.isEmpty ? nil : apps.subtracting(learn)
        shield.shield.applicationCategories = categories.isEmpty ? nil : .specific(categories, except: learn)
        shield.shield.webDomains = domains.isEmpty ? nil : domains
        shield.shield.webDomainCategories = categories.isEmpty ? nil : .specific(categories)
        shield.application.denyAppRemoval = true
    }

    // MARK: Notes passed from the block screen and notifications to the app

    /// What the app should show when it next comes forward ("unlock", "ask", "break"), and when it was asked.
    static func askToOpen(_ what: String) {
        ScreenShared.defaults.set(what, forKey: "screen.open.what")
        ScreenShared.defaults.set(Date().timeIntervalSince1970, forKey: "screen.open.at")
    }

    static func takeOpenRequest() -> String? {
        let at = ScreenShared.defaults.double(forKey: "screen.open.at")
        guard at > 0 else { return nil }
        ScreenShared.defaults.set(0.0, forKey: "screen.open.at")
        guard Date().timeIntervalSince1970 - at < 60 else { return nil }
        return ScreenShared.defaults.string(forKey: "screen.open.what")
    }
}
