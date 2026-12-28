import SwiftUI
import UIKit

// The kid's side of the screen time coach: a card on Today, ideas at a break, and ways to unlock.

private struct ScreenSheetID: Identifiable {
    var id: String
}

extension View {
    /// Adds the coach's sheets, and checks in with the coach whenever the app comes forward.
    func screenCoachSheets() -> some View { modifier(ScreenCoachSheets()) }
}

private struct ScreenCoachSheets: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var coach = ScreenCoach.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { coach.open.map { ScreenSheetID(id: $0) } }, set: { coach.open = $0?.id })) { sheet in
                Group {
                    switch sheet.id {
                    case "unlock": ScreenUnlockSheet()
                    case "ask": ScreenAskSheet()
                    case "movie": ScreenMovieSheet()
                    default: ScreenBreakSheet()
                    }
                }
                .environmentObject(store)
                .tint(.purple)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { arrive() }
            }
            .task { arrive() }
    }

    private func arrive() {
        guard store.demoScreen == nil else { return }
        coach.refresh()
        // A tap on the block screen leaves a note saying what to show.
        if coach.isSetUp, let what = ScreenStore.takeOpenRequest() { coach.open = what }
        Task { await store.syncScreen() }
    }
}

// MARK: - Card on Today

struct ScreenCard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var coach = ScreenCoach.shared

    var body: some View {
        if coach.isSetUp {
            TimelineView(.periodic(from: .now, by: 20)) { _ in
                card(local: ScreenLocal.current)
            }
        }
    }

    private func card(local: ScreenLocal) -> some View {
        let state = coach.state
        let settings = coach.settings
        let now = Date()
        let budget = max(ScreenEngine.budget(now, settings: settings), state.grantedUntil)
        return Card {
            HStack(alignment: .top, spacing: 12) {
                Text(icon(state)).font(.largeTitle)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Screen time").font(.headline)
                    Text(status(state, settings, now)).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !store.data.screenCompanion {
                    Text("⭐️ \(store.screenSmartToday)/\(AppStore.screenSmartCap)")
                        .font(.caption.weight(.bold)).foregroundStyle(.orange)
                        .accessibilityLabel("Screen smart points today: \(store.screenSmartToday) of \(AppStore.screenSmartCap)")
                }
            }
            if settings.rulesOn {
                ProgressView(value: Double(min(state.passive, budget)), total: Double(max(budget, 1)))
                    .tint(state.passive >= budget ? .orange : .purple)
                Text("\(state.passive) of \(budget) minutes of games, videos and scrolling · \(state.learn) learning")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("\(state.passive) minutes of games, videos and scrolling today · \(state.learn) learning")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let pick = local.pick {
                ScreenPickRow(pick: pick)
            } else {
                buttons(state)
            }
        }
    }

    private func icon(_ state: ScreenState) -> String {
        switch state.blockReason {
        case "bed", "quiet": return "🌙"
        case "ceiling": return "⏳"
        case "ladder": return "⏸️"
        default: return state.phase == .idle ? "📺" : "⏰"
        }
    }

    private func status(_ state: ScreenState, _ settings: ScreenSettings, _ now: Date) -> String {
        guard settings.rulesOn else { return "Just keeping count for now." }
        switch state.blockReason {
        case "bed", "quiet": return "Screens are done for today. See you in the morning!"
        case "ceiling": return "That's today's screen time. Create and learn apps still work."
        case "ladder": return "Games and videos are paused. Learn or move to get them back."
        default: break
        }
        switch state.phase {
        case .headsUp: return "Finish up, then take a break."
        case .prompted: return "Time for a break! Pick something to do."
        case .reminded: return "Take your break now, or games and videos will pause."
        case .idle:
            let left = ScreenEngine.minutesLeft(state, settings: settings, now: now)
            return left > 0 ? "\(left) minutes until your next break." : "A break is due next time you play or watch."
        }
    }

    @ViewBuilder
    private func buttons(_ state: ScreenState) -> some View {
        switch state.blockReason {
        case "bed", "quiet":
            EmptyView()
        case "ceiling":
            Button("Ask for more") { coach.open = "ask" }.buttonStyle(BigButtonStyle(prominent: true))
        case "ladder":
            Button("Ways to unlock") { coach.open = "unlock" }.buttonStyle(BigButtonStyle(prominent: true))
        default:
            switch state.phase {
            case .headsUp:
                HStack(spacing: 10) {
                    Button("I'm at a break") {
                        coach.send(.atBreak)
                        coach.open = "break"
                    }
                    .buttonStyle(BigButtonStyle(prominent: true))
                    if state.dueGroup == ScreenGroup.watch.rawValue {
                        Button("It's a movie") { coach.open = "movie" }.buttonStyle(BigButtonStyle(prominent: false))
                    }
                }
            case .prompted, .reminded:
                Button("Show me ideas") { coach.open = "break" }.buttonStyle(BigButtonStyle(prominent: true))
            case .idle:
                Button("Do something else for points") { coach.open = "break" }
                    .font(.subheadline.weight(.semibold))
            }
        }
    }
}

