import DeviceActivity
import FamilyControls
import SwiftUI
import UserNotifications

/// The screen time lab: a bench for finding out what Apple's Screen Time tools really do on this
/// family's devices. Only in the SpotterLab build. TESTS.md says what to tap for each question.
struct ScreenTimeLabView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = AuthorizationCenter.shared

    @AppStorage("lab.asChild") private var asChild = false
    @AppStorage("lab.includePast") private var includePast = false
    @AppStorage("lab.ladderStep") private var ladderStep = 1
    @AppStorage("lab.learnMinutes") private var learnMinutes = 10
    @AppStorage("lab.serverAddress") private var serverAddress = ""
    @AppStorage("lab.health.on") private var healthOn = false

    @State private var funSelection = LabStore.selection(.fun)
    @State private var learnSelection = LabStore.selection(.learn)
    @State private var pickingFun = false
    @State private var pickingLearn = false
    @State private var note = ""
    @State private var route = LabStore.shieldRoute
    @State private var notifies = LabStore.shieldNotifies
    @State private var shieldOn = LabShields.isOn
    @State private var shieldDraws = LabStore.shieldDraws
    @State private var asking = false
    @State private var running = LabMonitoring.running
    @State private var log = ""
    @State private var usage: LabUsageProbe.Result?
    @State private var usageLive = false
    @State private var readingUsage = false
    @State private var pushTarget = ""
    @State private var pushDelay = 30
    @State private var pushAction = "setting"
    @State private var remoteValue = LabStore.remoteValue

    private let ticker = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            permission
            apps
            thresholds
            shields
            review
            directUsage
            health
            remote
            logSection
        }
        .navigationTitle("Screen time lab")
        .navigationBarTitleDisplayMode(.inline)
        .familyActivityPicker(isPresented: $pickingFun, selection: $funSelection)
        .familyActivityPicker(isPresented: $pickingLearn, selection: $learnSelection)
        .onChange(of: funSelection) { _, value in
            LabStore.save(value, for: .fun)
            LabLog.add("app", "fun group saved: \(count(value)) item(s)")
        }
        .onChange(of: learnSelection) { _, value in
            LabStore.save(value, for: .learn)
            LabLog.add("app", "learn group saved: \(count(value)) item(s)")
        }
        .onAppear {
            let device = UIDevice.current
            LabLog.add("app", "lab opened: \(device.model) \(device.systemName) \(device.systemVersion); appGroup=\(LabGroup.container != nil ? "ok" : "MISSING")")
            refresh()
        }
        .onReceive(ticker) { _ in refresh() }
    }

    // MARK: Sections

    private var permission: some View {
        Section {
            LabeledContent("Status", value: String(describing: center.authorizationStatus))
            Picker("Ask as", selection: $asChild) {
                Text("Me (individual)").tag(false)
                Text("A child in the family").tag(true)
            }
            Button("Ask for Screen Time access") {
                asking = true
                Task {
                    defer { asking = false }
                    do {
                        try await AuthorizationCenter.shared.requestAuthorization(for: asChild ? .child : .individual)
                        LabLog.add("app", "access asked as \(asChild ? "child" : "individual"): now \(center.authorizationStatus)")
                    } catch {
                        LabLog.add("app", "access asked as \(asChild ? "child" : "individual"): failed: \(error)")
                        note = "Access failed: \(error.localizedDescription)"
                    }
                    refresh()
                }
            }
            .disabled(asking)
            Button("Give access back", role: .destructive) {
                AuthorizationCenter.shared.revokeAuthorization { result in
                    LabLog.add("app", "access given back: \(result)")
                }
            }
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("1 · Permission")
        } footer: {
            Text("Use \"Me\" on a grown-up's phone. Use \"A child\" on a child's phone; a parent then signs in to approve.")
        }
    }

    private var apps: some View {
        Section {
            Button("Fun group: \(count(funSelection)) picked") { pickingFun = true }
            Button("Create and learn group: \(count(learnSelection)) picked") { pickingLearn = true }
        } header: {
            Text("2 · App groups")
        } footer: {
            Text("For the tests pick one or two apps in each, and make sure nothing is in both.")
        }
    }

    private var thresholds: some View {
        Section {
            Toggle("Count earlier use today", isOn: $includePast)
            Button("Start accuracy test (1, 5, 10, 15, 25 min)") {
                note = LabMonitoring.start(LabNames.accuracy, group: .fun, minutes: [1, 5, 10, 15, 25], label: "min", includePast: includePast)
                refresh()
            }
            Picker("Break-detection step", selection: $ladderStep) {
                Text("Every 1 min").tag(1)
                Text("Every 2 min").tag(2)
                Text("Every 5 min").tag(5)
            }
            Button("Start break-detection test (\(ladderSteps.count) steps)") {
                note = LabMonitoring.start(LabNames.ladder, group: .fun, minutes: ladderSteps, label: "step", includePast: includePast)
                refresh()
            }
            Button("Stop all tests", role: .destructive) {
                LabMonitoring.stopAll()
                refresh()
            }
            LabeledContent("Running", value: running.isEmpty ? "nothing" : running.joined(separator: ", "))
        } header: {
            Text("3 · Time thresholds (questions 1 and 2)")
        } footer: {
            Text("Both measure time in the Fun group. Leave \"Count earlier use\" off unless a test says otherwise.")
        }
    }

    /// One-minute steps for half an hour, two-minute for 40 minutes, five-minute for an hour.
    private var ladderSteps: [Int] {
        let count = ladderStep == 1 ? 30 : ladderStep == 2 ? 20 : 12
        return (1...count).map { $0 * ladderStep }
    }

    private var shields: some View {
        Section {
            LabeledContent("Lab shield", value: shieldOn ? "ON" : "off")
            LabeledContent("Block screen drawn", value: "\(shieldDraws) times")
            Button("Shield the Fun group now") {
                LabShields.apply()
                LabLog.add("app", "shield applied from the lab screen")
                refresh()
            }
            Button("Lift the shield") {
                LabShields.lift()
                LabLog.add("app", "shield lifted from the lab screen")
                refresh()
            }
            Picker("Main button tries", selection: $route) {
                Text("Close the app").tag("close")
                Text("Defer (redraw)").tag("defer")
                Text("Nothing").tag("none")
                Text("Open Spotter (iOS 26.5)").tag("openApp")
                Text("Open Spotter on ideas (iOS 26.5)").tag("openAppIdeas")
            }
            .onChange(of: route) { _, value in LabStore.shieldRoute = value }
            Toggle("Also post a notification", isOn: $notifies)
                .onChange(of: notifies) { _, value in
                    LabStore.shieldNotifies = value
                    if value {
                        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
                    }
                }
            Stepper("Learning time to earn: \(learnMinutes) min", value: $learnMinutes, in: 1...30)
            Button("Shield Fun, lift after \(learnMinutes) min of learning") {
                LabShields.apply()
                LabLog.add("app", "shield applied for the learning test")
                note = LabMonitoring.start(LabNames.learn, group: .learn, minutes: [learnMinutes], label: "learn", includePast: false)
                refresh()
            }
        } header: {
            Text("4 · Block screen (questions 4 and 5)")
        } footer: {
            Text("The block screen shows which route its main button will try.")
        }
    }

    private var review: some View {
        Section {
            NavigationLink("Last 7 days, per app") { LabReportScreen() }
            LabeledContent("Report wrote to shared storage", value: reportWrote)
        } header: {
            Text("5 · Usage review (question 6)")
        } footer: {
            Text("Drawn by Apple's private report extension. The line above shows whether it managed to pass a total out.")
        }
    }

    private var reportWrote: String {
        let at = LabGroup.defaults.double(forKey: "report.writtenAt")
        guard at > 0 else { return "no" }
        return "yes, \(Date(timeIntervalSince1970: at).formatted(date: .omitted, time: .shortened))"
    }

    private var directUsage: some View {
        Section {
            Toggle("Ask for live data", isOn: $usageLive)
            Button(readingUsage ? "Reading…" : "Read usage directly") {
                readingUsage = true
                Task {
                    if #available(iOS 26.4, *) {
                        usage = await LabUsageProbe.read(live: usageLive)
                    } else {
                        usage = LabUsageProbe.Result(summary: "Needs iOS 26.4 or later.")
                        LabLog.add("app", "direct usage read skipped: iOS is older than 26.4")
                    }
                    readingUsage = false
                }
            }
            .disabled(readingUsage)
            if let usage {
                Text(usage.summary).font(.footnote.monospaced())
                ForEach(usage.lines, id: \.self) { Text($0).font(.footnote) }
            }
        } header: {
            Text("6 · Direct usage reading (question 3)")
        } footer: {
            Text("Needs the status above to read approvedWithDataAccess. App names show here only; the log gets counts.")
        }
    }

    private var health: some View {
        Section {
            Toggle("Watch Health in the background", isOn: Binding(
                get: { healthOn },
                set: { on in Task { on ? await LabHealthProbe.shared.turnOn() : await LabHealthProbe.shared.turnOff() } }))
            Button("Mark: activity starting now") { LabLog.add("mark", "ACTIVITY START") }
            Button("Mark: activity finished now") { LabLog.add("mark", "ACTIVITY END") }
            Button("Read today's totals now") { Task { await LabHealthProbe.shared.readNow() } }
        } header: {
            Text("7 · Health timing (question 7)")
        } footer: {
            Text("Logs each time Health tells Spotter about new steps, exercise minutes or workouts, and how old they were.")
        }
    }

    private var remote: some View {
        Section {
            TextField("Family server address (https://…)", text: $serverAddress)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            LabeledContent("Setting on this phone", value: "\(remoteValue)")
            Picker("Send to", selection: $pushTarget) {
                Text("This phone").tag("")
                ForEach(store.family?.members.filter { $0.id != store.family?.me } ?? []) { member in
                    Text(member.name).tag(member.id)
                }
            }
            Picker("Push does", selection: $pushAction) {
                Text("Write a new setting").tag("setting")
                Text("Lift the shield").tag("lift")
                Text("Apply the shield").tag("shield")
            }
            Stepper("Send after \(pushDelay) s", value: $pushDelay, in: 0...300, step: 15)
            Button("Send silent push") {
                Task {
                    do {
                        let value = Int.random(in: 100...999)
                        try await FamilyClient().labPush(to: pushTarget.isEmpty ? nil : pushTarget, action: pushAction, value: value, delay: pushDelay)
                        LabLog.add("app", "asked server for silent push: action=\(pushAction) value=\(value) delay=\(pushDelay)s target=\(pushTarget.isEmpty ? "self" : "other")")
                        note = "Asked. It will be sent in \(pushDelay) seconds."
                    } catch {
                        LabLog.add("app", "silent push request failed: \(error.localizedDescription)")
                        note = "Push request failed: \(error.localizedDescription)"
                    }
                }
            }
        } header: {
            Text("8 · Remote changes (question 9)")
        } footer: {
            Text("Xcode builds don't know the family server's address, so enter it once. Both phones must be running the lab build and have joined the family.")
        }
    }

    private var logSection: some View {
        Section {
            if let url = LabLog.fileURL {
                ShareLink("Export the log", item: url)
            }
            Button("Add a note to the log: test starting") { LabLog.add("mark", "TEST START") }
            Button("Clear the log", role: .destructive) {
                LabLog.clear()
                refresh()
            }
            Text(log.isEmpty ? "Nothing logged yet." : log)
                .font(.caption2.monospaced())
                .textSelection(.enabled)
        } header: {
            Text("Log (newest first)")
        }
    }

    // MARK: Helpers

    private func count(_ selection: FamilyActivitySelection) -> Int {
        selection.applicationTokens.count + selection.categoryTokens.count + selection.webDomainTokens.count
    }

    private func refresh() {
        shieldOn = LabShields.isOn
        shieldDraws = LabStore.shieldDraws
        running = LabMonitoring.running
        remoteValue = LabStore.remoteValue
        log = LabLog.read().split(separator: "\n").suffix(60).reversed().joined(separator: "\n")
    }
}

/// The seven-day report, drawn by the report extension inside Apple's sandbox.
struct LabReportScreen: View {
    var body: some View {
        DeviceActivityReport(.labWeek, filter: filter)
            .navigationTitle("Last 7 days")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { LabLog.add("app", "usage report opened") }
    }

    private var filter: DeviceActivityFilter {
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: end)) ?? end
        return DeviceActivityFilter(segment: .daily(during: DateInterval(start: start, end: end)),
                                    users: .all, devices: .init([.iPhone, .iPad]))
    }
}
