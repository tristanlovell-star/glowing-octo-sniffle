import FamilyControls
import Foundation

/// The App Group the lab app and its four extensions share. Each target's Info.plist carries the
/// group's name, so nothing here is tied to one bundle ID. (Same pattern as SchoolTime Mimic.)
enum LabGroup {
    static let id = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? ""
    static let defaults = UserDefaults(suiteName: id) ?? .standard

    static var container: URL? {
        id.isEmpty ? nil : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }
}

/// The two groups of apps the lab works with. The real feature will have more.
enum LabAppGroup: String, CaseIterable, Identifiable {
    case fun, learn

    var id: String { rawValue }
    var title: String { self == .fun ? "Fun (games, video)" : "Create and learn" }
}

/// Small settings the app and the extensions both read. Opaque tokens only; no app names.
enum LabStore {
    static func selection(_ group: LabAppGroup) -> FamilyActivitySelection {
        guard let data = LabGroup.defaults.data(forKey: "selection." + group.rawValue),
              let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else {
            return FamilyActivitySelection()
        }
        return selection
    }

    static func save(_ selection: FamilyActivitySelection, for group: LabAppGroup) {
        if let data = try? JSONEncoder().encode(selection) {
            LabGroup.defaults.set(data, forKey: "selection." + group.rawValue)
        }
    }

    /// What the shield's main button should try: see `LabShieldRoute`.
    static var shieldRoute: String {
        get { LabGroup.defaults.string(forKey: "shield.route") ?? "close" }
        set { LabGroup.defaults.set(newValue, forKey: "shield.route") }
    }

    /// Whether the shield's main button also posts a notification that opens Spotter when tapped.
    static var shieldNotifies: Bool {
        get { LabGroup.defaults.bool(forKey: "shield.notifies") }
        set { LabGroup.defaults.set(newValue, forKey: "shield.notifies") }
    }

    /// When the block screen last asked for the suggestions screen (0 when it hasn't).
    static var suggestionsAskedAt: Double {
        get { LabGroup.defaults.double(forKey: "shield.suggestionsAskedAt") }
        set { LabGroup.defaults.set(newValue, forKey: "shield.suggestionsAskedAt") }
    }

    /// How many times the block screen has been drawn, kept as a count because the block screen's
    /// log lines didn't arrive in the first test run.
    static var shieldDraws: Int {
        get { LabGroup.defaults.integer(forKey: "shield.draws") }
        set { LabGroup.defaults.set(newValue, forKey: "shield.draws") }
    }

    /// A stand-in for "a setting a parent changed from their own phone" (question 9).
    static var remoteValue: Int {
        get { LabGroup.defaults.integer(forKey: "remote.value") }
        set { LabGroup.defaults.set(newValue, forKey: "remote.value") }
    }

    // When each experiment began and when its last callback arrived, so the monitor can log
    // elapsed time without doing any real work.
    static func started(_ activity: String) -> Double { LabGroup.defaults.double(forKey: "started." + activity) }
    static func lastCallback(_ activity: String) -> Double { LabGroup.defaults.double(forKey: "last." + activity) }
    static func setLastCallback(_ activity: String, _ time: Double) { LabGroup.defaults.set(time, forKey: "last." + activity) }

    static func markStarted(_ activity: String) {
        LabGroup.defaults.set(Date().timeIntervalSince1970, forKey: "started." + activity)
        LabGroup.defaults.removeObject(forKey: "last." + activity)
    }
}

/// Names shared by the app (which starts the experiments) and the monitor (which hears the callbacks).
enum LabNames {
    static let accuracy = "lab.accuracy"
    static let ladder = "lab.ladder"
    static let learn = "lab.learn"
    static let all = [accuracy, ladder, learn]
}
