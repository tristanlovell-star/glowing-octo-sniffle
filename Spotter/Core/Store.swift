import Foundation
import SwiftUI
import UIKit

/// The single source of truth. Everything is saved to one JSON file in Application Support;
/// photos are JPEG files alongside it.
@MainActor
final class AppStore: ObservableObject {
    @Published var data: AppData {
        didSet { scheduleSave() }
    }

    /// Which tab is showing (0 Today, 1 Program, 2 Progress, 3 Coach, 4 Equipment). Not saved.
    @Published var selectedTab = 0
    /// The latest picture of the family from the server. Not saved.
    @Published var family: FamilySnapshot?
    @Published var familyError: String?
    /// Cheers that arrived since the app was last open, to announce once.
    @Published var newCheers: [FamilyCheer] = []
    @Published var showFamily = false
    /// Something for a kid's screen to celebrate with confetti. Not saved.
    @Published var kidCelebration: Celebration?
    /// An adult's steps and active minutes today, from Apple Health, for the family board.
    @Published var todaySteps = 0
    @Published var todayActiveMinutes = 0
    /// Whether the equipment guide is showing (it opens from the Today screen). Not saved.
    @Published var showEquipment = false
    /// A question queued up for the coach from elsewhere in the app. Not saved.
    @Published var coachDraft: CoachDraft?

    struct CoachDraft: Equatable {
        var text: String
        var photoFile: String?
    }

