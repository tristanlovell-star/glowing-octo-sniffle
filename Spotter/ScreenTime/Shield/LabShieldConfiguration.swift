import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Draws the lab's block screen. The real one will be friendlier; this one only needs two buttons
/// so we can find out what each can do.
final class LabShieldConfiguration: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration { make("app") }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { make("app in category") }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { make("website") }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { make("website in category") }

    private func make(_ kind: String) -> ShieldConfiguration {
        LabLog.add("shield", "block screen drawn for \(kind)")
        LabStore.shieldDraws += 1
        return ShieldConfiguration(
            backgroundBlurStyle: .systemMaterial,
            icon: UIImage(systemName: "figure.walk"),
            title: ShieldConfiguration.Label(text: "Time for a break (lab)", color: .label),
            subtitle: ShieldConfiguration.Label(text: "Main button tries: \(LabStore.shieldRoute)\(LabStore.shieldNotifies ? " + notification" : "")", color: .secondaryLabel),
            primaryButtonLabel: ShieldConfiguration.Label(text: "Show me ideas", color: .white),
            primaryButtonBackgroundColor: .systemOrange,
            secondaryButtonLabel: ShieldConfiguration.Label(text: "Not now", color: .systemOrange)
        )
    }
}
