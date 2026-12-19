import XCTest
@testable import Spotter

/// Checks the on-device brain: the library, the program builder, machine-busy alternatives,
/// re-ordering, progression targets and travel re-mapping.
final class SpotterTests: XCTestCase {
    private let library = ExerciseLibrary.shared

    private func makeGym(_ preset: GymPreset, kind: Gym.Kind = .home) -> Gym {
        var gym = Gym(name: preset.title, kind: kind)
        for type in preset.equipment { gym.add(type) }
        return gym
    }

    private func log(_ program: Program) {
        print("SPOTTER| \(program.name)")
        for day in program.days {
            let items = day.exercises.map { "\(library.name($0.exerciseID)) \($0.sets)x\($0.repMin)-\($0.repMax)" }
            print("SPOTTER|   \(day.name): " + items.joined(separator: "; "))
        }
    }

    func testLibraryLoadsWithPhotos() throws {
        XCTAssertEqual(library.all.count, 139)
        for exercise in library.all {
            XCTAssertEqual(exercise.images.count, 2, exercise.id)
            for image in exercise.images {
                XCTAssertNotNil(Bundle.main.url(forResource: image, withExtension: "jpg"), "missing photo \(image)")
            }
            XCTAssertFalse(exercise.instructions.isEmpty, exercise.id)
        }
        // Every strength equipment type has at least one exercise and a guide.
        for type in EquipmentType.allCases {
            XCTAssertFalse(type.guide.setup.isEmpty, type.rawValue)
            if !type.isCardio {
                XCTAssertFalse(library.exercises(using: type).isEmpty, "no exercises for \(type.rawValue)")
            }
        }
    }

    func testProgramsForEveryGymAndSchedule() {
        for preset in GymPreset.allCases {
            let gym = makeGym(preset)
            for experience in Experience.allCases {
                for goal in Goal.allCases {
                    for days in 2...6 {
                        var profile = Profile()
                        profile.experience = experience
                        profile.goal = goal
                        profile.daysPerWeek = days
                        profile.sessionMinutes = 60
                        let program = ProgramBuilder.build(profile: profile, gym: gym, library: library)
                        if goal == .buildMuscle && experience == .intermediate { log(program) }
                        XCTAssertEqual(program.days.count, max(days, 2))
                        XCTAssertEqual(Set(program.days.map(\.name)).count, program.days.count, "day names must be unique")
                        for day in program.days {
                            let ids = day.exercises.map(\.exerciseID)
                            XCTAssertGreaterThanOrEqual(ids.count, 4, "\(preset) \(days)d \(day.name)")
                            XCTAssertEqual(Set(ids).count, ids.count, "duplicate exercise in \(day.name)")
                            for id in ids {
                                let exercise = try! XCTUnwrap(library[id])
                                XCTAssertNotNil(exercise.equipment(in: gym.available), "\(id) not possible in \(preset)")
                                if experience == .beginner { XCTAssertLessThanOrEqual(exercise.difficulty, 2) }
                            }
                        }
                    }
                }
            }
        }
    }

    func testSessionLengthChangesExerciseCount() {
        var profile = Profile()
        profile.sessionMinutes = 30
        let short = ProgramBuilder.build(profile: profile, gym: makeGym(.commercial), library: library)
        profile.sessionMinutes = 90
        let long = ProgramBuilder.build(profile: profile, gym: makeGym(.commercial), library: library)
        XCTAssertEqual(short.days[0].exercises.count, 4)
        XCTAssertEqual(long.days[0].exercises.count, 8)
    }

    func testLimitationsAreRespected() {
        var profile = Profile()
        profile.experience = .advanced
        profile.goal = .getStronger
        profile.limitations = "Dodgy lower back"
        let program = ProgramBuilder.build(profile: profile, gym: makeGym(.commercial), library: library)
        let ids = Set(program.days.flatMap(\.exercises).map(\.exerciseID))
        XCTAssertFalse(ids.contains("Barbell_Deadlift"))
        XCTAssertFalse(ids.contains("Barbell_Squat"))
    }

