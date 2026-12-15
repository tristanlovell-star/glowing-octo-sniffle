import Foundation
import UIKit
import UserNotifications

// Family sharing: who's in the family, how each person is going today against their own goal,
// cheers, and a weekly quest everyone contributes to. Only activity and encouragement are shared;
// weight, body fat and food detail never leave the phone.

struct FamilyMember: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var role: String
    var avatar: String
    var lastSeen: Double?

    var isKid: Bool { role == "kid" }
}

struct FamilyDay: Codable, Hashable {
    /// How much of their own daily goal they've done, 0–100.
    var score: Int = 0
    var steps: Int = 0
    var activeMinutes: Int = 0
    var points: Int = 0
    var streak: Int = 0
    var headline: String = ""
}

struct FamilyCheer: Codable, Identifiable, Hashable {
    var id: String
    var from: String
    var to: String
    var emoji: String
    var text: String
    var at: Double
}

/// A goal the family set for itself, e.g. "Walk to Grandma's in Townsville", with progress so far.
struct FamilyGoal: Codable, Hashable {
    var id: String
    var title: String
    var km: Double
    var emoji: String
    /// The first day whose steps count, as "2026-12-13".
    var startDay: String
    var steps: Int
    var kmDone: Double
    var completedAt: Double?
    var byMember: [String: Int]
}

struct FamilySnapshot: Codable, Hashable {
    var me: String
    var members: [FamilyMember]
    /// Member id → day ("2026-12-13") → that day's progress.
    var days: [String: [String: FamilyDay]]
    var cheers: [FamilyCheer]
    /// The family's own goal, when one is set; otherwise the weekly walk is used.
    var quest: FamilyGoal?
}

/// Saved on the phone once it has joined.
struct FamilyLink: Codable, Hashable {
    var memberID: String
    var name: String
    var avatar: String
    /// The newest cheer this phone has already shown, so new ones can be announced once.
    var lastCheerSeen: Double = 0
}

struct FamilyUsage: Decodable {
    struct Row: Decodable, Identifiable {
        var id: String
        var name: String
        var role: String
        var requests: Int
        var cost: Double
        var limit: Double
    }
    var month: String
    var members: [Row]
}

enum FamilyError: LocalizedError {
    case notSetUp
    case server(String)
    case offline

    var errorDescription: String? {
        switch self {
        case .notSetUp: return "Family sharing isn't available in this build."
        case .server(let message): return message
        case .offline: return "Couldn't reach the family server. Check your connection and try again."
        }
    }
}

/// Talks to the family server.
struct FamilyClient {
    static func dayKey(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func request(_ method: String, _ path: String, body: [String: Any]? = nil, token: String? = Keychain.familyToken) async throws -> Data {
        guard let base = ServerConfig.url else { throw FamilyError.notSetUp }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 30
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw FamilyError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw FamilyError.offline }
        guard http.statusCode == 200 else {
            let message = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
                .flatMap { $0["error"] as? [String: Any] }?["message"] as? String
            throw FamilyError.server(message ?? "The family server had a problem (\(http.statusCode)).")
        }
        return data
    }

    private struct Joined: Decodable {
        var member: FamilyMember
        var token: String
    }

    /// Joins the family with the shared code. Returns this phone's member record and stores its token.
    func join(code: String, name: String, kid: Bool, avatar: String) async throws -> FamilyMember {
        let data = try await request("POST", "api/join", body: ["code": code, "name": name, "role": kid ? "kid" : "adult", "avatar": avatar], token: nil)
        let joined = try JSONDecoder().decode(Joined.self, from: data)
        Keychain.familyToken = joined.token
        return joined.member
    }

    func leave() async {
        _ = try? await request("DELETE", "api/me")
        Keychain.familyToken = nil
    }

    func post(day: FamilyDay, on date: Date = Date()) async throws {
        _ = try await request("PUT", "api/days/\(Self.dayKey(date))", body: [
            "score": day.score, "steps": day.steps, "activeMinutes": day.activeMinutes,
            "points": day.points, "streak": day.streak, "headline": day.headline,
        ])
    }

    func family() async throws -> FamilySnapshot {
        try JSONDecoder().decode(FamilySnapshot.self, from: try await request("GET", "api/family"))
    }

    func cheer(to member: String, emoji: String, text: String = "") async throws {
        _ = try await request("POST", "api/cheers", body: ["to": member, "emoji": emoji, "text": text])
    }

