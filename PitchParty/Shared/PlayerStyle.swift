import SwiftUI

/// Each singer gets a colour, used on the TV and on their phone.
enum PlayerStyle {
    static let colors: [Color] = [
        Color(red: 0.20, green: 0.66, blue: 1.00),  // blue
        Color(red: 1.00, green: 0.33, blue: 0.47),  // pink
        Color(red: 0.35, green: 0.85, blue: 0.45),  // green
        Color(red: 1.00, green: 0.70, blue: 0.20),  // orange
    ]
    static let names = ["Blue", "Pink", "Green", "Orange"]

    static func color(_ slot: Int) -> Color { colors[((slot % colors.count) + colors.count) % colors.count] }
    static func name(_ slot: Int) -> String { names[((slot % names.count) + names.count) % names.count] }

    static let gold = Color(red: 1.0, green: 0.82, blue: 0.25)
    static let backdrop = LinearGradient(
        colors: [Color(red: 0.10, green: 0.05, blue: 0.25), Color(red: 0.30, green: 0.06, blue: 0.32), Color(red: 0.05, green: 0.04, blue: 0.14)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// The clock both apps use to time-stamp things: seconds since the device started.
func hostNow() -> Double { ProcessInfo.processInfo.systemUptime }