    func testBusyMachineGivesAlternativesThatAvoidIt() throws {
        let gym = makeGym(.commercial)
        for exercise in library.available(in: gym.available) {
            let busy = Set(Coach.likelyBusy(for: exercise, available: gym.available))
            let options = Coach.alternatives(for: exercise, available: gym.available, busy: busy, excluding: [],
                                             experience: .intermediate, library: library)
            if exercise.pattern != .calf && exercise.pattern != .core {
                XCTAssertFalse(options.isEmpty, "no alternative for \(exercise.name)")
            }
            for option in options {
                XCTAssertNotEqual(option.exercise.id, exercise.id)
                XCTAssertTrue(busy.isDisjoint(with: option.equipment), "\(option.exercise.name) uses busy gear")
            }
        }
        let pulldown = try XCTUnwrap(library["Wide-Grip_Lat_Pulldown"])
        let options = Coach.alternatives(for: pulldown, available: gym.available, busy: [.latPulldown], excluding: [],
                                         experience: .beginner, library: library)
        print("SPOTTER| Lat pulldown busy -> " + options.map { "\($0.exercise.name) [\($0.reason)]" }.joined(separator: " | "))
        XCTAssertEqual(options.first?.exercise.pattern, .verticalPull)
    }

    func testReorderingFindsAnExerciseWithFreeEquipment() throws {
        let gym = makeGym(.commercial)
        let ids = ["Leg_Press", "Calf_Press_On_The_Leg_Press_Machine", "Seated_Leg_Curl", "Plank"]
        var session = WorkoutSession(dayName: "Test", gymID: gym.id, gymName: gym.name, exercises: ids.map {
            SessionExercise(exerciseID: $0, targetSets: 3, repMin: 8, repMax: 12, restSeconds: 60)
        })
        session.busy[EquipmentType.legPress.rawValue] = Date()
        // The leg press calf raise also needs the busy leg press, so the leg curl is next.
        XCTAssertEqual(Coach.nextFreeExercise(in: session, after: 0, available: gym.available, library: library), 2)
        // Reports expire.
        session.busy[EquipmentType.legPress.rawValue] = Date().addingTimeInterval(-3600)
        XCTAssertEqual(Coach.nextFreeExercise(in: session, after: 0, available: gym.available, library: library), 1)
    }

    func testProgressionTargets() throws {
        let exercise = try XCTUnwrap(library["Machine_Bench_Press"])
        let item = SessionExercise(exerciseID: exercise.id, targetSets: 3, repMin: 8, repMax: 12, restSeconds: 90)

        func session(_ sets: [(Double, Int, Effort)], daysAgo: Double) -> WorkoutSession {
            var done = item
            done.sets = sets.map { LoggedSet(weightKg: $0.0, reps: $0.1, effort: $0.2) }
            var session = WorkoutSession(dayName: "A", gymID: UUID(), gymName: "Gym", exercises: [done])
            session.startedAt = Date().addingTimeInterval(-daysAgo * 86400)
            session.endedAt = session.startedAt.addingTimeInterval(3000)
            return session
        }

        let first = Coach.target(for: item, exercise: exercise, sessions: [])
        XCTAssertNil(first.weightKg)

        let topped = Coach.target(for: item, exercise: exercise,
                                  sessions: [session([(40, 12, .moderate), (40, 12, .moderate), (40, 12, .hard)], daysAgo: 2)])
        XCTAssertEqual(topped.weightKg, 42.5)

        let cruising = Coach.target(for: item, exercise: exercise,
                                    sessions: [session([(40, 12, .easy), (40, 12, .easy), (40, 12, .easy)], daysAgo: 2)])
        XCTAssertEqual(cruising.weightKg, 45)

        let middle = Coach.target(for: item, exercise: exercise,
                                  sessions: [session([(40, 10, .hard), (40, 9, .hard), (40, 8, .maxed)], daysAgo: 2)])
        XCTAssertEqual(middle.weightKg, 40)
        XCTAssertEqual(middle.repGoal, 11)

        let tooHeavy = Coach.target(for: item, exercise: exercise,
                                    sessions: [session([(50, 6, .maxed), (50, 5, .maxed), (50, 4, .maxed)], daysAgo: 2)])
        XCTAssertEqual(tooHeavy.weightKg, 45)
        for target in [first, topped, cruising, middle, tooHeavy] { print("SPOTTER| target: \(target.headline) — \(target.detail)") }
    }