    let library = ExerciseLibrary.shared
    private var saveTask: Task<Void, Never>?
    /// False in demo mode, so sample data never overwrites the real file.
    private let persists: Bool
    /// The screen requested with `-demoScreen` when launched in demo mode.
    let demoScreen: String?

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-demo") {
            persists = false
            let screen = arguments.firstIndex(of: "-demoScreen").flatMap { index in
                arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
            }
            demoScreen = screen
            var demo = DemoData.make()
            if screen == "onboarding" { demo = AppData() }
            data = demo
            applyDemoScreen(screen)
            return
        }
        persists = true
        demoScreen = nil
        if let raw = try? Data(contentsOf: Self.fileURL) {
            if let decoded = try? Self.decoder.decode(AppData.self, from: raw) {
                data = decoded
            } else {
                // Never silently throw away a file we can't read: keep it beside the new one.
                let stamp = Int(Date().timeIntervalSince1970)
                try? raw.write(to: Self.folder.appendingPathComponent("spotter-unreadable-\(stamp).json"))
                data = AppData()
            }
        } else {
            data = AppData()
        }
    }

    // MARK: Persistence

    nonisolated private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Spotter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated private static var fileURL: URL { folder.appendingPathComponent("spotter.json") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.saveNow()
        }
    }

    func saveNow() {
        guard persists else { return }
        guard let raw = try? Self.encoder.encode(data) else { return }
        try? raw.write(to: Self.fileURL, options: .atomic)
    }

    private func applyDemoScreen(_ screen: String?) {
        let tabs = ["today": 0, "program": 1, "food": 2, "progress": 3, "coach": 4]
        if let screen, let tab = tabs[screen] { selectedTab = tab }
        if screen == "equipment" { showEquipment = true }
        if screen == "family" || screen == "kidfamily" || screen == "parentview" {
            if screen == "kidfamily" { data = DemoData.makeKid() }
            family = DemoData.family(me: data.mode == .kid ? "kid1" : "dad")
            data.familyLink = FamilyLink(memberID: family?.me ?? "", name: "Sam", avatar: "🧔")
            if screen == "kidfamily" { selectedTab = 3 } else { showFamily = true }
        }
        if let screen, screen.hasPrefix("kid"), screen != "kidfamily" {
            data = DemoData.makeKid()
            let kidTabs = ["kid": 0, "kidplate": 1, "kidrewards": 2, "kidparty": 0]
            if screen == "kidparty" { data.kid.theme = KidTheme.ocean.rawValue }
            if screen == "kid" {
                // A challenge from a grown-up, and a space theme to show the moving background.
                data.kid.theme = KidTheme.space.rawValue
                family = DemoData.family(me: "kid1")
                data.familyLink = FamilyLink(memberID: "kid1", name: "Alex", avatar: "🦊")
            }
            selectedTab = kidTabs[screen] ?? 0
        }
        if screen == "travel" {
            var hotel = Gym(name: "Hotel gym, Sydney", kind: .travel)
            for type in GymPreset.hotel.equipment { hotel.add(type) }
            upsert(hotel)
            data.activeGymID = hotel.id
            buildProgram(for: hotel)
            selectedTab = 1
        }
        if ["workout", "busy", "detail"].contains(screen ?? ""), let program = activeProgram, let day = program.upcomingDay {
            startWorkout(day: day, program: program)
            MusicController.shared.showDemo()
            if let first = data.activeSession?.exercises.first {
                data.activeSession?.exercises[0].sets = [
                    LoggedSet(weightKg: 40, reps: first.repMax, effort: .moderate),
                ]
            }
        }
    }

    // MARK: Photos

    nonisolated static func photoURL(_ file: String) -> URL { folder.appendingPathComponent(file) }

    /// Saves a downscaled JPEG and returns its file name.
    nonisolated static func savePhoto(_ jpeg: Data) -> String {
        let name = UUID().uuidString + ".jpg"
        try? jpeg.write(to: photoURL(name), options: .atomic)
        return name
    }

    nonisolated static func loadPhoto(_ file: String?) -> UIImage? {
        guard let file, let raw = try? Data(contentsOf: photoURL(file)) else { return nil }
        return UIImage(data: raw)
    }

    nonisolated static func photoData(_ file: String?) -> Data? {
        guard let file else { return nil }
        return try? Data(contentsOf: photoURL(file))
    }

    // MARK: Gyms

    var activeGym: Gym? {
        data.gyms.first { $0.id == data.activeGymID } ?? homeGym
    }

    var homeGym: Gym? {
        data.gyms.first { $0.id == data.homeGymID }
    }

    var isTravelling: Bool { activeGym?.kind == .travel }

    func upsert(_ gym: Gym) {
        if let index = data.gyms.firstIndex(where: { $0.id == gym.id }) {
            data.gyms[index] = gym
        } else {
            data.gyms.append(gym)
        }
    }

    func endTravel() {
        data.activeGymID = data.homeGymID
    }

    func askCoach(_ text: String, photoFile: String? = nil) {
        coachDraft = CoachDraft(text: text, photoFile: photoFile)
        showEquipment = false
        selectedTab = 4
    }

    func resetEverything() {
        // Never leave apps blocked by a coach that no longer has a screen to manage it.
        ScreenCoach.shared.stopEverything()
        Keychain.apiKey = nil
        data = AppData()
    }

    // MARK: Programs

    /// The program for the gym you're in right now.
    var activeProgram: Program? {
        guard let gym = activeGym else { return nil }
        return data.programs.last { $0.gymID == gym.id }
    }

    var homeProgram: Program? {
        guard let id = data.homeGymID else { return nil }
        return data.programs.last { $0.gymID == id }
    }

    func setProgram(_ program: Program) {
        data.programs.removeAll { $0.gymID == program.gymID }
        data.programs.append(program)
    }

    func updateProgram(_ id: UUID, _ change: (inout Program) -> Void) {
        guard let index = data.programs.firstIndex(where: { $0.id == id }) else { return }
        change(&data.programs[index])
    }

    /// Builds the on-device program for a gym and makes it current.
    @discardableResult
    func buildProgram(for gym: Gym) -> Program {
        let program: Program
        if gym.kind == .travel, let home = homeProgram {
            program = ProgramBuilder.adapt(home, to: gym, profile: data.profile, library: library)
        } else {
            program = ProgramBuilder.build(profile: data.profile, gym: gym, library: library)
        }
        setProgram(program)
        return program
    }

    // MARK: Workouts

    func startWorkout(day: ProgramDay, program: Program) {
        guard let gym = activeGym else { return }
        let items = day.exercises.map {
            SessionExercise(exerciseID: $0.exerciseID, targetSets: $0.sets, repMin: $0.repMin, repMax: $0.repMax,
                            restSeconds: $0.restSeconds, note: $0.note)
        }
        data.activeSession = WorkoutSession(programID: program.id, dayName: day.name, gymID: gym.id,
                                            gymName: gym.name, exercises: items)
        if persists, data.healthEnabled, let started = data.activeSession?.startedAt {
            Task { await WorkoutHealth.begin(at: started, store: self) }
        }
    }

    func finishWorkout(overallEffort: Int, notes: String) -> WorkoutSession? {
        guard var session = data.activeSession else { return nil }
        session.endedAt = Date()
        session.overallEffort = overallEffort
        session.notes = notes
        HeartStats.annotate(&session)
        data.sessions.append(session)
        data.activeSession = nil
        if let programID = session.programID {
            updateProgram(programID) { program in
                if !program.days.isEmpty { program.nextDay = (program.nextDay + 1) % program.days.count }
            }
            // Keep the home program in step while travelling, so you resume where you left off.
            if isTravelling, let home = homeProgram, home.id != programID {
                updateProgram(home.id) { program in
                    if !program.days.isEmpty { program.nextDay = (program.nextDay + 1) % program.days.count }
                }
            }
        }
        saveNow()
        return session
    }

    func discardWorkout() {
        data.activeSession = nil
        LiveWorkout.shared.discard()
        WatchBridge.shared.finish(save: false)
    }

    func updateSession(_ id: UUID, _ change: (inout WorkoutSession) -> Void) {
        guard let index = data.sessions.firstIndex(where: { $0.id == id }) else { return }
        change(&data.sessions[index])
    }

    var completedSessions: [WorkoutSession] {
        data.sessions.filter { $0.endedAt != nil }.sorted { $0.startedAt > $1.startedAt }
    }

    /// Today's recovery read from Apple Health and recent training.
    var readiness: Readiness? {
        Recovery.assess(health: data.health, sessions: data.sessions)
    }

    // MARK: Kids mode

    /// Today's habit record, created on first use.
    var kidToday: KidDay {
        let today = Calendar.current.startOfDay(for: Date())
        return data.kidDays.first { Calendar.current.isDate($0.day, inSameDayAs: today) } ?? KidDay(day: today)
    }

    func updateKidDay(_ change: (inout KidDay) -> Void) {
        let today = Calendar.current.startOfDay(for: Date())
        if let index = data.kidDays.firstIndex(where: { Calendar.current.isDate($0.day, inSameDayAs: today) }) {
            change(&data.kidDays[index])
        } else {
            var day = KidDay(day: today)
            change(&day)
            data.kidDays.append(day)
        }
    }

    var platesToday: [PlateCheck] {
        data.plates.filter { Calendar.current.isDateInToday($0.date) }.sorted { $0.date < $1.date }
    }

    // MARK: Food

    var nutritionTargets: Nutrition.Targets {
        Nutrition.targets(profile: data.profile, settings: data.nutrition, energy: data.energy,
                          body: data.body, food: data.food)
    }

    func saveFood(_ entry: FoodEntry) {
        if let index = data.food.firstIndex(where: { $0.id == entry.id }) {
            data.food[index] = entry
        } else {
            data.food.append(entry)
        }
    }

    func deleteFood(_ entry: FoodEntry) {
        data.food.removeAll { $0.id == entry.id }
    }

    // MARK: Coach context

    /// A plain-text briefing about the user for the AI coach.
    func coachContext() -> String {
        var lines: [String] = []
        let p = data.profile
        lines.append("PROFILE")
        if !p.name.isEmpty { lines.append("Name: \(p.name)") }
        if let age = p.age { lines.append("Age: \(age)") }
        if let w = p.weightKg { lines.append(String(format: "Weight: %.1f kg", w)) }
        if let h = p.heightCm { lines.append(String(format: "Height: %.0f cm", h)) }
        lines.append("Experience: \(p.experience.title). Goal: \(p.goal.title).")
        lines.append("Plan: \(p.daysPerWeek) sessions a week, about \(p.sessionMinutes) minutes each.")
        if !p.limitations.isEmpty { lines.append("Injuries / limitations: \(p.limitations)") }
        if !p.about.isEmpty { lines.append("In their words: \(p.about)") }

        if let health = data.health, !health.summaryLines.isEmpty {
            lines.append("\nAPPLE HEALTH")
            lines.append(contentsOf: health.summaryLines)
        }

        let recovery = Recovery.coachLines(readiness)
        if !recovery.isEmpty {
            lines.append("\nRECOVERY TODAY")
            lines.append(contentsOf: recovery)
        }

        if let gym = activeGym {
            lines.append("\nCURRENT GYM: \(gym.name)\(gym.kind == .travel ? " (travelling — temporary)" : "")")
            lines.append("Equipment: " + gym.equipment.map { item in
                item.label.isEmpty ? item.type.displayName : "\(item.type.displayName) (\(item.label))"
            }.joined(separator: "; "))
        }

        if let program = activeProgram {
            lines.append("\nCURRENT PROGRAM: \(program.name)")
            for day in program.days {
                let items = day.exercises.map { "\(library.name($0.exerciseID)) \($0.sets)x\($0.repMin)-\($0.repMax)" }
                lines.append("\(day.name): " + items.joined(separator: ", "))
            }
        }

        let heartLines = HeartStats.coachLines(data.sessions, library: library)
        if !heartLines.isEmpty {
            lines.append("\nHEART RATE FROM APPLE WATCH (hrNNN after a set in the log is its peak heart rate)")
            lines.append(contentsOf: heartLines)
        }

        let nutrition = Nutrition.coachLines(food: data.food, energy: data.energy, profile: p, settings: data.nutrition,
                                             body: data.body)
        if !nutrition.isEmpty {
            lines.append("\nBODY COMPOSITION AND FOOD")
            lines.append(contentsOf: nutrition)
        }

        let music = MusicStats.coachLines(MusicStats.summarise(sessions: data.sessions, library: library))
        if !music.isEmpty {
            lines.append("\nMUSIC AND PERFORMANCE (each set scored against their previous best on that exercise)")
            lines.append(contentsOf: music)
        }

        let recent = completedSessions.prefix(8)
        if !recent.isEmpty {
            lines.append("\nRECENT SESSIONS (newest first; weight kg x reps @ effort where 6=easy, 7=solid, 9=hard, 10=max)")
            let formatter = DateFormatter()
            formatter.dateFormat = "EEE d MMM"
            for session in recent {
                var header = "\(formatter.string(from: session.startedAt)) — \(session.dayName) at \(session.gymName), \(session.durationMinutes) min"
                if let effort = session.overallEffort { header += ", overall effort \(effort)/10" }
                if let hr = session.averageHeartRate { header += String(format: ", avg HR %.0f", hr) }
                if let peak = session.maxHeartRate { header += String(format: ", peak HR %.0f", peak) }
                if let energy = session.activeEnergy { header += String(format: ", %.0f kcal", energy) }
                lines.append(header)
                for item in session.exercises {
                    if item.skipped && item.sets.isEmpty {
                        lines.append("  \(library.name(item.exerciseID)): skipped")
                        continue
                    }
                    let sets = item.sets.map { set in
                        "\(Coach.format(set.weightKg))x\(set.reps)@\(set.effort.rawValue)" + (set.peakHR.map { " hr\($0)" } ?? "")
                    }.joined(separator: " ")
                    var line = "  \(library.name(item.exerciseID)): \(sets)"
                    if let replaced = item.replacedExerciseID { line += " (swapped in for \(library.name(replaced)))" }
                    lines.append(line)
                }
                if !session.notes.isEmpty { lines.append("  Notes: \(session.notes)") }
            }
        }
        return lines.joined(separator: "\n")
    }
}

extension UIImage {
    /// JPEG data no larger than `maxEdge` on its long side: small enough to store and to send to the AI coach.
    func downscaledJPEG(maxEdge: CGFloat = 1400, quality: CGFloat = 0.72) -> Data? {
        let longest = max(size.width, size.height)
        let scale = longest > maxEdge ? maxEdge / longest : 1
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: quality)
    }
}
