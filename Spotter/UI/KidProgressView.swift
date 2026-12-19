import SwiftUI
import UIKit

// The grown-ups' view of one kid: pocket money, today's quests, activity this week, and ways to
// encourage them (a message, or a challenge worth bonus points).

struct KidProgressView: View {
    var member: FamilyMember
    @EnvironmentObject private var store: AppStore
    @State private var settingChallenge = false
    @State private var message = ""
    @State private var note: String?
    @State private var working = false

    private var summary: KidSummary? { store.family?.kids?[member.id] }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let summary {
                    header(summary)
                    encourage(summary)
                    money(summary)
                    quests(summary)
                    activity(summary)
                    challenges
                    badges(summary)
                } else {
                    Card {
                        Label("Nothing from \(member.name)'s phone yet", systemImage: "hourglass").font(.headline)
                        Text("Their quests and pocket money appear here once \(member.name) has the latest version of Spotter and opens it.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    challenges
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(member.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { KeyboardDoneButton() }
        .refreshable { await store.syncFamily() }
        .sheet(isPresented: $settingChallenge) {
            ChallengeSheet(member: member, summary: summary).environmentObject(store)
        }
    }

    // MARK: Header

    private func header(_ summary: KidSummary) -> some View {
        let isToday = summary.day == FamilyClient.dayKey()
        return Card {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.purple.opacity(0.18), lineWidth: 8)
                    Circle().trim(from: 0, to: isToday ? min(Double(summary.pointsToday) / Double(KidGame.maxPerDay), 1) : 0)
                        .stroke(Color.purple, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(member.avatar).font(.system(size: 38))
                }
                .frame(width: 80, height: 80)
                VStack(alignment: .leading, spacing: 3) {
                    Text(isToday ? "\(summary.pointsToday) points today" : "No points yet today").font(.title3.bold())
                    Text("Level \(summary.level) · \(summary.totalPoints.formatted()) points all time")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if summary.streak > 0 {
                        Label("\(summary.streak)-day streak", systemImage: "flame.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: summary.hasWatch ? "applewatch" : "iphone")
                Text(summary.hasWatch ? "Apple Watch is counting active minutes" : "No Watch data today: steps come from the iPhone")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(updatedText(summary))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func updatedText(_ summary: KidSummary) -> String {
        guard let at = summary.updatedAt else { return "" }
        let when = Date(timeIntervalSince1970: at / 1000)
        let ago = when.formatted(.relative(presentation: .named))
        return "Updated \(ago). It refreshes each time \(member.name) opens Spotter."
    }

    // MARK: Encourage

    /// Messages that fit how the day is going, most useful first.
    private func suggestions(_ summary: KidSummary) -> [(emoji: String, text: String)] {
        var out: [(emoji: String, text: String)] = []
        let isToday = summary.day == FamilyClient.dayKey()
        if isToday {
            if let active = summary.quests.first(where: { $0.id == "active" }), summary.hasWatch, !active.done, summary.goals.activeMinutes > 0 {
                let left = max(Int((Double(summary.goals.activeMinutes) * (1 - active.progress)).rounded(.up)), 1)
                out.append(("🏃", "Only \(left) active minutes to go. You've got this!"))
            }
            if let steps = summary.quests.first(where: { $0.id == "steps" }), !steps.done, steps.progress >= 0.5 {
                out.append(("👟", "You're over halfway to your steps. Want to go for a walk with me?"))
            }
            let finished = summary.quests.filter(\.done)
            if finished.count == summary.quests.count, !finished.isEmpty {
                out.append(("🏆", "A perfect day! I'm so proud of you."))
            } else if let best = finished.first(where: { $0.id == "active" || $0.id == "steps" }) {
                out.append(("💪", "\(best.title) done already. Awesome effort!"))
            }
        }
        if summary.streak >= 3 { out.append(("🔥", "\(summary.streak) days in a row. Keep that streak alive!")) }
        out.append(("⭐️", "I love how hard you're trying. Great job!"))
        out.append(("🚲", "Want to play outside together this arvo?"))
        return Array(out.prefix(4))
    }

    private func encourage(_ summary: KidSummary) -> some View {
        Card {
            Label("Encourage \(member.name)", systemImage: "hands.clap.fill")
                .font(.headline)
                .labelStyle(TintedIconLabel(color: .orange))
            let ideas = suggestions(summary)
            ForEach(Array(ideas.enumerated()), id: \.offset) { _, idea in
                Button {
                    send(emoji: idea.emoji, text: idea.text)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Text(idea.emoji)
                        Text(idea.text).font(.subheadline).multilineTextAlignment(.leading).foregroundStyle(Color.primary)
                        Spacer(minLength: 0)
                        Image(systemName: "paperplane.fill").font(.footnote).foregroundStyle(.orange)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(working)
            }
            HStack(spacing: 8) {
                TextField("Or write your own", text: $message, axis: .vertical).lineLimit(1...3)
                Button {
                    send(emoji: "💬", text: message.trimmingCharacters(in: .whitespacesAndNewlines))
                } label: {
                    Image(systemName: "paperplane.circle.fill").font(.title2)
                }
                .disabled(working || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button {
                settingChallenge = true
            } label: {
                Label("Set a challenge for bonus points", systemImage: "target")
            }
            .buttonStyle(BigButtonStyle())
            if let note {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            Text("Messages arrive as a notification on \(member.name)'s phone and Watch.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func send(emoji: String, text: String) {
        guard !text.isEmpty else { return }
        working = true
        hideKeyboard()
        Task {
            defer { working = false }
            do {
                try await FamilyClient().cheer(to: member.id, emoji: emoji, text: String(text.prefix(120)))
                note = "Sent to \(member.name) \(emoji)"
                message = ""
                await store.syncFamily()
            } catch {
                note = error.localizedDescription
            }
        }
    }

    // MARK: Pocket money

    private func money(_ summary: KidSummary) -> some View {
        Card {
            Text("POCKET MONEY THIS WEEK").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "$%.2f", summary.weekDollars)).font(.system(size: 40, weight: .bold, design: .rounded))
                Text("earned so far").font(.subheadline).foregroundStyle(.secondary)
            }
            ProgressView(value: min(summary.weekDollars, max(summary.capDollars, 0.01)), total: max(summary.capDollars, 0.01)).tint(.purple)
            Text(String(format: "%d points · 100 points = $%.0f · most in a week $%.0f", summary.weekPoints, summary.dollarsPer100, summary.capDollars))
                .font(.caption)
                .foregroundStyle(.secondary)
            if !summary.weekDays.isEmpty {
                DayBars(values: summary.weekDays.map(Double.init), goal: Double(KidGame.maxPerDay), colour: .purple,
                        labels: ["M", "T", "W", "T", "F", "S", "S"], slots: 7)
                Text("Points each day. \(KidGame.maxPerDay) is every quest done.").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last week").font(.subheadline.weight(.medium))
                    Text("\(summary.lastWeekPoints) points").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(format: "$%.2f", summary.lastWeekDollars)).font(.headline.monospacedDigit())
                if summary.lastWeekPaid {
                    Label("Paid", systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.green)
                } else if summary.lastWeekPoints > 0 {
                    Button("Mark paid") { markPaid(summary) }
                        .buttonStyle(.bordered)
                        .disabled(working)
                }
            }
            Text("Pay in Spriggy, then tap Mark paid. \(member.name) gets a notification and it shows on their Rewards tab. The reward rules are set on \(member.name)'s phone, behind the grown-ups' PIN.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func markPaid(_ summary: KidSummary) {
        working = true
        Task {
            defer { working = false }
            do {
                try await FamilyClient().markPaid(kid: member.id, weekStart: summary.lastWeekStart, points: summary.lastWeekPoints,
                                                  amount: summary.lastWeekDollars)
                await store.syncFamily()
            } catch {
                note = error.localizedDescription
            }
        }
    }

    // MARK: Quests

    private func quests(_ summary: KidSummary) -> some View {
        let isToday = summary.day == FamilyClient.dayKey()
        return Card {
            HStack {
                Text(isToday ? "Today's quests" : "Quests on \(dayName(summary.day))").font(.headline)
                Spacer()
                Text("\(summary.quests.filter(\.done).count) of \(summary.quests.count) done")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if !isToday {
                Text("\(member.name) hasn't opened Spotter yet today.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(summary.quests) { quest in
                HStack(spacing: 10) {
                    Text(quest.emoji)
                        .font(.title3)
                        .frame(width: 38, height: 38)
                        .background((quest.done ? Color.green : Color.purple).opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(quest.title).font(.subheadline.weight(.medium))
                            Spacer()
                            Text(quest.done ? "+\(quest.points) ✓" : "\(quest.earned)/\(quest.points)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(quest.done ? Color.green : Color.secondary)
                        }
                        Text(quest.detail).font(.caption).foregroundStyle(.secondary)
                        ProgressView(value: min(max(quest.progress, 0), 1)).tint(quest.done ? .green : .purple)
                    }
                }
            }
            if summary.bonusToday > 0, isToday {
                Label("Plus \(summary.bonusToday) bonus point\(summary.bonusToday == 1 ? "" : "s") from challenges", systemImage: "star.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
    }

    private func dayName(_ key: String) -> String {
        FamilyClient.date(fromKey: key)?.formatted(.dateTime.weekday(.wide)) ?? key
    }

    // MARK: Activity

    private func activity(_ summary: KidSummary) -> some View {
        let calendar = Calendar.current
        let days: [(label: String, day: FamilyDay?)] = (0..<7).reversed().map { back in
            let date = calendar.date(byAdding: .day, value: -back, to: Date()) ?? Date()
            return (date.formatted(.dateTime.weekday(.narrow)), store.family?.days[member.id]?[FamilyClient.dayKey(date)])
        }
        let minutes = days.map { Double($0.day?.activeMinutes ?? 0) }
        let steps = days.map { Double($0.day?.steps ?? 0) }
        let labels = days.map { $0.label }
        let activeGoal = Double(max(summary.goals.activeMinutes, 1))
        let stepsGoal = Double(max(summary.goals.steps, 1))
        let activeHits = minutes.filter { $0 >= activeGoal }.count
        let stepHits = steps.filter { $0 >= stepsGoal }.count
        return Card {
            Text("Activity, last 7 days").font(.headline)
            HStack {
                Label("Active minutes", systemImage: "figure.run").font(.subheadline.weight(.medium))
                Spacer()
                Text("Goal \(summary.goals.activeMinutes) · hit on \(activeHits) of 7 days").font(.caption).foregroundStyle(.secondary)
            }
            DayBars(values: minutes, goal: activeGoal, colour: .green, labels: labels, slots: 7)
            HStack {
                Label("Steps", systemImage: "shoeprints.fill").font(.subheadline.weight(.medium))
                Spacer()
                Text("Goal \(summary.goals.steps.formatted()) · hit on \(stepHits) of 7 days").font(.caption).foregroundStyle(.secondary)
            }
            DayBars(values: steps, goal: stepsGoal, colour: .blue, labels: labels, slots: 7)
            if let sleep = summary.sleepHours, summary.day == FamilyClient.dayKey() {
                Divider()
                HStack {
                    Label("Sleep last night", systemImage: "bed.double.fill").font(.subheadline.weight(.medium))
                    Spacer()
                    Text(String(format: "%.1f h (goal %.1f)", sleep, summary.goals.sleepHours))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(sleep >= summary.goals.sleepHours ? Color.green : Color.secondary)
                }
            }
            if !summary.hasWatch {
                Text("Active minutes need the Apple Watch. Until it's worn through the day, \(member.name) ticks that quest by hand.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Challenges

    @ViewBuilder
    private var challenges: some View {
        let mine = (store.family?.challenges ?? []).filter { $0.to == member.id }.sorted { $0.createdAt > $1.createdAt }.prefix(8)
        let today = FamilyClient.dayKey()
        VStack(spacing: 8) {
            SectionTitle("Challenges")
            if mine.isEmpty {
                Card {
                    Text("Set \(member.name) a challenge for today, like a steps target or a bike ride, worth a few bonus points.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Set a challenge") { settingChallenge = true }
                }
            }
            ForEach(Array(mine)) { challenge in
                HStack(spacing: 10) {
                    Text(challenge.emoji).font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(challenge.title).font(.subheadline.weight(.medium))
                        Text("\(challenge.day == today ? "Today" : dayName(challenge.day)) · +\(challenge.bonus) bonus")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if challenge.doneAt != nil {
                        Label("Done", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
                    } else if challenge.day == today {
                        Text("In play").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                        Button {
                            remove(challenge)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove challenge")
                    } else {
                        Text("Missed").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private func remove(_ challenge: FamilyChallenge) {
        Task {
            try? await FamilyClient().removeChallenge(challenge.id)
            await store.syncFamily()
        }
    }

    // MARK: Badges

    private func badges(_ summary: KidSummary) -> some View {
        let earned = summary.badges.filter(\.earned)
        return Card {
            Text("Badges · \(earned.count) of \(summary.badges.count)").font(.headline)
            if earned.isEmpty {
                Text("None yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(earned) { badge in
                        VStack(spacing: 2) {
                            Text(badge.emoji).font(.title2)
                            Text(badge.title).font(.caption).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .padding(6)
                        .background(Color.yellow.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            Text("\(summary.stickers) mystery sticker\(summary.stickers == 1 ? "" : "s") collected. One unlocks each day \(member.name) finishes three quests.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// A small bar chart, one bar a day, with a line at the goal.
struct DayBars: View {
    var values: [Double]
    var goal: Double
    var colour: Color
    var labels: [String]
    /// How many days wide the chart is; days without a value yet are left empty.
    var slots: Int

    var body: some View {
        let top = max((values.max() ?? 0), goal, 1) * 1.1
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<slots, id: \.self) { index in
                let value = index < values.count ? values[index] : nil
                VStack(spacing: 3) {
                    Text(value.map { short($0) } ?? "")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill((value ?? 0) >= goal ? colour : colour.opacity(0.4))
                        .frame(height: max(CGFloat((value ?? 0) / top) * 64, value == nil ? 0 : 2))
                    Text(index < labels.count ? labels[index] : "").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 100, alignment: .bottom)
        .overlay(alignment: .bottom) {
            // The goal line sits above the day labels.
            Rectangle()
                .fill(colour.opacity(0.55))
                .frame(height: 1)
                .offset(y: -(16 + CGFloat(goal / top) * 64))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chart. Goal \(short(goal)). Latest \(short(values.last ?? 0)).")
    }

    private func short(_ value: Double) -> String {
        value >= 1000 ? String(format: "%.1fk", value / 1000) : String(Int(value.rounded()))
    }
}

/// Where a grown-up sets a kid a challenge for today.
struct ChallengeSheet: View {
    var member: FamilyMember
    var summary: KidSummary?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var custom = ""
    @State private var emoji = "🎯"
    @State private var bonus = 2
    @State private var working = false
    @State private var errorText: String?

    private struct Idea: Identifiable {
        var id: String { title }
        var emoji: String
        var title: String
        var kind: String
        var target: Int
        var bonus: Int
        var detail: String
    }

    private var ideas: [Idea] {
        let goals = summary?.goals ?? KidGoals(steps: 10_000, activeMinutes: 60, sleepHours: 9.5, water: 5)
        var out: [Idea] = []
        if summary?.hasWatch ?? false {
            out.append(Idea(emoji: "🏃", title: "\(goals.activeMinutes) active minutes today", kind: "active", target: goals.activeMinutes, bonus: 2,
                            detail: "Counted by the Apple Watch"))
            let stretch = goals.activeMinutes + 30
            out.append(Idea(emoji: "⚡️", title: "Super mover: \(stretch) active minutes", kind: "active", target: stretch, bonus: 3,
                            detail: "Half an hour past the daily goal"))
        }
        out.append(Idea(emoji: "👟", title: "\(goals.steps.formatted()) steps today", kind: "steps", target: goals.steps, bonus: 2,
                        detail: "Counted automatically"))
        let more = Int((Double(goals.steps) * 1.25 / 500).rounded()) * 500
        out.append(Idea(emoji: "🚀", title: "Rocket legs: \(more.formatted()) steps", kind: "steps", target: more, bonus: 3,
                        detail: "A quarter more than the daily goal"))
        out.append(Idea(emoji: "⭐️", title: "Score 15 quest points today", kind: "points", target: 15, bonus: 3,
                        detail: "Needs most quests finished"))
        return out
    }

    private let emojis = ["🎯", "🚲", "⚽️", "🏊", "🛹", "🐕", "🧹", "📚", "🥦", "🛏️"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Card {
                        Text("A challenge is for today only. When \(member.name) does it they get confetti and bonus points, and you get a notification.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 8) {
                        SectionTitle("Measured automatically")
                        ForEach(ideas) { idea in
                            Button {
                                Task { await send(title: idea.title, emoji: idea.emoji, kind: idea.kind, target: idea.target, bonus: idea.bonus) }
                            } label: {
                                HStack(spacing: 10) {
                                    Text(idea.emoji).font(.title2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(idea.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                                        Text(idea.detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Text("+\(idea.bonus)").font(.subheadline.weight(.bold)).foregroundStyle(.orange)
                                }
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(working)
                        }
                    }
                    Card {
                        Text("Or make up your own").font(.headline)
                        TextField("e.g. Ride your bike to the park", text: $custom, axis: .vertical).lineLimit(1...2)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(emojis, id: \.self) { choice in
                                    Button {
                                        emoji = choice
                                    } label: {
                                        Text(choice)
                                            .font(.title3)
                                            .frame(width: 40, height: 40)
                                            .background(emoji == choice ? Color.orange.opacity(0.3) : Color(.tertiarySystemFill), in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Stepper("Worth \(bonus) bonus point\(bonus == 1 ? "" : "s")", value: $bonus, in: 1...5)
                        Text("\(member.name) ticks this one off themselves when it's done.").font(.caption).foregroundStyle(.secondary)
                        Button {
                            Task { await send(title: custom.trimmingCharacters(in: .whitespacesAndNewlines), emoji: emoji, kind: "custom", target: 0, bonus: bonus) }
                        } label: {
                            if working { ProgressView().tint(.white) } else { Text("Send challenge") }
                        }
                        .buttonStyle(BigButtonStyle())
                        .disabled(working || custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
                    }
                    Text("Bonus points count towards pocket money, up to the weekly cap. Up to three challenges a day.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Challenge \(member.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func send(title: String, emoji: String, kind: String, target: Int, bonus: Int) async {
        guard !title.isEmpty else { return }
        working = true
        errorText = nil
        defer { working = false }
        hideKeyboard()
        do {
            try await FamilyClient().challenge(to: member.id, title: String(title.prefix(60)), emoji: emoji, kind: kind, target: target, bonus: bonus)
            await store.syncFamily()
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
