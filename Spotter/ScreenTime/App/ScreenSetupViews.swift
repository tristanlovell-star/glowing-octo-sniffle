import DeviceActivity
import FamilyControls
import SwiftUI
import UserNotifications

// The grown-ups' side on a kid's own device: permission, sorting apps into groups, the usage
// review, and the rules. Reached through the PIN-locked Grown-ups area.

struct ScreenSetupView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var coach = ScreenCoach.shared
    @State private var picking: ScreenGroup?
    @State private var showPicker = false
    @State private var draft = FamilyActivitySelection()
    @State private var asking = false
    @State private var note: String?
    @State private var linkCode: String?
    @State private var confirmOff = false
    @State private var counts: [String: Int] = [:]

    var body: some View {
        Form {
            Section {
                if coach.isApproved {
                    Label("Screen Time access is on", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    Button(asking ? "Asking…" : "Allow Screen Time access") {
                        asking = true
                        Task {
                            note = await coach.requestAccess(asChild: true)
                            asking = false
                        }
                    }
                    .disabled(asking)
                }
            } header: {
                Text("1. Permission")
            } footer: {
                Text("A parent approves with their own Apple Account. After that the app can't be removed, and the rules can't be switched off, without a parent.")
            }

            if coach.isApproved {
                Section {
                    ForEach(ScreenGroup.allCases) { group in
                        Button {
                            draft = ScreenStore.selection(group)
                            picking = group
                            showPicker = true
                        } label: {
                            HStack(spacing: 12) {
                                Text(group.emoji).font(.title2)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title).foregroundStyle(Color.primary)
                                    Text(group.hint).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Text("\(counts[group.rawValue] ?? 0)").foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("2. Sort the apps")
                } footer: {
                    Text("Tick whole categories (Games, Entertainment, Social) where you can, so newly installed apps are covered too. An app that's in no group isn't counted or limited: Apple doesn't let the coach see it.")
                }

                Section {
                    NavigationLink("Last 7 days, app by app") { ScreenReviewView() }
                } header: {
                    Text("3. See what's really used")
                } footer: {
                    Text("Apple keeps this view on this device. It can be looked at here but never sent anywhere.")
                }

                if coach.isSetUp {
                    Section {
                        Toggle("Coach is on", isOn: Binding(get: { coach.settings.rulesOn }, set: { on in change { $0.rulesOn = on } }))
                        Toggle("School holidays", isOn: Binding(get: { coach.settings.holiday }, set: { on in change { $0.holiday = on } }))
                        NavigationLink("Times and limits") {
                            ScreenSettingsEditor(settings: coach.settings) { edited in change { $0 = edited } }
                        }
                    } header: {
                        Text("4. Rules")
                    } footer: {
                        Text(coach.settings.rulesOn
                             ? "Break prompts, bedtime and the daily limit are running. You can change all of this from your own phone too: Family, then this child's name."
                             : "While this is off the coach only keeps count, so you can watch a normal week first. Nothing prompts or blocks until you switch it on.")
                    }

                    if !ScreenSync.isPad {
                        Section {
                            if let linkCode {
                                LabeledContent("Code", value: linkCode).font(.title3.monospacedDigit())
                            }
                            Button(linkCode == nil ? "Add their iPad" : "Get a new code") {
                                Task {
                                    do { linkCode = try await FamilyClient().linkCode() } catch { note = error.localizedDescription }
                                }
                            }
                        } header: {
                            Text("iPad")
                        } footer: {
                            Text("Install Spotter on the iPad, choose “This is a kid’s iPad” on the first screen and type this code within 10 minutes. Time on both devices adds up to one total.")
                        }
                    }

                    Section {
                        NavigationLink("What the coach did, and when") { ScreenLogView() }
                        Button("Turn the coach off on this device", role: .destructive) { confirmOff = true }
                    } footer: {
                        Text("The record holds times and events only, never app names. It stays on this device unless you share it.")
                    }
                }
            }
            if let note { Section { Text(note).font(.footnote).foregroundStyle(.red) } }
        }
        .navigationTitle("Screen time coach")
        .navigationBarTitleDisplayMode(.inline)
        .familyActivityPicker(isPresented: $showPicker, selection: $draft)
        .onChange(of: showPicker) { _, showing in
            guard !showing, let group = picking else { return }
            ScreenStore.save(draft, for: group)
            ScreenLog.add("app", "\(group.rawValue) group saved: \(ScreenStore.count(group)) item(s)")
            picking = nil
            sorted()
        }
        .confirmationDialog("Turn the screen time coach off on this device?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) {
                coach.stopEverything()
                Task { await store.syncScreen() }
            }
        } message: {
            Text("Nothing will be counted, prompted or blocked here until you set it up again.")
        }
        .onAppear { refreshCounts() }
    }

    private func refreshCounts() {
        counts = Dictionary(uniqueKeysWithValues: ScreenGroup.allCases.map { ($0.rawValue, ScreenStore.count($0)) })
    }

    /// After a group changes: start the coach the first time, and tell the system what to watch.
    private func sorted() {
        refreshCounts()
        guard ScreenGroup.allCases.contains(where: { ScreenStore.count($0) > 0 }) else { return }
        if !coach.isSetUp {
            if coach.settings.version == 0 {
                var first = ScreenSettings.defaults(age: store.data.screenCompanion ? ScreenLocal.current.age : store.data.kid.age)
                first.version = 1
                ScreenStore.settings = first
            }
            ScreenStore.name = store.data.kid.name
            ScreenLocal.change { $0.setUpAt = Date().timeIntervalSince1970 }
            coach.isSetUp = true
            ScreenHealth.startObserving { await ScreenSync.run() }
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) }
        }
        coach.refresh()
        coach.register()
        Task { await store.syncScreen() }
    }

    private func change(_ body: (inout ScreenSettings) -> Void) {
        var settings = coach.settings
        body(&settings)
        settings.version = coach.settings.version + 1
        coach.apply(settings)
        Task { await store.syncScreen() }
    }
}