    func testTravelProgramMirrorsHomeProgram() {
        var profile = Profile()
        profile.experience = .intermediate
        profile.goal = .buildMuscle
        profile.daysPerWeek = 4
        profile.sessionMinutes = 60
        var home = ProgramBuilder.build(profile: profile, gym: makeGym(.commercial), library: library)
        home.nextDay = 2
        for preset in [GymPreset.hotel, .bodyweight] {
            let hotel = makeGym(preset, kind: .travel)
            let travel = ProgramBuilder.adapt(home, to: hotel, profile: profile, library: library)
            log(travel)
            XCTAssertEqual(travel.days.map(\.name), home.days.map(\.name))
            XCTAssertEqual(travel.nextDay, 2)
            for day in travel.days {
                XCTAssertGreaterThanOrEqual(day.exercises.count, 4, "\(preset) \(day.name)")
                XCTAssertEqual(Set(day.exercises.map(\.exerciseID)).count, day.exercises.count)
                for item in day.exercises {
                    XCTAssertNotNil(library[item.exerciseID]?.equipment(in: hotel.available))
                }
            }
        }
    }

    func testSavedDataRoundTrips() throws {
        var data = AppData()
        let gym = makeGym(.commercial)
        data.gyms = [gym]
        data.homeGymID = gym.id
        data.programs = [ProgramBuilder.build(profile: data.profile, gym: gym, library: library)]
        data.sessions = [WorkoutSession(dayName: "A", gymID: gym.id, gymName: gym.name, exercises: [])]
        data.sessions[0].busy["legPress"] = Date()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let copy = try decoder.decode(AppData.self, from: encoder.encode(data))
        XCTAssertEqual(copy.programs.first?.days.count, data.programs.first?.days.count)
        XCTAssertEqual(copy.gyms.first?.available, gym.available)
        // Older saves without newer fields must still load.
        let minimal = try decoder.decode(AppData.self, from: Data("{}".utf8))
        XCTAssertFalse(minimal.onboarded)
    }