    /// Changes how this person appears to the family, or registers this phone for notifications.
    func updateMe(name: String? = nil, avatar: String? = nil, pushToken: String? = nil) async throws {
        var body: [String: Any] = [:]
        if let name { body["name"] = name }
        if let avatar { body["avatar"] = avatar }
        if let pushToken { body["pushToken"] = pushToken }
        _ = try await request("PUT", "api/me", body: body)
    }

    func setGoal(title: String, km: Double, emoji: String, startDay: String) async throws {
        _ = try await request("PUT", "api/quest", body: ["title": title, "km": km, "emoji": emoji, "startDay": startDay])
    }

    func clearGoal() async throws {
        _ = try await request("DELETE", "api/quest")
    }

    func usage() async throws -> FamilyUsage {
        try JSONDecoder().decode(FamilyUsage.self, from: try await request("GET", "api/usage"))
    }
}

/// The weekly quest: the whole family's steps added together, as a walk between two places.
enum FamilyQuest {
    struct Leg: Hashable {
        var from: String
        var to: String
        var km: Double
    }

    /// A journey down the east coast, one leg a week, sized to the family.
    static let legs = [
        Leg(from: "Brisbane", to: "Gold Coast", km: 80),
        Leg(from: "Gold Coast", to: "Byron Bay", km: 95),
        Leg(from: "Byron Bay", to: "Coffs Harbour", km: 240),
        Leg(from: "Coffs Harbour", to: "Port Macquarie", km: 160),
        Leg(from: "Port Macquarie", to: "Newcastle", km: 245),
        Leg(from: "Newcastle", to: "Sydney", km: 160),
    ]

    struct Progress: Hashable {
        var title: String
        var steps: Int
        var targetSteps: Int
        var km: Double
        var targetKm: Double
        var contributions: [(name: String, avatar: String, steps: Int)]
        /// True for a goal the family set, false for the automatic weekly walk.
        var isCustom = false
        var emoji = "🗺️"
        var completed = false
        /// E.g. "Started 13 Dec · about 6 weeks to go at this pace".
        var note = ""

        static func == (a: Progress, b: Progress) -> Bool { a.title == b.title && a.steps == b.steps && a.targetSteps == b.targetSteps }
        func hash(into hasher: inout Hasher) { hasher.combine(title); hasher.combine(steps) }
        var fraction: Double { targetSteps > 0 ? min(Double(steps) / Double(targetSteps), 1) : 0 }
    }

    /// This week's quest. The target is about 8,500 steps a day each, so it needs most people moving most days.
    static func progress(_ family: FamilySnapshot, now: Date = Date()) -> Progress {
        if let goal = family.quest { return progress(goal, family: family, now: now) }
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let keys = Set((0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.map { FamilyClient.dayKey($0) })
        let contributions = family.members.map { member -> (name: String, avatar: String, steps: Int) in
            let steps = (family.days[member.id] ?? [:]).filter { keys.contains($0.key) }.map { $0.value.steps }.reduce(0, +)
            return (member.name, member.avatar, steps)
        }
        let total = contributions.map(\.steps).reduce(0, +)
        let target = max(family.members.count, 1) * 8_500 * 7
        // Which leg of the journey this week is, cycling through the list.
        let week = calendar.component(.weekOfYear, from: now)
        let leg = legs[week % legs.count]
        let km = Double(total) / Double(target) * leg.km
        return Progress(title: "Walk from \(leg.from) to \(leg.to) together", steps: total, targetSteps: target,
                        km: min(km, leg.km), targetKm: leg.km,
                        contributions: contributions.sorted { $0.steps > $1.steps })
    }
}

extension FamilyQuest {
    /// Progress on a goal the family set for itself: everyone's steps since it started.
    static func progress(_ goal: FamilyGoal, family: FamilySnapshot, now: Date = Date()) -> Progress {
        let contributions = family.members.map { member -> (name: String, avatar: String, steps: Int) in
            (member.name, member.avatar, goal.byMember[member.id] ?? 0)
        }
        let targetSteps = goal.kmDone > 0 && goal.steps > 0
            ? Int((goal.km / (goal.kmDone / Double(goal.steps))).rounded())
            : Int((goal.km / 0.0007).rounded())
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let start = formatter.date(from: goal.startDay) ?? now
        let days = max(now.timeIntervalSince(start) / 86400, 1)
        var note = "Started \(start.formatted(.dateTime.day().month(.abbreviated)))"
        let completed = goal.completedAt != nil || goal.kmDone >= goal.km
        if completed {
            note += " · finished!"
        } else if goal.kmDone >= 1 {
            let perDay = goal.kmDone / days
            let left = (goal.km - goal.kmDone) / perDay
            note += left < 14 ? " · about \(Int(left.rounded(.up))) days to go at this pace"
                              : " · about \(Int((left / 7).rounded(.up))) weeks to go at this pace"
        }
        return Progress(title: goal.title, steps: goal.steps, targetSteps: targetSteps, km: goal.kmDone, targetKm: goal.km,
                        contributions: contributions.sorted { $0.steps > $1.steps }, isCustom: true, emoji: goal.emoji,
                        completed: completed, note: note)
    }
}

extension AppStore {
    /// Asks to send notifications (first time only) and registers this phone for them, so cheers arrive
    /// even when the app is closed. Only once the phone has joined a family.
    func enablePush() async {
        guard data.familyLink != nil, Keychain.canUseFamilyServer, demoScreen == nil else { return }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
    }