/// The seven-day report, drawn by the report extension inside Apple's sandbox.
struct ScreenReviewView: View {
    var body: some View {
        DeviceActivityReport(.screenWeek, filter: filter)
            .navigationTitle("Last 7 days")
            .navigationBarTitleDisplayMode(.inline)
    }

    private var filter: DeviceActivityFilter {
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: end)) ?? end
        return DeviceActivityFilter(segment: .daily(during: DateInterval(start: start, end: end)),
                                    users: .all, devices: .init([.iPhone, .iPad]))
    }
}

struct ScreenLogView: View {
    @State private var log = ""

    var body: some View {
        Form {
            Section {
                if let url = ScreenLog.fileURL, !log.isEmpty { ShareLink("Share the record", item: url) }
                Button("Clear it", role: .destructive) {
                    ScreenLog.clear()
                    log = ""
                }
            }
            Section {
                Text(log.isEmpty ? "Nothing yet." : String(log.suffix(6000)))
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("Coach record")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            ScreenLog.trim()
            log = ScreenLog.read()
        }
    }
}

// MARK: - Times and limits (used on the kid's device and on a parent's phone)

struct ScreenSettingsEditor: View {
    @State private var draft: ScreenSettings
    private let onSave: (ScreenSettings) -> Void
    @Environment(\.dismiss) private var dismiss

    init(settings: ScreenSettings, onSave: @escaping (ScreenSettings) -> Void) {
        _draft = State(initialValue: settings)
        self.onSave = onSave
    }

    private static let kinds: [(ScreenDayKind, String)] = [(.school, "School days"), (.weekend, "Weekends"), (.holiday, "Holidays")]
    private static let nights: [(ScreenDayKind, String)] = [(.school, "School nights"), (.weekend, "Friday and Saturday"), (.holiday, "Holidays")]