    func testMusicStatsFindTheArtistThatGoesWithBetterSets() throws {
        let exercise = try XCTUnwrap(library["Machine_Bench_Press"])
        let loud = TrackInfo(title: "Loud", artist: "Loud Band", genre: "Rock", bpm: 150)
        let quiet = TrackInfo(title: "Quiet", artist: "Quiet Duo", genre: "Ambient", bpm: 70)
        var sessions: [WorkoutSession] = []
        for index in 0..<8 {
            var item = SessionExercise(exerciseID: exercise.id, targetSets: 4, repMin: 8, repMax: 12, restSeconds: 90)
            for set in 0..<4 {
                let track = set < 2 ? loud : quiet
                // Sets to the loud band are always two reps better.
                item.sets.append(LoggedSet(weightKg: 40, reps: set < 2 ? 11 : 9, effort: set < 2 ? .hard : .moderate, track: track))
            }
            var session = WorkoutSession(dayName: "A", gymID: UUID(), gymName: "Gym", exercises: [item])
            session.startedAt = Date().addingTimeInterval(Double(index - 10) * 86400)
            session.endedAt = session.startedAt.addingTimeInterval(3000)
            sessions.append(session)
        }
        let summary = MusicStats.summarise(sessions: sessions, library: library)
        XCTAssertTrue(summary.hasEnough)
        XCTAssertEqual(summary.artists.first?.name, "Loud Band")
        XCTAssertGreaterThan(try XCTUnwrap(summary.artists.first).edge, 0)
        XCTAssertLessThan(try XCTUnwrap(summary.artists.last).edge, 0)
        XCTAssertEqual(summary.genres.first?.name, "Rock")
        for line in MusicStats.coachLines(summary) { print("SPOTTER| music: \(line)") }
        // Sets logged before music tracking existed still load.
        let old = try JSONDecoder().decode(LoggedSet.self, from: Data(#"{"id":"00000000-0000-0000-0000-000000000001","weightKg":40,"reps":10,"effort":7,"at":0}"#.utf8))
        XCTAssertNil(old.track)
    }

    func testHeartRateIsTurnedIntoPeaksAndRecovery() throws {
        var item = SessionExercise(exerciseID: "Leg_Press", targetSets: 2, repMin: 8, repMax: 12, restSeconds: 90)
        let start = Date().addingTimeInterval(-3600)
        // Two sets, logged at 2:00 and 5:00.
        item.sets = [LoggedSet(weightKg: 100, reps: 10, effort: .hard, at: start.addingTimeInterval(120)),
                     LoggedSet(weightKg: 100, reps: 9, effort: .hard, at: start.addingTimeInterval(300))]
        var session = WorkoutSession(dayName: "A", gymID: UUID(), gymName: "Gym", exercises: [item])
        session.startedAt = start
        session.endedAt = start.addingTimeInterval(600)
        // Heart rate climbs to 150 as each set ends, then falls 1 bpm every 2 seconds down to 100.
        session.heart = stride(from: 0, to: 600, by: 5).map { t in
            let sinceSet = [120, 300].filter { $0 <= t }.map { t - $0 }.min()
            let bpm = sinceSet.map { max(150 - $0 / 2, 100) } ?? 100
            return HeartPoint(t: t, b: bpm)
        }
        HeartStats.annotate(&session)
        XCTAssertEqual(session.maxHeartRate, 150)
        XCTAssertEqual(session.exercises[0].sets[0].peakHR, 150)
        XCTAssertEqual(session.exercises[0].sets[0].recovery, 30)
        let history = HeartStats.history([session])
        XCTAssertEqual(history.count, 1)
        XCTAssertNil(history[0].recovery, "two sets is too few to average")
        // The demo data improves recovery week on week, which the trend should pick up.
        let demo = DemoData.make(library: library)
        let trend = try XCTUnwrap(HeartStats.recoveryTrend(HeartStats.history(demo.sessions)))
        XCTAssertGreaterThan(trend.recent, trend.before)
        for line in HeartStats.coachLines(demo.sessions, library: library) { print("SPOTTER| heart: \(line)") }
        // The watch messages survive a round trip.
        let message = LinkMessage(log: WatchSetLog(reps: 9, effort: 9))
        XCTAssertEqual(LinkMessage.decode(try XCTUnwrap(message.encoded()))?.log, message.log)
    }

    func testRecoveryScoreFollowsSleepHrvAndRestingHeartRate() throws {
        var health = HealthSnapshot()
        XCTAssertNil(Recovery.assess(health: health, sessions: []), "no data, no score")
        health.sleepLastNight = 8
        health.hrvLastNight = 55
        health.hrvBaseline = 48
        health.restingHeartRateToday = 55
        health.restingHeartRateBaseline = 58
        let fresh = try XCTUnwrap(Recovery.assess(health: health, sessions: []))
        XCTAssertEqual(fresh.level, .fresh)
        XCTAssertFalse(fresh.holdBack)

        health.sleepLastNight = 5
        health.hrvLastNight = 36
        health.restingHeartRateToday = 65
        let rundown = try XCTUnwrap(Recovery.assess(health: health, sessions: []))
        XCTAssertEqual(rundown.level, .rundown)
        XCTAssertLessThan(rundown.score, fresh.score)
        for line in Recovery.coachLines(rundown) { print("SPOTTER| recovery: \(line)") }

        // On a run-down day an earned weight increase is held back.
        let exercise = try XCTUnwrap(library["Machine_Bench_Press"])
        var item = SessionExercise(exerciseID: exercise.id, targetSets: 3, repMin: 8, repMax: 12, restSeconds: 90)
        item.sets = (0..<3).map { _ in LoggedSet(weightKg: 40, reps: 12, effort: .moderate) }
        var session = WorkoutSession(dayName: "A", gymID: UUID(), gymName: "Gym", exercises: [item])
        session.startedAt = Date().addingTimeInterval(-4 * 86400)
        session.endedAt = session.startedAt.addingTimeInterval(3000)
        item.sets = []
        XCTAssertEqual(Coach.target(for: item, exercise: exercise, sessions: [session], readiness: fresh).weightKg, 42.5)
        let held = Coach.target(for: item, exercise: exercise, sessions: [session], readiness: rundown)
        XCTAssertEqual(held.weightKg, 40)
        print("SPOTTER| held: \(held.headline) — \(held.detail)")
    }

    func testCalorieTargetsAndFoodTotals() throws {
        var profile = Profile()
        profile.weightKg = 80
        profile.heightCm = 180
        profile.age = 40
        let today = Calendar.current.startOfDay(for: Date())
        let energy = (1...7).map { back in
            DayEnergy(day: Calendar.current.date(byAdding: .day, value: -back, to: today)!, active: 500, resting: 1800)
        }
        profile.goal = .generalFitness
        let level = Nutrition.targets(profile: profile, settings: NutritionSettings(), energy: energy)
        XCTAssertEqual(level.maintenance, 2300)
        XCTAssertEqual(level.calories, 2300)
        XCTAssertEqual(level.protein, 144)
        profile.goal = .loseFat
        let cut = Nutrition.targets(profile: profile, settings: NutritionSettings(), energy: energy)
        XCTAssertEqual(cut.calories, 1770, "0.6% of 80 kg a week is a 528 kcal daily deficit")
        XCTAssertEqual(cut.protein, 160)
        XCTAssertEqual(Nutrition.targets(profile: profile, settings: NutritionSettings(manualCalorieTarget: 2000), energy: energy).calories, 2000)
        // No Health data yet: falls back to an estimate from body size rather than nothing.
        XCTAssertGreaterThan(Nutrition.targets(profile: profile, settings: NutritionSettings(), energy: []).calories, 1500)

        var entry = FoodEntry(name: "Lunch", items: [FoodItem(name: "A", calories: 300, protein: 20),
                                                      FoodItem(name: "B", calories: 201, protein: 5)])
        XCTAssertEqual(entry.calories, 501)
        entry.portion = 0.5
        XCTAssertEqual(entry.calories, 251)
        XCTAssertEqual(entry.protein, 13)

        // With body fat from the scales: protein comes from lean mass, the pace from body-fat level,
        // and a body-fat goal turns on a cut whatever the training goal says.
        profile.goal = .buildMuscle
        let scales = [BodyPoint(day: today, weightKg: 80, fatPct: 25)]
        let lean = Nutrition.targets(profile: profile, settings: NutritionSettings(targetBodyFat: 15), energy: energy, body: scales)
        XCTAssertEqual(lean.protein, 144, "2.4 g per kg of 60 kg lean mass")
        XCTAssertEqual(lean.fat, 64)
        XCTAssertEqual(lean.calories, 1730, "0.8% a week would be 704 kcal; capped at a quarter of burn")
        XCTAssertEqual(lean.carbs, (lean.calories - 144 * 4 - 64 * 9) / 4)
        XCTAssertNotNil(lean.projection)
        print("SPOTTER| targets: \(lean.explanation) \(lean.projection ?? "")")
        XCTAssertGreaterThan(Nutrition.targets(profile: profile, settings: NutritionSettings(), energy: energy, body: scales).calories, 2300,
                             "no body goal: the muscle-building surplus applies")

        let demo = DemoData.make(library: library)
        // Suggestions come from meals already logged and fit what's left of the day.
        let noon = Calendar.current.date(byAdding: .hour, value: 18, to: today)!
        let plan = MealPlanner.plan(food: demo.food, targets: Nutrition.targets(profile: demo.profile, settings: demo.nutrition,
                                    energy: demo.energy, body: demo.body, food: demo.food), now: noon)
        XCTAssertEqual(plan.meal, .dinner)
        XCTAssertEqual(plan.suggestions.first?.entry.name, "Salmon, potatoes and greens")
        XCTAssertLessThanOrEqual(plan.suggestions.first?.calories ?? 0, Int(Double(plan.budget) * 1.3))
        print("SPOTTER| plan: \(plan.headline) — \(plan.detail) -> " + plan.suggestions.map { "\($0.entry.name) [\($0.portionText), \($0.calories) kcal]" }.joined(separator: "; "))
        let history = Nutrition.history(food: demo.food, energy: demo.energy, profile: demo.profile)
        XCTAssertEqual(history.count, 14)
        XCTAssertNotNil(Nutrition.averageBalance(history))
        for line in Nutrition.coachLines(food: demo.food, energy: demo.energy, profile: demo.profile, settings: demo.nutrition) {
            print("SPOTTER| food: \(line)")
        }
    }

    func testSharedKeyAndUsageSummary() {
        // The repository copy carries no key; one is only written in by the TestFlight build.
        XCTAssertNil(BuiltInKey.value)
        let now = Date()
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: now)!
        let records = [
            UsageRecord(at: now, feature: "Food estimates", inputTokens: 2_000, outputTokens: 500, shared: true),
            UsageRecord(at: now, feature: "Food estimates", inputTokens: 2_000, outputTokens: 500, shared: true),
            UsageRecord(at: now, feature: "Coach chat", inputTokens: 10_000, outputTokens: 1_000, shared: false),
            UsageRecord(at: lastMonth, feature: "Program design", inputTokens: 50_000, outputTokens: 9_000, shared: true),
        ]
        let summary = UsageLog.summarise(records, month: now)
        XCTAssertEqual(summary.requests, 3)
        XCTAssertEqual(summary.cost, 0.096, accuracy: 0.0001)
        XCTAssertEqual(summary.sharedCost, 0.036, accuracy: 0.0001)
        XCTAssertEqual(summary.rows.first?.feature, "Coach chat")
    }

    func testKidsPointsRewardHabitsAndHonestLogging() {
        var data = AppData()
        data.mode = .kid
        let today = Calendar.current.startOfDay(for: Date())
        // A great day: every quest done.
        data.kidDays = [KidDay(day: today, steps: 11_000, activeMinutes: 65, sleepHours: 10, water: 5, playedOutside: true)]
        data.plates = (0..<4).map { index in
            PlateCheck(date: today.addingTimeInterval(Double(7 + index * 4) * 3600), title: "Plate \(index)",
                       groups: index < 3 ? [.vegetables, .protein] : [.sometimes])
        }
        XCTAssertEqual(KidGame.points(on: today, data: data), KidGame.maxPerDay)

        // A treat-only plate still earns the logging point: honesty is what's rewarded.
        var treats = AppData()
        treats.plates = [PlateCheck(date: today.addingTimeInterval(3600 * 15), title: "Ice cream", groups: [.sometimes])]
        XCTAssertEqual(KidGame.points(on: today, data: treats), 1)

        // Without a Watch, the active and sleep quests can be ticked by hand.
        var noWatch = AppData()
        noWatch.kidDays = [KidDay(day: today, steps: 5_000, bedOnTime: true, activeByHand: true)]
        XCTAssertEqual(KidGame.points(on: today, data: noWatch), 4 + 2 + 2)

        // Pocket money: 100 points is $10, capped at $15.
        let rewards = RewardSettings()
        XCTAssertEqual(KidGame.dollars(points: 100, rewards: rewards), 10)
        XCTAssertEqual(KidGame.dollars(points: 70, rewards: rewards), 7)
        XCTAssertEqual(KidGame.dollars(points: 147, rewards: rewards), 14.7, accuracy: 0.001)
        XCTAssertEqual(KidGame.dollars(points: 400, rewards: rewards), 15)

        let demo = DemoData.makeKid()
        let week = KidGame.weekPoints(starting: KidGame.weekStart(Date().addingTimeInterval(-7 * 86400)), data: demo)
        print("SPOTTER| kid demo: last week \(week) points = $\(KidGame.dollars(points: week, rewards: demo.rewards)), streak \(KidGame.streak(data: demo)), badges \(KidGame.badges(data: demo).filter(\.earned).map(\.title))")
        XCTAssertGreaterThan(week, 60)
        XCTAssertLessThanOrEqual(week, 7 * KidGame.maxPerDay)
    }

    func testGrownUpsSeeKidsProgressAndChallengesEarnBonuses() throws {
        // What a kid's phone shares adds up the same way the kid's own screens do.
        let kid = DemoData.makeKid()
        let summary = KidGame.summary(data: kid)
        XCTAssertEqual(summary.quests.count, 8)
        XCTAssertEqual(summary.pointsToday, KidGame.points(on: Date(), data: kid))
        XCTAssertEqual(summary.weekPoints, summary.weekDays.reduce(0, +))
        XCTAssertEqual(summary.weekDollars, KidGame.dollars(points: summary.weekPoints, rewards: kid.rewards))
        XCTAssertTrue(summary.hasWatch)
        XCTAssertFalse(summary.lastWeekPaid)
        // It survives the trip to the server and back.
        let sent = try JSONEncoder().encode(summary)
        XCTAssertEqual(try JSONDecoder().decode(KidSummary.self, from: sent), summary)
        // Nothing about what was eaten goes along: no food names, no energy figures.
        let text = String(decoding: sent, as: UTF8.self)
        XCTAssertFalse(text.contains("Weet-Bix"))
        XCTAssertFalse(text.lowercased().contains("calor"))
        print("SPOTTER| kid summary: \(summary.pointsToday) today, week \(summary.weekPoints) = $\(summary.weekDollars), level \(summary.level), \(summary.quests.filter(\.done).count) quests done")

        // A challenge is measured from the day's numbers, and its bonus is added on top of the quests.
        let today = Calendar.current.startOfDay(for: Date())
        var data = AppData()
        data.mode = .kid
        data.kidDays = [KidDay(day: today, steps: 6_000, activeMinutes: 45)]
        let steps = FamilyChallenge(id: "a", from: "dad", to: "kid", title: "8,000 steps", emoji: "👟", kind: "steps", target: 8_000,
                                    bonus: 2, day: FamilyClient.dayKey(), createdAt: 0, doneAt: nil)
        let base = KidGame.questPoints(on: today, data: data)
        XCTAssertEqual(KidGame.progress(of: steps, day: data.kidDays[0], questPoints: base), 0.75, accuracy: 0.001)
        var active = steps
        active.kind = "active"
        active.target = 45
        XCTAssertEqual(KidGame.progress(of: active, day: data.kidDays[0], questPoints: base), 1)
        data.kidBonuses = [KidBonus(id: "a", day: today, title: "8,000 steps", emoji: "👟", points: 2, from: "Dad")]
        XCTAssertEqual(KidGame.points(on: today, data: data), base + 2)
        XCTAssertEqual(KidGame.questPoints(on: today, data: data), base)

        // What the server sends a grown-up decodes, with the kids' progress and challenges.
        let family = DemoData.family(me: "dad")
        XCTAssertEqual(family.kids?.count, 2)
        XCTAssertNil(DemoData.family(me: "kid1").kids)
        XCTAssertEqual(DemoData.family(me: "kid1").challenges?.map(\.to), ["kid1"])
        let raw = #"{"me":"a","members":[],"days":{},"cheers":[],"quest":null,"kids":{"k":{"day":"2026-12-19","quests":[{"id":"active","title":"Get moving","emoji":"🏃","detail":"61 of 60","earned":4,"points":4,"progress":1}],"badges":[],"pointsToday":6,"bonusToday":0,"weekStart":"2026-12-14","weekPoints":64,"weekDollars":6.4,"weekDays":[10,12],"capDollars":15,"dollarsPer100":10,"lastWeekStart":"2026-12-07","lastWeekPoints":88,"lastWeekDollars":8.8,"lastWeekPaid":true,"level":3,"levelInto":20,"levelSize":150,"totalPoints":320,"streak":4,"stickers":0,"hasWatch":true,"sleepHours":null,"water":0,"goals":{"steps":10000,"activeMinutes":60,"sleepHours":9.5,"water":5},"updatedAt":1797673333358}},"challenges":[{"id":"c","from":"a","to":"k","title":"60 active minutes","emoji":"🎯","kind":"active","target":60,"bonus":5,"day":"2026-12-19","createdAt":1,"doneAt":null}]}"#
        let decoded = try JSONDecoder().decode(FamilySnapshot.self, from: Data(raw.utf8))
        XCTAssertEqual(decoded.kids?["k"]?.weekDollars, 6.4)
        XCTAssertEqual(decoded.kids?["k"]?.quests.first?.done, true)
        XCTAssertEqual(decoded.challenges?.first?.bonus, 5)

        // The sticker chest hands out new stickers until the book is full.
        XCTAssertFalse(["🦄"].contains(KidGame.nextSticker(owned: KidGame.stickerBook.filter { $0 != "🐉" })))
        XCTAssertEqual(KidGame.nextSticker(owned: KidGame.stickerBook.filter { $0 != "🐉" }), "🐉")
        XCTAssertEqual(Set(KidGame.stickerBook).count, KidGame.stickerBook.count)
    }

    func testFamilyQuestAddsEveryonesStepsThisWeek() throws {
        let family = DemoData.family(me: "dad")
        let quest = FamilyQuest.progress(family)
        var weeklyOnly = family
        weeklyOnly.quest = nil
        XCTAssertEqual(FamilyQuest.progress(weeklyOnly).targetSteps, 4 * 8_500 * 7)
        XCTAssertGreaterThan(quest.steps, 0)
        XCTAssertEqual(quest.steps, quest.contributions.map { $0.steps }.reduce(0, +))
        XCTAssertLessThanOrEqual(quest.km, quest.targetKm)
        // What the server sends decodes, including a day with fields missing.
        let raw = #"{"me":"a","members":[{"id":"a","name":"A","role":"kid","avatar":"🦊","lastSeen":1}],"days":{"a":{"2026-12-13":{"score":50,"steps":4000,"activeMinutes":20,"points":9,"streak":2,"headline":"9 points","updatedAt":5}}},"cheers":[]}"#
        let decoded = try JSONDecoder().decode(FamilySnapshot.self, from: Data(raw.utf8))
        XCTAssertEqual(decoded.days["a"]?["2026-12-13"]?.steps, 4000)
        XCTAssertTrue(decoded.members[0].isKid)
        // A goal the family set replaces the weekly walk and shows how long is left.
        let goal = try XCTUnwrap(family.quest)
        XCTAssertTrue(quest.isCustom)
        XCTAssertEqual(quest.title, goal.title)
        XCTAssertEqual(quest.km, 519.4)
        XCTAssertEqual(quest.targetKm, 1350)
        XCTAssertTrue(quest.note.contains("weeks to go"), quest.note)
        print("SPOTTER| goal: \(quest.title) \(quest.km)/\(quest.targetKm) km — \(quest.note)")
        var weekly = family
        weekly.quest = nil
        XCTAssertFalse(FamilyQuest.progress(weekly).isCustom)
        // Kids' saved profiles from before themes existed still load.
        let oldKid = try JSONDecoder().decode(KidProfile.self, from: Data(#"{"name":"A","age":8,"avatar":"🦊","parentPIN":"1234","stepsGoal":10000,"activeMinutesGoal":60,"sleepHoursGoal":9.5,"waterGoal":5}"#.utf8))
        XCTAssertNil(oldKid.theme)
        // A kid's day is scored out of the day's maximum points.
        XCTAssertNil(ServerConfig.url, "the repository copy has no server address")
    }

    func testInsightsAfterTraining() {
        let data = DemoData.make(library: library)
        let insights = Coach.insights(data: data, library: library)
        for insight in insights { print("SPOTTER| insight: \(insight.title) — \(insight.detail)") }
        XCTAssertFalse(insights.isEmpty)
    }
}
