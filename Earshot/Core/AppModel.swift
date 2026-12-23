import AVFoundation
import BackgroundTasks
import SwiftUI
import UIKit
import UserNotifications

/// The app's state and the pipeline that runs through the day:
/// listen → record engagements → transcribe on the phone → write notes with Claude → email the day pack.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    static let packTask = "earshot.daypack"

    /// Newest first.
    @Published var days: [DayLog] = []
    @Published var book = ContextBook() { didSet { if book != oldValue { save(book, to: bookFile) } } }
    @Published var settings = Settings() { didSet { if settings != oldValue { settingsChanged() } } }
    @Published var status = CaptureEngine.Status()
    /// What the pipeline is doing right now, e.g. "Transcribing the 10:42 conversation".
    @Published var activity: String?
    /// The latest problem worth showing.
    @Published var notice: String?
    @Published var selectedTab = 0
    @Published var pausedUntil: Date?
    /// The watch is recording by itself, so the phone is standing down.
    @Published var watchCapturing = false

    let demo: Bool
    let demoScreen: String?
    let engine: CaptureEngine
    var isForeground = true

    private let root: URL
    private var processing = false
    private var packing = false
    private var lastHeartbeat = Date.distantPast
    private var lastRetry = Date.distantPast
    private var rescueTask = UIBackgroundTaskIdentifier.invalid
    private var listeningSince: Date?
    private var sentState = LinkState()

    private var daysFolder: URL { root.appendingPathComponent("days") }
    private var transcriptFolder: URL { root.appendingPathComponent("transcripts") }
    private var bookFile: URL { root.appendingPathComponent("context.json") }
    private var settingsFile: URL { root.appendingPathComponent("settings.json") }

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        demo = arguments.contains("-demo")
        demoScreen = arguments.firstIndex(of: "-demoScreen").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("EarshotDemo-\(UUID().uuidString)")
                    : documents.appendingPathComponent("Earshot")
        engine = CaptureEngine(directory: root.appendingPathComponent("capture"), source: "phone")
        for folder in [daysFolder, transcriptFolder] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        if demo {
            settings = DemoData.settings
            book = DemoData.book
            days = DemoData.days
            status = CaptureEngine.Status(mode: .listening, hearing: true, level: -31, segmentOpen: true,
                                          segmentSpeech: 312, segmentStart: DemoData.time(15, 40))
            for (id, lines) in DemoData.transcripts { saveTranscript(lines, for: id) }
            selectedTab = ["today": 0, "conversation": 0, "pack": 0, "history": 1, "context": 2, "settings": 3][demoScreen ?? ""] ?? 0
            return
        }

        Log.start(in: root)
        Log.add("App started")
        settings = load(Settings.self, from: settingsFile) ?? Settings()
        book = load(ContextBook.self, from: bookFile) ?? ContextBook()
        let files = (try? FileManager.default.contentsOfDirectory(at: daysFolder, includingPropertiesForKeys: nil)) ?? []
        days = files.filter { $0.pathExtension == "json" }.compactMap { load(DayLog.self, from: $0) }.sorted { $0.key > $1.key }

        engine.onStatus = { [weak self] status in self?.received(status) }
        engine.onSegment = { [weak self] segment, _ in self?.ingest(segment) }
        engine.onNote = { Log.add($0) }
        engine.onTrouble = { [weak self] trouble in self?.microphoneTrouble(trouble) }
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    /// Run once when the app opens.
    func launch() async {
        guard !demo else { return }
        PhoneLink.shared.activate(model: self)
        housekeeping()
        let known = Set(days.flatMap(\.engagements).map { "\($0.id.uuidString).caf" })
        for (segment, _) in engine.orphans(excluding: known) { ingest(segment) }
        engine.recover()
        let waiting = days.flatMap(\.pending).count
        if waiting > 0 { Log.add("\(waiting) conversations waiting from earlier") }
        // Ask for speech recognition now, while the app is on screen, and fetch the speech model if needed.
        _ = await Transcriber.speechAllowed()
        try? await WorkCalendar.refresh()
        activity = "Checking the speech model"
        await Transcriber.prepare(language: settings.language)
        activity = nil
        await packIfDue()
        // The app has just been opened, so catch up on anything waiting whatever the battery setting.
        await processPending(force: true)
    }

    // MARK: - Days

    var todayKey: String { DayLog.key(for: Date()) }
    var today: DayLog { day(todayKey) ?? DayLog(key: todayKey) }
    func day(_ key: String) -> DayLog? { days.first { $0.key == key } }

    func mutateDay(_ key: String, _ change: (inout DayLog) -> Void) {
        var day = self.day(key) ?? DayLog(key: key)
        change(&day)
        if let index = days.firstIndex(where: { $0.key == key }) {
            days[index] = day
        } else {
            days.append(day)
            days.sort { $0.key > $1.key }
        }
        save(day, to: daysFolder.appendingPathComponent("\(key).json"))
    }

    func mutateEngagement(_ id: UUID, _ change: (inout Engagement) -> Void) {
        guard let day = days.first(where: { $0.engagements.contains { $0.id == id } }) else { return }
        mutateDay(day.key) { day in
            if let index = day.engagements.firstIndex(where: { $0.id == id }) { change(&day.engagements[index]) }
        }
    }

    func engagement(_ id: UUID) -> Engagement? {
        days.lazy.flatMap(\.engagements).first { $0.id == id }
    }

    func delete(_ engagement: Engagement) {
        removeAudio(for: engagement)
        try? FileManager.default.removeItem(at: transcriptFile(engagement.id))
        guard let day = days.first(where: { $0.engagements.contains { $0.id == engagement.id } }) else { return }
        mutateDay(day.key) { $0.engagements.removeAll { $0.id == engagement.id } }
    }

    func deleteDay(_ key: String) {
        day(key)?.engagements.forEach { engagement in
            removeAudio(for: engagement)
            try? FileManager.default.removeItem(at: transcriptFile(engagement.id))
        }
        days.removeAll { $0.key == key }
        try? FileManager.default.removeItem(at: daysFolder.appendingPathComponent("\(key).json"))
    }

    private func housekeeping() {
        guard settings.keepDays > 0,
              let cutoff = Calendar.current.date(byAdding: .day, value: -settings.keepDays, to: Date()) else { return }
        let oldest = DayLog.key(for: cutoff)
        for day in days where day.key < oldest { deleteDay(day.key) }
    }

    // MARK: - Listening

    func startListening() {
        guard !demo else { return }
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                notice = "Earshot needs the microphone. Allow it in Settings › Privacy & Security › Microphone."
                return
            }
            do {
                engine.configure(gate: settings.gate, logic: settings.segments)
                try engine.start()
                Log.add("Listening started")
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                listeningSince = Date()
                pausedUntil = nil
                notice = nil
                scheduleBackgroundWake()
            } catch {
                notice = "Couldn't start listening: \(error.localizedDescription)"
                Log.add("Couldn't start listening: \(error.localizedDescription)")
            }
        }
    }

    /// The microphone has gone quiet when it shouldn't have. Buys time in the background for the
    /// restart attempts, and if it's still quiet in two minutes, tells the owner.
    private func microphoneTrouble(_ trouble: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["earshot.deaf"])
        if rescueTask != .invalid {
            UIApplication.shared.endBackgroundTask(rescueTask)
            rescueTask = .invalid
        }
        guard trouble else {
            center.removeDeliveredNotifications(withIdentifiers: ["earshot.deaf"])
            return
        }
        rescueTask = UIApplication.shared.beginBackgroundTask(withName: "earshot.rescue") { [weak self] in
            guard let self, self.rescueTask != .invalid else { return }
            UIApplication.shared.endBackgroundTask(self.rescueTask)
            self.rescueTask = .invalid
        }
        let content = UNMutableNotificationContent()
        content.title = "Earshot has stopped listening"
        content.body = "Something else took the microphone and it hasn't come back. Open Earshot to start listening again."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 120, repeats: false)
        center.add(UNNotificationRequest(identifier: "earshot.deaf", content: content, trigger: trigger))
    }

    func stopListening() {
        if engine.mode != .off { Log.add("Listening stopped") }
        engine.stop()
        pausedUntil = nil
        listeningSince = nil
    }

    /// Stops recording but keeps the microphone session, so it can be resumed from the watch or by a timer.
    func pause(minutes: Int? = nil) {
        engine.pause()
        pausedUntil = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
    }

    func resume() {
        pausedUntil = nil
        switch engine.mode {
        case .paused: engine.resume()
        case .interrupted: engine.recover()
        case .off: startListening()
        case .listening: break
        }
    }

    /// Flags this moment as important. It's shown to the AI in the transcript at the time it happened.
    func mark() {
        guard !demo else { return }
        mutateDay(todayKey) { $0.markers.append(Date()) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func settingsChanged() {
        guard !demo else { return }
        save(settings, to: settingsFile)
        engine.configure(gate: settings.gate, logic: settings.segments)
    }

    private func received(_ new: CaptureEngine.Status) {
        if new.mode != status.mode { Log.add("Microphone: \(new.mode.rawValue)") }
        // In the background nothing is on screen, so only changes that matter are published.
        if isForeground || new.mode != status.mode || new.hearing != status.hearing || new.segmentOpen != status.segmentOpen {
            status = new
        }
        if Date().timeIntervalSince(lastHeartbeat) >= 20 { heartbeat() }
        pushState()
    }

    /// Runs every 20 seconds or so while the microphone is live. This is what lets the app do timed
    /// things (the evening day pack, ending a pause) without being opened.
    private func heartbeat() {
        lastHeartbeat = Date()
        if let until = pausedUntil, Date() >= until { resume() }

        let packTime = packTime(on: Date())
        // If a conversation is still going at pack time, the pack waits for it to end (up to 45 minutes)
        // rather than cutting it in two.
        let midConversation = status.segmentOpen && Date() < packTime.addingTimeInterval(45 * 60)
        if Date() >= packTime, !midConversation {
            Task {
                await packIfDue()
                // Past the day pack time with nothing left to send: stop for the night, unless the
                // owner deliberately started listening this evening.
                if settings.stopAfterPack, !packing, let since = listeningSince, since < packTime,
                   today.packedAt != nil || today.engagements.isEmpty, !status.segmentOpen {
                    stopListening()
                }
            }
        } else if Date().timeIntervalSince(lastRetry) > 300, shouldProcessNow, days.contains(where: { !$0.pending.isEmpty }) {
            lastRetry = Date()
            Task { await processPending() }
        }
    }

    private func pushState() {
        let state = LinkState(mode: status.mode.rawValue, hearing: status.hearing,
                              engagements: today.kept.count, items: today.items.count)
        guard state != sentState else { return }
        sentState = state
        PhoneLink.shared.send(state)
    }

    // MARK: - Pipeline

    /// A finished recording arrives (from this phone's microphone or from the watch).
    func ingest(_ segment: CapturedSegment) {
        guard engagement(segment.id) == nil else { return }
        // Anything heard after today's pack has gone out belongs in tomorrow's.
        var key = DayLog.key(for: segment.start)
        if day(key)?.packedAt != nil, let next = Calendar.current.date(byAdding: .day, value: 1, to: segment.start) {
            key = DayLog.key(for: next)
        }
        let engagement = Engagement(id: segment.id, start: segment.start, end: segment.end,
                                    speechSeconds: segment.speechSeconds, source: segment.source,
                                    audioFile: segment.fileName, segment: segment)
        mutateDay(key) { $0.engagements.append(engagement) }
        Log.add("Conversation recorded by \(segment.source): \(Int(segment.speechSeconds)) s of speech")
        if shouldProcessNow { Task { await processPending() } }
    }

    /// Whether to transcribe and analyse now, according to the owner's battery preference.
    var shouldProcessNow: Bool {
        switch settings.processing {
        case .asIGo: return !ProcessInfo.processInfo.isLowPowerModeEnabled
        case .charging:
            let state = UIDevice.current.batteryState
            return state == .charging || state == .full
        case .endOfDay: return false
        }
    }

    /// Works through everything recorded but not yet turned into notes, oldest first.
    func processPending(force: Bool = false) async {
        guard !processing, !demo else { return }
        processing = true
        let background = UIApplication.shared.beginBackgroundTask(withName: "earshot.process")
        defer {
            processing = false
            activity = nil
            UIApplication.shared.endBackgroundTask(background)
        }
        var tried = Set<UUID>()
        while let next = days.flatMap(\.pending)
            .filter({ !tried.contains($0.id) && (force ? $0.attempts < 50 : $0.attempts < 4) })
            .min(by: { $0.start < $1.start }) {
            tried.insert(next.id)
            guard await process(next.id) else { break }
        }
    }

    /// Takes one engagement as far as it will go. Returns false if there's no point trying the others
    /// right now (offline, no API key).
    private func process(_ id: UUID) async -> Bool {
        guard var current = engagement(id) else { return true }
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        let label = "the \(clock.string(from: current.start)) conversation"

        if current.status == .recorded {
            activity = "Transcribing \(label)"
            let url = engine.directory.appendingPathComponent(current.audioFile ?? "\(id.uuidString).caf")
            do {
                Log.add("Transcribing \(label) (\(Int(current.speechSeconds)) s, app \(isForeground ? "open" : "in background"))")
                let pieces = try await Transcriber.transcribe(url: url, language: settings.language, vocabulary: book.vocabulary) { step in
                    Task { @MainActor in
                        if self.activity?.hasPrefix("Transcribing") == true { self.activity = "Transcribing \(label) · \(step)" }
                    }
                }
                let lines = Transcriber.lines(from: pieces, segment: current.segment, fallbackStart: current.start)
                let words = lines.reduce(0) { $0 + $1.text.split(separator: " ").count }
                saveTranscript(lines, for: id)
                if !settings.keepAudio { removeAudio(for: current) }
                let keepAudio = settings.keepAudio
                mutateEngagement(id) {
                    $0.words = words
                    // A handful of words is a passing remark or noise, not a conversation.
                    $0.status = words < 15 ? .skipped : .transcribed
                    $0.segment = nil
                    $0.error = nil
                    $0.attempts = 0
                    if !keepAudio { $0.audioFile = nil }
                }
            } catch {
                mutateEngagement(id) {
                    $0.error = "Couldn't transcribe this yet. \(error.localizedDescription)"
                    $0.attempts += 1
                }
                return true
            }
            guard let updated = engagement(id) else { return true }
            current = updated
        }

        guard current.status == .transcribed else { return true }
        guard Keychain.claudeKey != nil else {
            mutateEngagement(id) { $0.error = Analyst.AnalystError.noKey.localizedDescription }
            return false
        }
        activity = "Writing notes for \(label)"
        let lines = transcript(for: id)
        guard let dayKey = days.first(where: { $0.engagements.contains { $0.id == id } })?.key, let day = day(dayKey) else { return true }
        try? await WorkCalendar.refresh()
        let calendar = WorkCalendar.lines(from: current.start, to: current.end)
            + (settings.useCalendar ? CalendarContext.events(from: current.start, to: current.end) : [])
        let markers = day.markers.filter { $0 >= current.start.addingTimeInterval(-60) && $0 <= current.end.addingTimeInterval(60) }
        let previous = day.kept.last { $0.end <= current.start && current.start.timeIntervalSince($0.end) < 600 }
        let earlier = previous.map { "\($0.title). \($0.summary)" } ?? ""
        do {
            let notes = try await Analyst().notes(lines: lines, book: book, calendar: calendar, markers: markers,
                                                  earlier: earlier, source: current.source)
            Log.add("Notes written for \(label): \(notes.relevant ? "\(notes.items.count) notes" : "nothing worth keeping")")
            let learned = book.apply(notes.contextUpdates, at: current.start)
            mutateDay(dayKey) { day in
                day.learned.append(contentsOf: learned)
                guard let index = day.engagements.firstIndex(where: { $0.id == id }) else { return }
                day.engagements[index].error = nil
                guard notes.relevant else {
                    day.engagements[index].status = .skipped
                    return
                }
                day.engagements[index].status = .done
                day.engagements[index].title = notes.title
                day.engagements[index].summary = notes.summary
                day.engagements[index].people = notes.people
                day.engagements[index].calendarEvent = calendar.first ?? ""
                day.engagements[index].items = notes.items.compactMap { item in
                    guard let kind = NoteKind(rawValue: item.kind) else { return nil }
                    return NoteItem(kind: kind, text: item.text, owner: item.owner, counterparty: item.counterparty,
                                    due: item.due, quote: item.quote, confidence: item.confidence)
                }
            }
            return true
        } catch let error as Analyst.AnalystError {
            Log.add("Notes failed for \(label): \(error.localizedDescription)")
            mutateEngagement(id) {
                $0.error = error.localizedDescription
                $0.attempts += error.isTemporary ? 1 : 100
            }
            return !error.isTemporary
        } catch {
            // Almost always no network. Leave it and try again later.
            Log.add("Notes couldn't be requested for \(label): \(error.localizedDescription)")
            mutateEngagement(id) { $0.error = "Waiting for a connection to write notes." }
            return false
        }
    }

    /// Run an engagement through again (after fixing a key, or to redo notes with a better context book).
    func retry(_ engagement: Engagement) {
        mutateEngagement(engagement.id) {
            $0.attempts = 0
            $0.error = nil
            if $0.status == .done || $0.status == .skipped, $0.words > 0 {
                $0.status = .transcribed
                $0.items = []
            }
        }
        Task { await processPending(force: true) }
    }

    // MARK: - Day pack

    func packTime(on date: Date) -> Date {
        Calendar.current.date(bySettingHour: settings.packHour, minute: settings.packMinute, second: 0, of: date) ?? date
    }

    /// Sends any day pack that's due: today's once the pack time has passed, and earlier days that were missed.
    func packIfDue() async {
        guard !demo else { return }
        let now = Date()
        for day in days.reversed() where day.packedAt == nil && !day.engagements.isEmpty {
            let due = day.key < todayKey || (day.key == todayKey && now >= packTime(on: now))
            let triedRecently = day.lastPackAttempt.map { now.timeIntervalSince($0) < 900 } ?? false
            if due && !triedRecently { await pack(day.key, manual: false) }
        }
    }

    /// Finishes off the day's notes, writes the overview and emails the pack.
    func pack(_ key: String, manual: Bool) async {
        guard !packing, !demo else { return }
        packing = true
        let background = UIApplication.shared.beginBackgroundTask(withName: "earshot.pack")
        defer {
            packing = false
            activity = nil
            UIApplication.shared.endBackgroundTask(background)
        }

        if key == todayKey {
            // Close whatever is being recorded so it's included.
            engine.flush()
            try? await Task.sleep(for: .milliseconds(500))
        }
        mutateDay(key) { $0.lastPackAttempt = Date() }
        Log.add("Day pack for \(key): starting (\(manual ? "asked for" : "automatic"))")
        var waited = 0
        while processing, waited < 300 {
            try? await Task.sleep(for: .seconds(1))
            waited += 1
        }
        await processPending(force: true)

        guard let day = day(key), !day.engagements.isEmpty else { return }
        if !day.kept.isEmpty, Keychain.claudeKey != nil {
            activity = "Writing the day's overview"
            do {
                let result = try await Analyst().overview(of: day, book: book)
                let learned = book.apply(result.contextUpdates, at: day.date)
                mutateDay(key) {
                    $0.overview = DayOverview(headline: result.headline, summary: result.summary, priorities: result.priorities,
                                              followUps: result.followUps, openQuestions: result.openQuestions)
                    $0.learned.append(contentsOf: learned)
                }
            } catch {
                notice = "Couldn't write the day's overview: \(error.localizedDescription)"
                Log.add("Day overview failed: \(error.localizedDescription)")
            }
        }

        guard let finished = self.day(key) else { return }
        let rendered = DayPack.render(finished)
        if Mailer.isSetUp(settings) {
            activity = "Sending the day pack"
            do {
                try await Mailer.send(subject: rendered.subject, html: rendered.html, text: rendered.text, settings: settings)
                mutateDay(key) {
                    $0.packedAt = Date()
                    $0.emailed = true
                }
                Log.add("Day pack emailed: \(finished.kept.count) conversations, \(finished.items.count) notes, \(finished.pending.count) still waiting")
                notify("Day pack sent", "\(finished.kept.count) conversations, \(finished.items.count) notes. It's in your inbox.")
            } catch {
                notice = "The day pack couldn't be emailed: \(error.localizedDescription)"
                Log.add("Day pack email failed: \(error.localizedDescription)")
                if manual { mutateDay(key) { $0.lastPackAttempt = nil } }
                notify("Day pack not sent", error.localizedDescription)
            }
        } else {
            mutateDay(key) { $0.packedAt = Date() }
            Log.add("Day pack ready, but email isn't set up")
            notify("Day pack ready", "Open Earshot to read or share it. Set up email in Settings to have it sent.")
        }
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Asks iOS to wake the app around the day pack time, in case it isn't running then.
    func scheduleBackgroundWake() {
        guard !demo else { return }
        var time = packTime(on: Date())
        if time <= Date() { time = Calendar.current.date(byAdding: .day, value: 1, to: time) ?? time }
        let request = BGAppRefreshTaskRequest(identifier: Self.packTask)
        request.earliestBeginDate = time
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: - Files

    func transcriptFile(_ id: UUID) -> URL { transcriptFolder.appendingPathComponent("\(id.uuidString).json") }
    func transcript(for id: UUID) -> [TranscriptLine] { load([TranscriptLine].self, from: transcriptFile(id)) ?? [] }
    private func saveTranscript(_ lines: [TranscriptLine], for id: UUID) { save(lines, to: transcriptFile(id)) }

    private func removeAudio(for engagement: Engagement) {
        let url = engine.directory.appendingPathComponent("\(engagement.id.uuidString).caf")
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: CaptureEngine.sidecar(for: url))
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    private func save<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? Self.encoder.encode(value) else { return }
        // Notes must be writable while the phone is locked in a pocket.
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }
}