    var body: some View {
        Form {
            Section {
                ForEach(Self.kinds, id: \.0) { kind, label in
                    Stepper("\(label): \(Self.span(draft.budget[kind]))", value: Binding(get: { draft.budget[kind] }, set: { draft.budget[kind] = $0 }), in: 0...600, step: 5)
                }
            } header: {
                Text("Time before a break is due")
            } footer: {
                Text("Watch, Play and Scroll together. Create and learn never counts.")
            }
            Section {
                ForEach(Self.kinds, id: \.0) { kind, label in
                    Stepper("\(label): \(Self.span(draft.ceiling[kind]))", value: Binding(get: { draft.ceiling[kind] }, set: { draft.ceiling[kind] = $0 }), in: 0...900, step: 15)
                }
            } header: {
                Text("Daily limit")
            } footer: {
                Text("At this point games, videos and scrolling stop for the day, with a 5-minute warning. Only you can add more.")
            }
            Section {
                Stepper("Break after \(draft.stretch) min without one", value: $draft.stretch, in: 15...180, step: 5)
                Stepper("Watching: \(draft.graceWatch) min to finish", value: $draft.graceWatch, in: 0...60, step: 5)
                Stepper("Playing: \(draft.gracePlay) min to finish", value: $draft.gracePlay, in: 0...30, step: 5)
                Stepper("Scrolling: \(draft.graceScroll) min to finish", value: $draft.graceScroll, in: 0...15, step: 5)
                Stepper("Longest movie: \(Self.span(draft.movieMax))", value: $draft.movieMax, in: 30...240, step: 15)
                Stepper("Reminder after \(draft.reminderAfter) min", value: $draft.reminderAfter, in: 5...30, step: 5)
                Stepper("Then pause apps after \(draft.blockAfter) min", value: $draft.blockAfter, in: 5...30, step: 5)
            } header: {
                Text("Finding a natural break")
            } footer: {
                Text("The device reports use in 5-minute steps, so each of these can run up to 5 minutes late.")
            }
            Section("Wind-down starts (calm ideas only)") {
                ForEach(Self.nights, id: \.0) { kind, label in
                    DatePicker(label, selection: Self.time(get: { draft.windDown[kind] }, set: { draft.windDown[kind] = $0 }), displayedComponents: .hourAndMinute)
                }
            }
            Section("Bedtime (apps stop until morning)") {
                ForEach(Self.nights, id: \.0) { kind, label in
                    DatePicker(label, selection: Self.time(get: { draft.bedtime[kind] }, set: { draft.bedtime[kind] = $0 }), displayedComponents: .hourAndMinute)
                }
                DatePicker("Morning starts", selection: Self.time(get: { draft.wake }, set: { draft.wake = min($0, 720) }), displayedComponents: .hourAndMinute)
            }
            Section {
                Stepper("Unlocking gives \(draft.liftMinutes) min", value: $draft.liftMinutes, in: 10...90, step: 5)
                Stepper("A learning block is \(draft.learnBlock) min", value: $draft.learnBlock, in: 5...30, step: 5)
                Stepper("Learning each day: \(draft.learnTarget) min", value: $draft.learnTarget, in: 0...120, step: 5)
                Stepper("Or \(draft.liftExercise) active minutes", value: $draft.liftExercise, in: 5...60, step: 5)
                Stepper("Or \(draft.liftSteps.formatted()) steps", value: $draft.liftSteps, in: 500...10000, step: 250)
                Stepper("Or a workout of \(draft.liftWorkout) min", value: $draft.liftWorkout, in: 5...60, step: 5)
                Stepper("Photo checks a day: \(draft.photoChecksPerDay)", value: $draft.photoChecksPerDay, in: 0...10)
            } header: {
                Text("Getting paused apps back")
            } footer: {
                Text("Once the day's learning is done, another learning block only unlocks if the active minutes goal is met too.")
            }
            Section {
                NavigationLink("Break ideas (\(draft.activities.isEmpty ? "built-in list" : "\(draft.activities.count)"))") {
                    ScreenActivityEditor(activities: $draft.activities)
                }
            }
        }
        .navigationTitle("Times and limits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    // The limit can't sit below the break budget, or bedtime before wind-down.
                    for kind in ScreenDayKind.allCases {
                        draft.ceiling[kind] = max(draft.ceiling[kind], draft.budget[kind])
                        draft.bedtime[kind] = max(draft.bedtime[kind], draft.windDown[kind])
                    }
                    onSave(draft)
                    dismiss()
                }
                .fontWeight(.semibold)
            }
        }
    }

    static func span(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// A time of day, kept as minutes after midnight.
    static func time(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: get() / 60, minute: get() % 60, second: 0, of: Date()) ?? Date() },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                set((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            })
    }
}

/// The family's own list of things to do at a break.
struct ScreenActivityEditor: View {
    @Binding var activities: [ScreenActivity]

    private static let kinds: [(ScreenActivity.Kind, String)] = [(.move, "Moving"), (.mind, "Thinking or making"), (.calm, "Calm"), (.help, "Helping")]

    var body: some View {
        Form {
            if activities.isEmpty {
                Section {
                    Text("Using the built-in list. Copy it here to change it, or add your own from scratch.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Copy the built-in list") { activities = ScreenIdeas.builtIn }
                }
            }
            ForEach($activities) { $activity in
                Section {
                    HStack {
                        TextField("🙂", text: $activity.emoji).frame(width: 44)
                        TextField("What to do", text: $activity.title)
                    }
                    Picker("Kind", selection: $activity.kind) {
                        ForEach(Self.kinds, id: \.0) { kind, label in Text(label).tag(kind) }
                    }
                    Stepper("About \(activity.minutes) min", value: $activity.minutes, in: 5...120, step: 5)
                    Toggle("Outside (daylight only)", isOn: $activity.outdoor)
                    Toggle("Needs a grown-up (tells you)", isOn: $activity.withGrownUp)
                    Button("Remove", role: .destructive) { activities.removeAll { $0.id == activity.id } }
                }
            }
            Section {
                Button("Add an idea") {
                    activities.append(ScreenActivity(id: UUID().uuidString, title: "", emoji: "⭐️", kind: .mind, minutes: 15))
                }
            } footer: {
                Text("Moving and outside ideas aren't offered after wind-down time. A learning block on the device is always offered as well.")
            }
        }
        .navigationTitle("Break ideas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { KeyboardDoneButton() }
    }
}
