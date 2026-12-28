import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Draws the block screen. What it says depends on why the apps are paused, and it shows how far
/// along the way to unlocking the kid is.
final class ScreenShieldConfiguration: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration { make() }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { make() }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { make() }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { make() }

    private func make() -> ShieldConfiguration {
        let state = ScreenStore.state
        let settings = ScreenStore.settings
        let title: String
        var subtitle: String
        var primary: String? = "OK"
        var secondary: String?
        var icon = "figure.walk"

        switch state.blockReason {
        case "bed", "quiet":
            title = "Time for bed"
            subtitle = "Screens are done for today. See you in the morning!"
            icon = "moon.stars.fill"
        case "ceiling":
            title = "That's today's screen time"
            subtitle = "Create and learn apps still work."
            primary = "Ask for more"
            secondary = "OK"
            icon = "hourglass"
        default:
            title = "Time for a break"
            subtitle = "Do \(settings.learnBlock) minutes of Create and learn, or get moving, to unlock."
            if !state.evidenceLine.isEmpty { subtitle += "\n" + state.evidenceLine }
            let learned = state.learn - state.learnAtBlock
            if learned > 0 { subtitle += "\nLearning so far: \(learned) of \(settings.learnBlock) minutes." }
            primary = "Ways to unlock"
            secondary = "OK"
        }
        return ShieldConfiguration(
            backgroundBlurStyle: .systemMaterial,
            icon: UIImage(systemName: icon),
            title: ShieldConfiguration.Label(text: title, color: .label),
            subtitle: ShieldConfiguration.Label(text: subtitle, color: .secondaryLabel),
            primaryButtonLabel: primary.map { ShieldConfiguration.Label(text: $0, color: .white) },
            primaryButtonBackgroundColor: .systemOrange,
            secondaryButtonLabel: secondary.map { ShieldConfiguration.Label(text: $0, color: .systemOrange) }
        )
    }
}