/// The activity being done now, with its Done button.
struct ScreenPickRow: View {
    var pick: ScreenPick
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var coach = ScreenCoach.shared

    var body: some View {
        let wait = ScreenSync.waitLeft(pick)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(pick.activity.emoji).font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pick.activity.title).font(.subheadline.weight(.semibold))
                    if pick.measured {
                        let done = max(0, coach.state.learn - pick.learnAtStart)
                        Text("Open a Create and learn app. \(min(done, coach.settings.learnBlock)) of \(coach.settings.learnBlock) minutes so far.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(pick.points > 0 ? "Off you go! Worth ⭐️ \(pick.points) when it's done." : "Off you go!")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !pick.measured {
                HStack(spacing: 10) {
                    Button(wait > 0 ? "Done (in \(wait / 60 + 1) min)" : "Done!") {
                        ScreenSync.finishPick()
                        coach.refresh()
                        Task { await store.syncScreen() }
                    }
                    .buttonStyle(BigButtonStyle(prominent: true))
                    .disabled(wait > 0)
                    Button("Not doing it") {
                        ScreenLocal.change { $0.pick = nil }
                        coach.refresh()
                    }
                    .font(.subheadline)
                }
            }
        }
    }
}

// MARK: - Ideas at a break

struct ScreenBreakSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var coach = ScreenCoach.shared
    @Environment(\.dismiss) private var dismiss
    @State private var turn = 0
    @State private var health = ScreenHealth.Day()
    @State private var note: String?

    private var context: ScreenIdeas.Context {
        let local = ScreenLocal.current
        let settings = coach.settings
        let now = Date()
        let minute = ScreenEngine.minuteOfDay(now)
        var c = ScreenIdeas.Context()
        c.age = store.data.screenCompanion ? local.age : store.data.kid.age
        c.windDown = ScreenEngine.inWindDown(now, settings: settings)
        // No sunrise table on the device: daylight is taken as 6 am to 6:30 pm.
        c.daylight = minute >= 6 * 60 && minute < 18 * 60 + 30
        c.hasMovementData = !ScreenSync.isPad
        c.steps = max(health.steps, store.kidToday.steps)
        c.exercise = max(health.exercise, store.kidToday.activeMinutes ?? 0)
        c.stepsGoal = store.data.kid.stepsGoal
        c.exerciseGoal = store.data.kid.activeMinutesGoal
        c.recentWorkout = health.recentWorkout
        c.learn = coach.state.learn
        c.learnTarget = settings.learnTarget
        c.learnBlock = settings.learnBlock
        c.hasLearnApps = ScreenStore.count(.learn) > 0
        let bed = settings.bedtime[ScreenEngine.nightKind(now, settings: settings)]
        c.dayFraction = min(1, max(0, Double(minute - settings.wake) / Double(max(bed - settings.wake, 1))))
        c.lastShown = local.lastShown
        c.skips = local.skips
        return c
    }

    var body: some View {
        let chosen = ScreenIdeas.choose(from: coach.settings.activities, context: context, turn: turn)
        let points = ScreenSync.pointsForPick(coach.state)
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let pick = ScreenLocal.current.pick {
                        Card { ScreenPickRow(pick: pick) }
                        if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    } else {
                        Text(chosen.why).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity).padding(.top, 6)
                        if points > 0 {
                            Text("Pick one and do it: ⭐️ \(points) Screen smart \(points == 1 ? "point" : "points").")
                                .font(.subheadline).foregroundStyle(.orange)
                        }
                        ForEach(Array(chosen.ideas.enumerated()), id: \.element.id) { index, idea in
                            Button {
                                choose(idea, shown: chosen.ideas)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(idea.activity.emoji).font(.largeTitle)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(idea.activity.title).font(.headline).multilineTextAlignment(.leading)
                                        Text(detail(idea)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                }
                                .padding(14)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .popIn(delay: Double(index) * 0.06)
                        }
                        Button("Something else") {
                            ScreenLocal.change { local in
                                for idea in chosen.ideas { local.skips[idea.id, default: 0] += 1 }
                                local.lastShown = chosen.ideas.map(\.id)
                            }
                            turn += 1
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.top, 4)
                    }
                }
                .padding(16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Break time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
            .task { health = await ScreenHealth.today() }
        }
    }

    private func detail(_ idea: ScreenIdeas.Idea) -> String {
        if idea.onScreen { return "On this device · Spotter counts the minutes" }
        var parts = ["About \(idea.activity.minutes) min"]
        if idea.activity.outdoor { parts.append("outside") }
        if idea.activity.withGrownUp { parts.append("tells a grown-up") }
        return parts.joined(separator: " · ")
    }

    private func choose(_ idea: ScreenIdeas.Idea, shown: [ScreenIdeas.Idea]) {
        ScreenLocal.change { $0.lastShown = shown.map(\.id) }
        ScreenSync.pick(idea.activity, measured: idea.onScreen)
        if idea.activity.withGrownUp {
            note = "A grown-up has been told you picked this."
            Task {
                _ = try? await FamilyClient().screenAsk(["type": "grownup", "activity": idea.activity.title,
                                                         "day": ScreenEngine.dayKey(Date()), "device": coach.deviceID])
            }
        }
        coach.refresh()
    }
}

