import Foundation

/// A meeting read from a published calendar feed.
struct FeedEvent: Equatable {
    var title: String
    var start: Date
    var end: Date
    var location = ""
    var details = ""
    var people: [String] = []
}

/// Reads the iCalendar (.ics) format that Outlook, Google Calendar and others publish, including
/// repeating meetings. Only what's needed to say "what was in the calendar at this time".
enum ICS {
    /// Meetings in the feed that overlap the given period. All-day entries and cancelled meetings are left out.
    static func events(in text: String, from: Date, to: Date) -> [FeedEvent] {
        let parsed = parse(text)
        // A changed instance of a repeating meeting replaces the regular one at that time.
        var overridden: [String: [Date]] = [:]
        for event in parsed {
            if let original = event.recurrenceID { overridden[event.uid, default: []].append(original) }
        }

        var found: [FeedEvent] = []
        for event in parsed where !event.allDay {
            guard let start = event.start else { continue }
            let length = max(event.length, 60)
            let starts: [Date]
            if event.rule.isEmpty || event.recurrenceID != nil {
                starts = [start]
            } else {
                let skip = event.exclusions + (overridden[event.uid] ?? [])
                starts = occurrences(start: start, rule: event.rule, zone: event.zone, zones: event.zones,
                                     from: from.addingTimeInterval(-length), to: to)
                    .filter { candidate in !skip.contains { abs($0.timeIntervalSince(candidate)) < 1 } }
            }
            for begin in starts where begin < to && begin.addingTimeInterval(length) > from && !event.cancelled {
                found.append(FeedEvent(title: event.title, start: begin, end: begin.addingTimeInterval(length),
                                       location: event.location, details: event.details, people: event.people))
            }
        }
        return found.sorted { $0.start < $1.start }
    }

    /// How many meetings the feed holds (repeating ones counted once). Used to confirm a link works.
    static func count(in text: String) -> Int { parse(text).filter { !$0.cancelled && $0.recurrenceID == nil }.count }

    // MARK: - Reading the file

    private struct Entry {
        var uid = ""
        var title = ""
        var location = ""
        var details = ""
        var people: [String] = []
        var start: Date?
        var end: Date?
        var duration: TimeInterval?
        var allDay = false
        var cancelled = false
        var rule: [String: String] = [:]
        var exclusions: [Date] = []
        var recurrenceID: Date?
        var zone = TimeZone.current
        var zones: [String: TimeZone] = [:]

        var length: TimeInterval {
            if let start, let end, end > start { return end.timeIntervalSince(start) }
            return duration ?? 3600
        }
    }

    private struct Line {
        var name: String
        var parameters: [String: String]
        var value: String
    }

    private static func parse(_ text: String) -> [Entry] {
        // Long lines are wrapped onto following lines that start with a space or tab.
        let unfolded = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "")
        let lines = unfolded.split(separator: "\n").compactMap { line(String($0)) }

        // Time zones the file defines itself (Outlook names them its own way).
        var zones: [String: TimeZone] = [:]
        var zoneName: String?
        var inStandard = false
        for line in lines {
            switch (line.name, line.value) {
            case ("BEGIN", "VTIMEZONE"): zoneName = ""
            case ("END", "VTIMEZONE"): zoneName = nil
            case ("BEGIN", "STANDARD"): inStandard = true
            case ("END", "STANDARD"): inStandard = false
            case ("TZID", _) where zoneName != nil: zoneName = line.value
            case ("TZOFFSETTO", _) where inStandard:
                if let name = zoneName, !name.isEmpty, let offset = offset(line.value) { zones[name] = TimeZone(secondsFromGMT: offset) }
            default: break
            }
        }