    /// Changes this person's name or picture on the family board.
    func updateFamilyProfile(name: String? = nil, avatar: String? = nil) async {
        guard data.familyLink != nil else { return }
        do {
            try await FamilyClient().updateMe(name: name, avatar: avatar)
            if let name { data.familyLink?.name = name }
            if let avatar { data.familyLink?.avatar = avatar }
            await syncFamily()
        } catch {
            familyError = error.localizedDescription
        }
    }

    /// What this phone tells the family about today. Each person is scored against their own goal,
    /// so a child and an adult can be compared fairly.
    func familyDay() -> FamilyDay {
        if data.mode == .kid {
            let day = kidToday
            let points = KidGame.points(on: Date(), data: data)
            return FamilyDay(score: Int((Double(points) / Double(KidGame.maxPerDay) * 100).rounded()), steps: day.steps,
                             activeMinutes: day.activeMinutes ?? 0, points: points, streak: KidGame.streak(data: data),
                             headline: "\(points) points · \(platesToday.count) plate\(platesToday.count == 1 ? "" : "s") checked")
        }
        let trained = completedSessions.first { Calendar.current.isDateInToday($0.startedAt) }
        let foodLogged = Nutrition.entries(data.food, on: Date()).count
        var parts: [Double] = [min(Double(todaySteps) / 8_000, 1)]
        parts.append(trained != nil ? 1 : min(Double(todayActiveMinutes) / 30, 1))
        if !data.food.isEmpty { parts.append(min(Double(foodLogged) / 3, 1)) }
        let score = Int((parts.reduce(0, +) / Double(parts.count) * 100).rounded())
        var headline = trained.map { "Trained: \($0.dayName)" } ?? "\(todayActiveMinutes) active minutes"
        if foodLogged > 0 { headline += " · \(foodLogged) meal\(foodLogged == 1 ? "" : "s") logged" }
        let week = completedSessions.filter { $0.startedAt >= KidGame.weekStart(Date()) }.count
        return FamilyDay(score: score, steps: todaySteps, activeMinutes: todayActiveMinutes, points: 0, streak: week, headline: headline)
    }

    /// Sends today's progress and fetches everyone else's. Quietly does nothing if this phone hasn't joined.
    func syncFamily() async {
        guard data.familyLink != nil, Keychain.canUseFamilyServer, demoScreen == nil else { return }
        if data.mode == .adult, data.healthEnabled {
            let activity = await HealthKitManager.shared.kidActivity()
            todaySteps = max(todaySteps, activity.steps)
            if let minutes = activity.activeMinutes { todayActiveMinutes = max(todayActiveMinutes, minutes) }
        }
        let client = FamilyClient()
        do {
            try await client.post(day: familyDay())
            let snapshot = try await client.family()
            family = snapshot
            familyError = nil
            // Announce cheers that arrived since last time, once.
            let seen = data.familyLink?.lastCheerSeen ?? 0
            let fresh = snapshot.cheers.filter { $0.to == snapshot.me && $0.at > seen }
            if !fresh.isEmpty {
                newCheers = fresh
                data.familyLink?.lastCheerSeen = fresh.map(\.at).max() ?? seen
            }
        } catch {
            familyError = error.localizedDescription
        }
    }

    func joinFamily(code: String, name: String, avatar: String) async throws {
        let member = try await FamilyClient().join(code: code, name: name, kid: data.mode == .kid, avatar: avatar)
        data.familyLink = FamilyLink(memberID: member.id, name: member.name, avatar: member.avatar, lastCheerSeen: Date().timeIntervalSince1970 * 1000)
        await syncFamily()
        await enablePush()
    }

    func leaveFamily() async {
        await FamilyClient().leave()
        data.familyLink = nil
        family = nil
    }
}