// MARK: - Ways to unlock

struct ScreenUnlockSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var coach = ScreenCoach.shared
    @Environment(\.dismiss) private var dismiss
    @State private var what = ""
    @State private var showCamera = false
    @State private var working = false
    @State private var message: String?

    var body: some View {
        let state = coach.state
        let settings = coach.settings
        let learned = max(0, state.learn - state.learnAtBlock)
        let learningCounts = state.learn - settings.learnBlock < settings.learnTarget || state.exerciseGoalMet
        let photosLeft = max(0, settings.photoChecksPerDay - ScreenLocal.current.photosToday)
        NavigationStack {
            Form {
                if state.blocks["ladder"] == nil {
                    Section {
                        Label(state.isBlocked ? "This one needs a grown-up, or the morning." : "You're unlocked. Have fun!",
                              systemImage: state.isBlocked ? "moon.stars.fill" : "checkmark.seal.fill")
                    }
                } else {
                    Section {
                        Text("Do one of these and your games and videos come back for \(settings.liftMinutes) minutes.")
                            .font(.subheadline)
                    }
                    Section("🧠 Learn") {
                        if learningCounts {
                            ProgressView(value: Double(min(learned, settings.learnBlock)), total: Double(max(settings.learnBlock, 1))).tint(.purple)
                            Text("\(min(learned, settings.learnBlock)) of \(settings.learnBlock) minutes in a Create and learn app. It unlocks by itself when you get there.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text("Today's learning is already done, great work! This time it takes some moving.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Section("🏃 Move") {
                        if ScreenSync.isPad {
                            Text("Get moving with your Watch, then open Spotter on your iPhone. It unlocks this iPad too.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text(state.evidenceLine.isEmpty ? "\(settings.liftExercise) active minutes, \(settings.liftSteps.formatted()) steps or a \(settings.liftWorkout)-minute workout." : state.evidenceLine)
                                .font(.footnote).foregroundStyle(.secondary)
                            Button("Check now") {
                                Task {
                                    await ScreenSync.checkHealth()
                                    coach.refresh()
                                }
                            }
                        }
                    }
                    Section {
                        TextField("What did you do?", text: $what)
                        if CameraPicker.isAvailable, photosLeft > 0 {
                            Button {
                                hideKeyboard()
                                showCamera = true
                            } label: {
                                Label("Take a photo to show it", systemImage: "camera.fill")
                            }
                            .disabled(what.trimmingCharacters(in: .whitespaces).count < 3 || working)
                        }
                        Button {
                            Task { await ask(photo: nil) }
                        } label: {
                            Label("Ask a grown-up to unlock", systemImage: "paperplane.fill")
                        }
                        .disabled(what.trimmingCharacters(in: .whitespaces).count < 3 || working)
                    } header: {
                        Text("📸 Something else")
                    } footer: {
                        Text("Read a paper book, drew something, did a job? Say what, then show a photo (\(photosLeft) left today) or ask a grown-up. Photos go to your grown-ups only.")
                    }
                }
                if working { Section { ProgressView("Checking…") } }
                if let message { Section { Text(message).font(.subheadline) } }
                ScreenRequestList()
                if state.blocks["ladder"] != nil {
                    Section { Button("Ask for more time instead") { coach.open = "ask" } }
                }
            }
            .navigationTitle("Ways to unlock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in Task { await ask(photo: image) } }
                    .ignoresSafeArea()
            }
            .task {
                await ScreenSync.checkHealth()
                coach.refresh()
            }
        }
    }

    private func ask(photo: UIImage?) async {
        let claim = what.trimmingCharacters(in: .whitespacesAndNewlines)
        working = true
        message = nil
        defer { working = false }
        var body: [String: Any] = ["type": photo == nil ? "activity" : "photo", "activity": claim,
                                   "day": ScreenEngine.dayKey(Date()), "device": coach.deviceID]
        var couldNotCheck: String?
        if let jpeg = photo?.downscaledJPEG(maxEdge: 1000, quality: 0.6) {
            body["photo"] = jpeg.base64EncodedString()
            do {
                let age = store.data.screenCompanion ? ScreenLocal.current.age : store.data.kid.age
                let check = try await ClaudeClient().checkEvidence(photo: jpeg, claim: claim, age: age)
                body["check"] = ["result": check.result, "reason": check.reason]
            } catch {
                couldNotCheck = error.localizedDescription
            }
        }
        do {
            let request = try await FamilyClient().screenAsk(body)
            coach.noteRequest()
            if photo != nil { ScreenLocal.change { $0.photosToday += 1 } }
            if request.auto == true {
                coach.send(.lift(.photo, minutes: nil))
                message = "Checked: that's it! You're unlocked. \(request.check?.reason ?? "")"
            } else if photo != nil, couldNotCheck != nil {
                message = "The photo check couldn't run, so it has gone to your grown-ups to decide."
            } else if photo != nil {
                message = "The check wasn't sure, so it has gone to your grown-ups to decide. \(request.check?.reason ?? "")"
            } else {
                message = "Sent! You'll get a message when a grown-up answers."
            }
            what = ""
            await store.syncScreen()
        } catch {
            message = error.localizedDescription
        }
    }
}

/// The last few things asked of the grown-ups, and what they said.
struct ScreenRequestList: View {
    var body: some View {
        let requests = ScreenLocal.current.requests.filter { $0.type != "grownup" }.suffix(3).reversed()
        if !requests.isEmpty {
            Section("Asked") {
                ForEach(Array(requests)) { request in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(request.what).font(.subheadline)
                            Text(request.when, style: .time).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(label(request)).font(.caption.weight(.semibold))
                            .foregroundStyle(request.status == "approved" ? Color.green : request.status == "waiting" ? Color.orange : Color.secondary)
                    }
                }
            }
        }
    }

    private func label(_ request: ScreenRequestInfo) -> String {
        switch request.status {
        case "approved": return request.auto == true ? "Checked ✓" : "\(request.answeredBy ?? "A grown-up") said yes"
        case "declined": return "\(request.answeredBy ?? "A grown-up") said no"
        case "reversed": return "Didn't count"
        default: return "Waiting…"
        }
    }
}

// MARK: - Ask for more

struct ScreenAskSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var coach = ScreenCoach.shared
    @Environment(\.dismiss) private var dismiss
    @State private var minutes = 15
    @State private var reason = ""
    @State private var app = ""
    @State private var working = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("How long?", selection: $minutes) {
                        ForEach([10, 15, 20, 30], id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    TextField("Why? (so they can decide)", text: $reason, axis: .vertical).lineLimit(1...3)
                    Button("Ask a grown-up") {
                        Task { await send(["type": "more", "minutes": minutes, "note": reason.trimmingCharacters(in: .whitespacesAndNewlines)]) }
                    }
                    .disabled(working || reason.trimmingCharacters(in: .whitespaces).count < 3)
                } header: {
                    Text("More time")
                } footer: {
                    Text("Your grown-ups get a message and can say yes or no from their phones.")
                }
                Section {
                    TextField("Which app?", text: $app)
                    Button("Ask to move it to Create and learn") {
                        Task { await send(["type": "sort", "note": app.trimmingCharacters(in: .whitespacesAndNewlines)]) }
                    }
                    .disabled(working || app.trimmingCharacters(in: .whitespaces).count < 2)
                } header: {
                    Text("An app in the wrong group?")
                } footer: {
                    Text("Create and learn apps are never limited. A grown-up moves it on this device if they agree.")
                }
                if let message { Section { Text(message).font(.subheadline) } }
                ScreenRequestList()
            }
            .navigationTitle("Ask a grown-up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func send(_ fields: [String: Any]) async {
        working = true
        defer { working = false }
        var body = fields
        body["day"] = ScreenEngine.dayKey(Date())
        body["device"] = coach.deviceID
        do {
            _ = try await FamilyClient().screenAsk(body)
            coach.noteRequest()
            message = "Sent! You'll get a message when a grown-up answers."
            reason = ""
            app = ""
            await store.syncScreen()
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Movie mode

struct ScreenMovieSheet: View {
    @ObservedObject private var coach = ScreenCoach.shared
    @Environment(\.dismiss) private var dismiss

    static func label(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) minutes" }
        if minutes % 60 == 0 { return minutes == 60 ? "1 hour" : "\(minutes / 60) hours" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    var body: some View {
        let options = [20, 30, 45, 60, 90, 120, 150, 180, 240].filter { $0 <= coach.settings.movieMax }
        NavigationStack {
            Form {
                Section {
                    ForEach(options, id: \.self) { minutes in
                        Button(Self.label(minutes)) {
                            coach.send(.movie(minutes))
                            dismiss()
                        }
                    }
                } header: {
                    Text("How long is left?")
                } footer: {
                    Text("Your break moves to the end of the movie. It can't go past bedtime, and your grown-ups can see when movie mode is used.")
                }
            }
            .navigationTitle("Watching a movie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
