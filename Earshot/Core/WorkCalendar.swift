import Foundation

/// A second calendar read from a published link (for example a work Outlook calendar that can't be
/// added to the iPhone). The link is kept in the Keychain and only ever fetched from this phone.
@MainActor
enum WorkCalendar {
    enum FeedError: LocalizedError {
        case badLink
        case notACalendar
        case http(Int)
        var errorDescription: String? {
            switch self {
            case .badLink: return "That doesn't look like a web link."
            case .notACalendar: return "That link opens a web page, not a calendar feed. Use the ICS link (it usually ends in .ics)."
            case .http(let code): return "The calendar link was refused (\(code)). It may have expired or been switched off."
            }
        }
    }

    private static var cache: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Earshot/work-calendar.ics")
    }
    private static var fetchedAt = Date.distantPast
    private static var text: String?

    static var isSetUp: Bool { Keychain.calendarLink != nil }

    /// The link as it should be fetched: "webcal://" is the same thing over https, and Outlook's
    /// web-page link has an ICS twin at the same address.
    static func feedURL(for link: String) -> URL? {
        var address = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.lowercased().hasPrefix("webcal://") { address = "https://" + String(address.dropFirst(9)) }
        guard var parts = URLComponents(string: address), parts.scheme == "https" || parts.scheme == "http", parts.host != nil else { return nil }
        if parts.path.lowercased().hasSuffix(".html") { parts.path = String(parts.path.dropLast(5)) + ".ics" }
        return parts.url
    }

    /// Downloads the calendar if the saved copy is more than half an hour old (or `force`).
    /// Throws only when forced; otherwise a failed refresh just leaves the saved copy in use.
    static func refresh(force: Bool = false) async throws {
        guard let link = Keychain.calendarLink else { return }
        guard force || Date().timeIntervalSince(fetchedAt) > 1800 else { return }
        do {
            guard let url = feedURL(for: link) else { throw FeedError.badLink }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else { throw FeedError.http(code) }
            let body = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            guard body.contains("BEGIN:VCALENDAR") else { throw FeedError.notACalendar }
            text = body
            fetchedAt = Date()
            try? data.write(to: cache, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Log.add("Work calendar refreshed: \(ICS.count(in: body)) meetings")
        } catch {
            Log.add("Work calendar couldn't be refreshed: \(error.localizedDescription)")
            if force { throw error }
        }
    }

    private static func saved() -> String? {
        if text == nil { text = try? String(contentsOf: cache, encoding: .utf8) }
        return text
    }

    static func forget() {
        text = nil
        fetchedAt = .distantPast
        try? FileManager.default.removeItem(at: cache)
    }

    static func events(from start: Date, to end: Date) -> [FeedEvent] {
        guard isSetUp, let saved = saved() else { return [] }
        return ICS.events(in: saved, from: start, to: end)
    }

    /// Meetings overlapping the given time (with a few minutes' slack), as lines of text for the AI.
    static func lines(from start: Date, to end: Date) -> [String] {
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        return events(from: start.addingTimeInterval(-600), to: end.addingTimeInterval(600)).prefix(6).map { event in
            var line = "\(clock.string(from: event.start))–\(clock.string(from: event.end)) \(event.title.isEmpty ? "Untitled" : event.title) [work calendar]"
            if !event.location.isEmpty { line += " @ \(event.location)" }
            if !event.people.isEmpty { line += " (invited: \(event.people.prefix(15).joined(separator: ", ")))" }
            if !event.details.isEmpty { line += " — invitation says: \(event.details)" }
            return line
        }
    }

    /// One line confirming what the link gives, for Settings.
    static func summary() -> String {
        guard let saved = saved() else { return "Nothing downloaded yet." }
        let total = ICS.count(in: saved)
        let upcoming = ICS.events(in: saved, from: Date(), to: Date().addingTimeInterval(7 * 86_400))
        guard let next = upcoming.first else { return "Connected: \(total) meetings in the feed, none in the next week." }
        let detail = next.people.isEmpty ? "" : " (\(next.people.count) people listed)"
        return "Connected: \(upcoming.count) meetings in the next week. Next: \(next.start.formatted(date: .abbreviated, time: .shortened)) \(next.title)\(detail)."
    }
}
