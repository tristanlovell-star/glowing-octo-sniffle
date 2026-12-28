import Foundation

// What the family server says about the screen time coach. Group totals, counts and requests only.

struct ScreenRequestInfo: Codable, Identifiable, Hashable {
    struct Check: Codable, Hashable {
        var result: String
        var reason: String?
    }

    var id: String
    var at: Double
    /// more, activity, photo, sort or grownup.
    var type: String
    var minutes: Int?
    var note: String?
    var activity: String?
    var hasPhoto: Bool?
    var auto: Bool?
    /// waiting, approved, declined or reversed.
    var status: String
    var answeredBy: String?
    var check: Check?

    var what: String {
        let said = [activity, note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": ")
        switch type {
        case "more": return "\(minutes ?? 15) more minutes" + (said.isEmpty ? "" : " (\(said))")
        case "sort": return "Move an app to Create and learn" + (said.isEmpty ? "" : ": \(said)")
        case "grownup": return "Picked: \(said)"
        default: return said.isEmpty ? "A break activity" : said
        }
    }

    var when: Date { Date(timeIntervalSince1970: at / 1000) }
}

struct ScreenCommand: Codable, Hashable {
    var id: String
    var type: String
    var minutes: Int
}

struct ScreenCredit: Codable, Hashable {
    var id: String
    var points: Int
    var title: String
    var emoji: String
}

struct ScreenGameInfo: Codable, Hashable {
    var pointsToday: Int
    var weekPoints: Int
    var level: Int
    var streak: Int
}

/// The answer to a kid's device reporting in.
struct ScreenReply {
    var settings: ScreenSettings?
    var elsewhere = 0
    var blockedElsewhere = 0.0
    var goalMetElsewhere = false
    var commands: [ScreenCommand] = []
    var requests: [ScreenRequestInfo] = []
    var credits: [ScreenCredit] = []
    var game: ScreenGameInfo?

    init(_ data: Data) {
        let object = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        settings = Self.settings(object["settings"])
        elsewhere = (object["elsewhere"] as? NSNumber)?.intValue ?? 0
        blockedElsewhere = (object["blockedElsewhere"] as? NSNumber)?.doubleValue ?? 0
        goalMetElsewhere = (object["goalMetElsewhere"] as? Bool) ?? false
        commands = Self.part(data, "commands") ?? []
        requests = Self.part(data, "requests") ?? []
        credits = Self.part(data, "credits") ?? []
        game = Self.part(data, "game")
    }

    /// One named piece of a JSON answer, or nil if it's missing or not the expected shape.
    static func part<T: Decodable>(_ data: Data, _ key: String) -> T? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return decode(object[key])
    }

    static func decode<T: Decodable>(_ value: Any?) -> T? {
        guard let value, value is [Any] || value is [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func settings(_ value: Any?) -> ScreenSettings? {
        guard let value = value as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return ScreenSettings.tolerant(from: data, defaults: ScreenSettings())
    }
}

/// One day of a kid's screen use, all their devices added together.
struct ScreenDayTotal: Codable, Hashable, Identifiable {
    var day: String
    var minutes: [String: Int]
    var prompts: Int
    var breaks: Int
    var movies: Int
    var shields: Int
    var lifts: Int
    var requests: Int
    var picks: [String: Int]?

    var id: String { day }
    var passive: Int { ScreenGroup.passive.map { minutes[$0.rawValue] ?? 0 }.reduce(0, +) }
    var learn: Int { minutes[ScreenGroup.learn.rawValue] ?? 0 }
}

struct ScreenDeviceInfo: Codable, Hashable {
    var kind: String
    var day: String
    var blocked: String
    var setUp: Bool
    var at: Double
    var passive: Int
}

/// What a parent sees about one kid.
struct ScreenKidOverview: Identifiable {
    var id: String
    var settings: ScreenSettings?
    var today: ScreenDayTotal?
    var days: [ScreenDayTotal] = []
    var devices: [ScreenDeviceInfo] = []
    var requests: [ScreenRequestInfo] = []

    static func list(_ data: Data) -> [ScreenKidOverview] {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        let kids: [[String: Any]]
        if let many = object["kids"] as? [[String: Any]] { kids = many } else { kids = [object] }
        return kids.compactMap { kid in
            guard let id = kid["id"] as? String else { return nil }
            return ScreenKidOverview(id: id, settings: ScreenReply.settings(kid["settings"]), today: ScreenReply.decode(kid["today"]),
                                     days: ScreenReply.decode(kid["days"]) ?? [], devices: ScreenReply.decode(kid["devices"]) ?? [],
                                     requests: ScreenReply.decode(kid["requests"]) ?? [])
        }
    }

    /// Passive minutes this week against the week before, and what was picked most.
    func week(endingAt today: String) -> (thisWeek: Int, lastWeek: Int, breaks: Int, topPicks: [String]) {
        let end = FamilyClient.date(fromKey: today) ?? Date()
        func key(_ daysBack: Int) -> String {
            FamilyClient.dayKey(Calendar.current.date(byAdding: .day, value: -daysBack, to: end) ?? end)
        }
        // Day keys sort like dates, so plain comparison picks out each week.
        let recent = days.filter { $0.day > key(7) && $0.day <= today }
        let before = days.filter { $0.day > key(14) && $0.day <= key(7) }
        var picks: [String: Int] = [:]
        for day in recent { for (title, count) in day.picks ?? [:] { picks[title, default: 0] += count } }
        let top = picks.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3).map(\.key)
        return (recent.map(\.passive).reduce(0, +), before.map(\.passive).reduce(0, +), recent.map(\.breaks).reduce(0, +), Array(top))
    }
}
