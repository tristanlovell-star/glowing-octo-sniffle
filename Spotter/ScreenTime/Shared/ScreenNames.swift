import Foundation

/// Names shared by the app, which asks the system to watch usage, and the monitor, which hears back.
enum ScreenNames {
    /// One all-day activity per group, each carrying a ladder of usage steps.
    static func activity(_ group: ScreenGroup) -> String { "st." + group.rawValue }
    static func group(fromActivity name: String) -> ScreenGroup? {
        name.hasPrefix("st.") ? ScreenGroup(rawValue: String(name.dropFirst(3))) : nil
    }
    static func event(_ minute: Int) -> String { "m.\(minute)" }
    static func minute(fromEvent name: String) -> Int? {
        name.hasPrefix("m.") ? Int(name.dropFirst(2)) : nil
    }
    /// Bedtime for one weekday (1 = Sunday), and the early-morning stretch before wake-up.
    static func bed(_ weekday: Int) -> String { "st.bed.\(weekday)" }
    static let wake = "st.wake"
    /// How far each ladder goes: 3 hours for the limited groups, 2 for learning.
    static func ladder(_ group: ScreenGroup) -> [Int] {
        let top = group == .learn ? 120 : 180
        return stride(from: ScreenEngine.step, through: top, by: ScreenEngine.step).map { $0 }
    }
}
