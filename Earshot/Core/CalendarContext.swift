import EventKit

/// Looks up what was in the calendar when a conversation happened, so notes can be labelled with the
/// meeting they belong to and who was invited.
enum CalendarContext {
    private static let store = EKEventStore()

    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    static func requestAccess() async -> Bool {
        (try? await store.requestFullAccessToEvents()) ?? false
    }

    /// Calendar events overlapping the given time (with a few minutes' slack), as lines of text.
    static func events(from start: Date, to end: Date) -> [String] {
        guard allowed else { return [] }
        let predicate = store.predicateForEvents(withStart: start.addingTimeInterval(-600), end: end.addingTimeInterval(600), calendars: nil)
        let times = DateFormatter()
        times.dateFormat = "HH:mm"
        return store.events(matching: predicate).filter { !$0.isAllDay }.prefix(6).map { event in
            var line = "\(times.string(from: event.startDate))–\(times.string(from: event.endDate)) \(event.title ?? "Untitled")"
            if let location = event.location, !location.isEmpty { line += " @ \(location)" }
            let people = (event.attendees ?? []).compactMap(\.name).prefix(12)
            if !people.isEmpty { line += " (invited: \(people.joined(separator: ", ")))" }
            return line
        }
    }
}
