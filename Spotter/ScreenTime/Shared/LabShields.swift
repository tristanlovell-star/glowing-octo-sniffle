import FamilyControls
import ManagedSettings

/// The lab's own shield store, separate from anything else on the phone, so clearing it
/// can never touch another app's limits. (Same pattern as SchoolTime Mimic's ShieldController.)
enum LabShields {
    static let store = ManagedSettingsStore(named: ManagedSettingsStore.Name("spotterLab"))

    static var isOn: Bool {
        store.shield.applications != nil || store.shield.applicationCategories != nil || store.shield.webDomains != nil
    }

    static func apply(_ selection: FamilyActivitySelection = LabStore.selection(.fun)) {
        let apps = selection.applicationTokens
        let categories = selection.categoryTokens
        let domains = selection.webDomainTokens
        store.shield.applications = apps.isEmpty ? nil : apps
        store.shield.applicationCategories = categories.isEmpty ? nil : .specific(categories)
        store.shield.webDomains = domains.isEmpty ? nil : domains
    }

    static func lift() {
        store.clearAllSettings()
    }
}
