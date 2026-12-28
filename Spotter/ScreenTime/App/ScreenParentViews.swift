import SwiftUI
import UIKit

// A parent's view of the kids' screen time, on the parent's own phone: today by group, requests to
// answer, unlocking, and every setting. Totals and counts only; app names never leave a kid's device.

@MainActor
final class ScreenParentModel: ObservableObject {
    static let shared = ScreenParentModel()

    @Published var kids: [ScreenKidOverview] = []
    @Published var error: String?
    /// Set when a notification about a request was tapped before the app was ready.
    @Published var wantsFamily = false

    func load() async {
        do {
            kids = try await FamilyClient().screenOverview()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func kid(_ id: String) -> ScreenKidOverview? { kids.first { $0.id == id } }
}

/// The card on the Family screen, one row per kid.
struct ScreenParentCard: View {
    var kids: [FamilyMember]
    @ObservedObject private var model = ScreenParentModel.shared

    var body: some View {
        VStack(spacing: 10) {
            SectionTitle("Screen time")
            ForEach(kids) { kid in
                NavigationLink {
                    ScreenParentView(kid: kid)
                } label: {
                    row(kid, model.kid(kid.id))
                }
                .buttonStyle(.plain)
            }
            if let error = model.error {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
        }
        .task { await model.load() }
    }

    private func row(_ kid: FamilyMember, _ overview: ScreenKidOverview?) -> some View {
        let waiting = overview?.requests.filter { $0.status == "waiting" && $0.type != "grownup" }.count ?? 0
        let today = overview?.today
        let isToday = today?.day == ScreenEngine.dayKey(Date())
        return HStack(spacing: 12) {
            Text(kid.avatar).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(kid.name).font(.subheadline.weight(.semibold))
                if overview?.settings == nil {
                    Text("Not set up yet").font(.caption).foregroundStyle(.secondary)
                } else if let today, isToday {
                    Text("\(today.passive) min of games, videos and scrolling · \(today.learn) learning")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Nothing yet today").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if waiting > 0 {
                Text("\(waiting) waiting").font(.caption.weight(.bold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.orange.opacity(0.2), in: Capsule()).foregroundStyle(.orange)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct ScreenParentView: View {
    var kid: FamilyMember
    @ObservedObject private var model = ScreenParentModel.shared
    @State private var working = false
    @State private var note: String?
    @State private var extra = 15

    var body: some View {
        let overview = model.kid(kid.id)
        Form {
            if let overview, let settings = overview.settings {
                requests(overview)
                today(overview, settings)
                Section {
                    Button("Unlock \(kid.name)'s apps now") { command("lift", 0) }
                    Stepper("Extra time: \(extra) min", value: $extra, in: 5...120, step: 5)
                    Button("Give \(extra) more minutes") { command("extra", extra) }
                } header: {
                    Text("Step in")
                } footer: {
                    Text("Both reach their devices in the background, usually within a minute. If one doesn't, opening Spotter on their device picks it up.")
                }
                Section {
                    Toggle("Coach is on", isOn: Binding(get: { settings.rulesOn }, set: { on in save(settings) { $0.rulesOn = on } }))
                    Toggle("School holidays (all kids)", isOn: Binding(get: { settings.holiday }, set: { on in holiday(on) }))
                    NavigationLink("Times and limits") {
                        ScreenSettingsEditor(settings: settings) { edited in save(edited) { _ in } }
                    }
                } header: {
                    Text("Rules")
                } footer: {
                    Text(settings.rulesOn ? "Changes reach \(kid.name)'s devices without touching them."
                                          : "The coach is only keeping count. Switch it on when you've seen a normal week and sorted the apps on their device.")
                }
                week(overview)
            } else if model.error == nil, model.kids.isEmpty {
                Section { ProgressView() }
            } else {
                Section {
                    Text("The coach isn't set up on \(kid.name)'s device yet. On their device, open Spotter, tap the padlock on Today, enter your PIN and choose Screen time coach.")
                        .font(.subheadline)
                }
            }
            if let note { Section { Text(note).font(.footnote).foregroundStyle(.secondary) } }
        }
        .navigationTitle("\(kid.name)'s screen time")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(working)
        .refreshable { await model.load() }
        .task { await model.load() }
    }

    @ViewBuilder
    private func requests(_ overview: ScreenKidOverview) -> some View {
        let recent = overview.requests.filter { $0.type != "grownup" }.sorted { $0.at > $1.at }
        let waiting = recent.filter { $0.status == "waiting" }
        let reversible = recent.filter { $0.status == "approved" && $0.auto == true && Date().timeIntervalSince($0.when) < 6 * 3600 }
        if !waiting.isEmpty || !reversible.isEmpty {
            Section("Needs you") {
                ForEach(waiting + reversible) { request in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(request.what).font(.subheadline.weight(.semibold))
                        Text(request.when, style: .relative).font(.caption).foregroundStyle(.secondary)
                        if let reason = request.check?.reason, !reason.isEmpty {
                            Text("Photo check: \(reason)").font(.caption).foregroundStyle(.secondary)
                        }
                        if request.hasPhoto == true { ScreenEvidencePhoto(request: request.id) }
                        if request.status == "waiting" {
                            HStack(spacing: 10) {
                                Button(request.type == "more" ? "Yes, \(request.minutes ?? 15) min" : "Yes") { answer(request, true) }
                                    .buttonStyle(.borderedProminent).tint(.green)
                                Button("Not this time") { answer(request, false) }.buttonStyle(.bordered)
                            }
                            if request.type == "sort" {
                                Text("Saying yes tells \(kid.name). The move itself is done on their device: padlock, Screen time coach, Sort the apps.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            Button("Reverse it and pause their apps again", role: .destructive) { answer(request, false) }
                                .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func today(_ overview: ScreenKidOverview, _ settings: ScreenSettings) -> some View {
        let now = Date()
        let today = overview.today?.day == ScreenEngine.dayKey(now) ? overview.today : nil
        let budget = ScreenEngine.budget(now, settings: settings)
        return Section {
            ForEach(ScreenGroup.allCases) { group in
                LabeledContent("\(group.emoji) \(group.title)", value: ScreenSettingsEditor.span(today?.minutes[group.rawValue] ?? 0))
            }
            LabeledContent("Against today's \(ScreenSettingsEditor.span(budget))", value: ScreenSettingsEditor.span(today?.passive ?? 0))
                .fontWeight(.semibold)
            if let today {
                Text("Break prompts \(today.prompts) · breaks taken \(today.breaks) · movie mode \(today.movies) · paused \(today.shields) · unlocked \(today.lifts) · asked you \(today.requests)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(overview.devices.enumerated()), id: \.offset) { _, device in
                LabeledContent(device.kind == "pad" ? "iPad" : "iPhone", value: status(device))
            }
        } header: {
            Text("Today")
        } footer: {
            Text("Counted in 5-minute steps, so each group can read up to 5 minutes low.")
        }
    }

    private func status(_ device: ScreenDeviceInfo) -> String {
        guard device.setUp else { return "Coach turned off" }
        switch device.blocked {
        case "ladder": return "Paused until a break activity"
        case "ceiling": return "Daily limit reached"
        case "bed", "quiet": return "Bedtime"
        default: return device.day == ScreenEngine.dayKey(Date()) ? "Open" : "Not seen today"
        }
    }

    @ViewBuilder
    private func week(_ overview: ScreenKidOverview) -> some View {
        let summary = overview.week(endingAt: ScreenEngine.dayKey(Date()))
        let days = overview.days.suffix(7)
        if !days.isEmpty {
            Section("Last 7 days") {
                LabeledContent("Games, videos and scrolling", value: ScreenSettingsEditor.span(summary.thisWeek))
                if summary.lastWeek > 0 {
                    let change = summary.thisWeek - summary.lastWeek
                    LabeledContent("Against the week before", value: (change <= 0 ? "down " : "up ") + ScreenSettingsEditor.span(abs(change)))
                        .foregroundStyle(change <= 0 ? Color.green : Color.primary)
                }
                LabeledContent("Breaks taken", value: "\(summary.breaks)")
                if !summary.topPicks.isEmpty {
                    LabeledContent("Picked most", value: summary.topPicks.joined(separator: ", "))
                }
                ForEach(Array(days)) { day in
                    HStack {
                        Text(FamilyClient.date(fromKey: day.day)?.formatted(.dateTime.weekday(.abbreviated).day()) ?? day.day)
                            .font(.caption).frame(width: 64, alignment: .leading)
                        ProgressView(value: Double(min(day.passive, 300)), total: 300).tint(.purple)
                        Text(ScreenSettingsEditor.span(day.passive)).font(.caption.monospacedDigit()).frame(width: 70, alignment: .trailing)
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        Task {
            do {
                try await work()
                note = nil
            } catch {
                note = error.localizedDescription
            }
            await model.load()
            working = false
        }
    }

    private func command(_ type: String, _ minutes: Int) {
        run { try await FamilyClient().screenCommand(type, minutes: minutes, kid: kid.id) }
    }

    private func answer(_ request: ScreenRequestInfo, _ approve: Bool) {
        run { try await FamilyClient().screenAnswer(request.id, approve: approve, minutes: request.minutes ?? 0) }
    }

    private func save(_ settings: ScreenSettings, _ change: @escaping (inout ScreenSettings) -> Void) {
        var edited = settings
        change(&edited)
        run { try await FamilyClient().screenSave(edited, kid: kid.id) }
    }

    private func holiday(_ on: Bool) {
        run { _ = try await FamilyClient().screenHoliday(on) }
    }
}

/// An evidence photo, fetched for a parent. The server deletes it after 24 hours.
struct ScreenEvidencePhoto: View {
    var request: String
    @State private var image: UIImage?
    @State private var gone = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if gone {
                Text("The photo has been deleted.").font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task {
            if let data = try? await FamilyClient().screenPhoto(request), let loaded = UIImage(data: data) {
                image = loaded
            } else {
                gone = true
            }
        }
    }
}

// MARK: - A kid's iPad

/// First-run screen for a kid's iPad: joins as the same person as their iPhone, with a code from it.
struct ScreenCompanionJoin: View {
    var onBack: () -> Void
    @EnvironmentObject private var store: AppStore
    @State private var code = ""
    @State private var pin = ""
    @State private var working = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("6-digit code", text: $code).keyboardType(.numberPad).font(.title2.monospacedDigit())
                } header: {
                    Text("Code from their iPhone")
                } footer: {
                    Text("On their iPhone: Spotter, the padlock on Today, your PIN, Screen time coach, Add their iPad.")
                }
                Section {
                    SecureField("PIN for grown-ups", text: $pin).keyboardType(.numberPad)
                } footer: {
                    Text("Keeps the settings on this iPad for grown-ups only. Use the same one as on their iPhone.")
                }
                if let errorText { Section { Text(errorText).font(.footnote).foregroundStyle(.red) } }
                Section {
                    Button(working ? "Joining…" : "Join") { Task { await join() } }
                        .disabled(working || code.filter(\.isNumber).count != 6 || pin.count < 4)
                }
            }
            .navigationTitle("A kid's iPad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .cancellationAction) { Button("Back", action: onBack) }
            }
        }
    }

    private func join() async {
        working = true
        defer { working = false }
        do {
            let member = try await FamilyClient().joinDevice(code: code.filter(\.isNumber))
            guard member.isKid else {
                Keychain.familyToken = nil
                errorText = "That code is from a grown-up's phone. Get one from the kid's iPhone."
                return
            }
            store.data.kid.name = member.name
            store.data.kid.avatar = member.avatar
            store.data.kid.parentPIN = pin
            store.data.mode = .kid
            store.data.screenCompanion = true
            store.data.familyLink = FamilyLink(memberID: member.id, name: member.name, avatar: member.avatar,
                                               lastCheerSeen: Date().timeIntervalSince1970 * 1000)
            store.data.onboarded = true
            await store.enablePush()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// What a kid sees on their iPad: the coach, and a reminder that the game lives on their iPhone.
struct ScreenCompanionRoot: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var coach = ScreenCoach.shared
    @State private var showParents = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Card {
                        HStack(spacing: 16) {
                            Text(store.data.kid.avatar).font(.system(size: 56))
                            VStack(alignment: .leading, spacing: 4) {
                                if let game = ScreenLocal.current.game {
                                    Text("\(game.pointsToday) points today").font(.title2.weight(.heavy)).foregroundStyle(.purple)
                                    Text("Level \(game.level) · \(game.weekPoints) points this week").font(.subheadline)
                                }
                                Text("Your quests and rewards are in Spotter on your iPhone. Points you earn here go there too.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if coach.isSetUp {
                        ScreenCard()
                    } else {
                        Card {
                            Label("Ask a grown-up to set this iPad up", systemImage: "lock.fill").font(.subheadline.weight(.semibold))
                            Text("They tap the padlock at the top and choose Screen time coach.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background { KidBackground() }
            .navigationTitle(store.data.kid.name.isEmpty ? "Spotter" : "Hi \(store.data.kid.name)!")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showParents = true
                    } label: {
                        Image(systemName: "lock.fill")
                    }
                    .accessibilityLabel("Grown-ups")
                }
            }
            .sheet(isPresented: $showParents) { ParentArea().environmentObject(store) }
            .refreshable { await store.syncScreen() }
        }
        .tint(.purple)
        .screenCoachSheets()
    }
}

/// The grown-ups' area on a kid's iPad: just the coach.
struct ScreenCompanionSettings: View {
    @EnvironmentObject private var store: AppStore
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                NavigationLink("Screen time coach") { ScreenSetupView() }
            }
            Section {
                Button("Erase Spotter on this iPad", role: .destructive) { confirmReset = true }
            } footer: {
                Text("Turns the coach off here and starts Spotter again from the first screen. Their iPhone isn't affected.")
            }
        }
        .confirmationDialog("Erase Spotter on this iPad?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Erase", role: .destructive) {
                Keychain.familyToken = nil
                store.resetEverything()
            }
        }
    }
}