        var entries: [Entry] = []
        var current: Entry?
        var nested = 0
        for line in lines {
            if line.name == "BEGIN" {
                if line.value == "VEVENT" {
                    current = Entry()
                    current?.zones = zones
                } else if current != nil {
                    nested += 1  // an alarm inside the event
                }
                continue
            }
            if line.name == "END" {
                if line.value == "VEVENT", let finished = current {
                    entries.append(finished)
                    current = nil
                    nested = 0
                } else if nested > 0 {
                    nested -= 1
                }
                continue
            }
            guard current != nil, nested == 0 else { continue }
            switch line.name {
            case "UID": current?.uid = line.value
            case "SUMMARY": current?.title = unescape(line.value)
            case "LOCATION": current?.location = unescape(line.value)
            case "DESCRIPTION": current?.details = tidy(unescape(line.value))
            case "STATUS": current?.cancelled = line.value.uppercased() == "CANCELLED"
            case "ATTENDEE", "ORGANIZER":
                if let name = line.parameters["CN"], !name.isEmpty, !name.contains("@"),
                   current?.people.contains(name) == false {
                    current?.people.append(name)
                }
            case "DTSTART":
                if let moment = moment(line, zones: zones) {
                    current?.start = moment.date
                    current?.allDay = moment.allDay
                    current?.zone = moment.zone
                }
            case "DTEND": current?.end = moment(line, zones: zones)?.date
            case "DURATION": current?.duration = duration(line.value)
            case "RECURRENCE-ID": current?.recurrenceID = moment(line, zones: zones)?.date
            case "EXDATE":
                for part in line.value.split(separator: ",") {
                    let single = Line(name: line.name, parameters: line.parameters, value: String(part))
                    if let date = moment(single, zones: zones)?.date { current?.exclusions.append(date) }
                }
            case "RRULE":
                for part in line.value.split(separator: ";") {
                    let pair = part.split(separator: "=", maxSplits: 1)
                    if pair.count == 2 { current?.rule[String(pair[0]).uppercased()] = String(pair[1]) }
                }
            default: break
            }
        }
        return entries
    }

    /// Splits `NAME;PARAM=VALUE;PARAM="quoted: value":content`.
    private static func line(_ raw: String) -> Line? {
        var quoted = false
        var colon: String.Index?
        for index in raw.indices {
            let character = raw[index]
            if character == "\"" { quoted.toggle() }
            if character == ":" && !quoted {
                colon = index
                break
            }
        }
        guard let colon else { return nil }
        var parts: [String] = []
        var piece = ""
        quoted = false
        for character in raw[..<colon] {
            if character == "\"" {
                quoted.toggle()
            } else if character == ";" && !quoted {
                parts.append(piece)
                piece = ""
            } else {
                piece.append(character)
            }
        }
        parts.append(piece)
        var parameters: [String: String] = [:]
        for part in parts.dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { parameters[String(pair[0]).uppercased()] = String(pair[1]) }
        }
        return Line(name: parts[0].uppercased(), parameters: parameters,
                    value: String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
    }

    private static func unescape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// Keeps the part of a meeting description a person wrote: drops the video-call joining
    /// boilerplate that follows a row of underscores, and keeps it short.
    private static func tidy(_ details: String) -> String {
        var text = details
        if let rule = text.range(of: "____") { text = String(text[..<rule.lowerBound]) }
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return String(lines.joined(separator: " ").prefix(400))
    }

    // MARK: - Dates and time zones

    /// The names Outlook uses for common time zones.
    private static let windowsZones: [String: String] = [
        "E. Australia Standard Time": "Australia/Brisbane", "AUS Eastern Standard Time": "Australia/Sydney",
        "W. Australia Standard Time": "Australia/Perth", "Cen. Australia Standard Time": "Australia/Adelaide",
        "AUS Central Standard Time": "Australia/Darwin", "Tasmania Standard Time": "Australia/Hobart",
        "New Zealand Standard Time": "Pacific/Auckland", "Singapore Standard Time": "Asia/Singapore",
        "China Standard Time": "Asia/Shanghai", "Tokyo Standard Time": "Asia/Tokyo", "India Standard Time": "Asia/Kolkata",
        "GMT Standard Time": "Europe/London", "W. Europe Standard Time": "Europe/Berlin",
        "Romance Standard Time": "Europe/Paris", "Central Europe Standard Time": "Europe/Budapest",
        "South Africa Standard Time": "Africa/Johannesburg", "Eastern Standard Time": "America/New_York",
        "Central Standard Time": "America/Chicago", "Mountain Standard Time": "America/Denver",
        "Pacific Standard Time": "America/Los_Angeles", "Canada Central Standard Time": "America/Regina",
        "Pacific SA Standard Time": "America/Santiago", "SA Pacific Standard Time": "America/Bogota",
        "E. South America Standard Time": "America/Sao_Paulo", "UTC": "UTC",
    ]

    private static func zone(named name: String, zones: [String: TimeZone]) -> TimeZone {
        if let known = TimeZone(identifier: name) { return known }
        if let mapped = windowsZones[name], let known = TimeZone(identifier: mapped) { return known }
        return zones[name] ?? .current
    }

    /// "+1000" or "-0330" as seconds.
    private static func offset(_ value: String) -> Int? {
        let digits = value.filter(\.isNumber)
        guard digits.count >= 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.dropFirst(2).prefix(2)) else { return nil }
        return (value.hasPrefix("-") ? -1 : 1) * (hours * 3600 + minutes * 60)
    }

    private static func moment(_ line: Line, zones: [String: TimeZone]) -> (date: Date, allDay: Bool, zone: TimeZone)? {
        let value = line.value
        let digits = value.filter(\.isNumber)
        guard digits.count >= 8 else { return nil }
        let utc = value.hasSuffix("Z")
        let zone = utc ? TimeZone(identifier: "UTC")! : line.parameters["TZID"].map { self.zone(named: $0, zones: zones) } ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var parts = DateComponents()
        parts.year = Int(digits.prefix(4))
        parts.month = Int(digits.dropFirst(4).prefix(2))
        parts.day = Int(digits.dropFirst(6).prefix(2))
        let allDay = digits.count < 14
        if !allDay {
            parts.hour = Int(digits.dropFirst(8).prefix(2))
            parts.minute = Int(digits.dropFirst(10).prefix(2))
            parts.second = Int(digits.dropFirst(12).prefix(2))
        }
        guard let date = calendar.date(from: parts) else { return nil }
        return (date, allDay, zone)
    }

    /// "PT1H30M" or "P1D" as seconds.
    private static func duration(_ value: String) -> TimeInterval? {
        var total = 0.0
        var number = ""
        var inTime = false
        for character in value.uppercased() {
            if character.isNumber {
                number.append(character)
                continue
            }
            let amount = Double(number) ?? 0
            number = ""
            switch character {
            case "T": inTime = true
            case "W": total += amount * 604_800
            case "D": total += amount * 86_400
            case "H": total += amount * 3600
            case "M" where inTime: total += amount * 60
            case "S": total += amount
            default: break
            }
        }
        return total > 0 ? total : nil
    }

    // MARK: - Repeating meetings

    private static let weekdays = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]

    /// Start times of a repeating meeting that fall between `from` and `to`.
    private static func occurrences(start: Date, rule: [String: String], zone: TimeZone, zones: [String: TimeZone],
                                    from: Date, to: Date) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = weekdays[rule["WKST"] ?? "MO"] ?? 2
        let interval = max(Int(rule["INTERVAL"] ?? "1") ?? 1, 1)
        let limit = Int(rule["COUNT"] ?? "")
        var until = to
        if let text = rule["UNTIL"], let end = moment(Line(name: "UNTIL", parameters: [:], value: text), zones: zones) {
            // A date with no time means "up to the end of that day".
            until = min(to, end.allDay ? end.date.addingTimeInterval(86_399) : end.date)
        }
        // BYDAY entries such as "MO" or "2TU" (second Tuesday) or "-1FR" (last Friday).
        let days: [(ordinal: Int?, weekday: Int)] = (rule["BYDAY"] ?? "").split(separator: ",").compactMap { entry in
            guard let weekday = weekdays[String(entry.suffix(2)).uppercased()] else { return nil }
            return (Int(entry.dropLast(2)), weekday)
        }
        let position = Int(rule["BYSETPOS"] ?? "")
        let startDay = calendar.startOfDay(for: start)

        /// The meeting's usual time of day, on the day `target` falls on.
        func sameTime(on target: Date) -> Date? {
            let gap = calendar.dateComponents([.day], from: startDay, to: calendar.startOfDay(for: target)).day ?? 0
            return calendar.date(byAdding: .day, value: gap, to: start)
        }

        func candidates(step: Int) -> [Date]? {
            switch rule["FREQ"]?.uppercased() {
            case "DAILY":
                guard let date = calendar.date(byAdding: .day, value: step * interval, to: start) else { return nil }
                if !days.isEmpty, !days.contains(where: { $0.weekday == calendar.component(.weekday, from: date) }) { return [] }
                return [date]
            case "WEEKLY":
                guard let week = calendar.dateInterval(of: .weekOfYear, for: start)?.start,
                      let base = calendar.date(byAdding: .day, value: step * interval * 7, to: week) else { return nil }
                let wanted = days.isEmpty ? [calendar.component(.weekday, from: start)] : days.map(\.weekday)
                return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: base) }
                    .filter { wanted.contains(calendar.component(.weekday, from: $0)) }
                    .compactMap(sameTime(on:))
            case "MONTHLY":
                guard let anchor = calendar.date(from: calendar.dateComponents([.year, .month], from: start)),
                      let month = calendar.date(byAdding: .month, value: step * interval, to: anchor),
                      let length = calendar.range(of: .day, in: .month, for: month)?.count else { return nil }
                let all = (0..<length).compactMap { calendar.date(byAdding: .day, value: $0, to: month) }
                var chosen: [Date]
                if !days.isEmpty {
                    chosen = []
                    for day in days {
                        let matches = all.filter { calendar.component(.weekday, from: $0) == day.weekday }
                        if let ordinal = day.ordinal, ordinal != 0 {
                            let index = ordinal > 0 ? ordinal - 1 : matches.count + ordinal
                            if matches.indices.contains(index) { chosen.append(matches[index]) }
                        } else {
                            chosen.append(contentsOf: matches)
                        }
                    }
                    chosen.sort()
                } else {
                    let dayOfMonth = Int(rule["BYMONTHDAY"] ?? "") ?? calendar.component(.day, from: start)
                    chosen = all.indices.contains(dayOfMonth - 1) ? [all[dayOfMonth - 1]] : []
                }
                if let position, position != 0 {
                    let index = position > 0 ? position - 1 : chosen.count + position
                    chosen = chosen.indices.contains(index) ? [chosen[index]] : []
                }
                return chosen.compactMap(sameTime(on:))
            case "YEARLY":
                return calendar.date(byAdding: .year, value: step * interval, to: start).map { [$0] }
            default:
                return nil
            }
        }

        var result: [Date] = []
        var produced = 0
        for step in 0..<20_000 {
            guard let dates = candidates(step: step) else { break }
            var passedEnd = false
            for date in dates.sorted() where date >= start {
                if date > until || (limit.map { produced >= $0 } ?? false) {
                    passedEnd = true
                    break
                }
                produced += 1
                if date >= from { result.append(date) }
            }
            if passedEnd { break }
            // Nothing in this step can be earlier than the step's own start, so stop once past the window.
            if dates.isEmpty, let probe = calendar.date(byAdding: .day, value: step * interval, to: start), probe > until { break }
        }
        return result
    }
}
