import Foundation

/// Sample data for previews, tests and screenshots: a set-up user with a few weeks of training.
/// Only used when the app is launched with the `-demo` argument; never touches saved data.
enum DemoData {
    /// A family mid-week, for screenshots.
    static func family(me: String) -> FamilySnapshot {
        let people: [(String, String, String, String, [Int], Int, String)] = [
            ("dad", "Sam", "adult", "🧔", [9200, 7400, 11000, 6100], 78, "Trained: Full Body A · 2 meals logged"),
            ("mum", "Jo", "adult", "👩", [8100, 9900, 7600, 4200], 64, "34 active minutes · 1 meal logged"),
            ("kid1", "Alex", "kid", "🦊", [10800, 11200, 5200, 6400], 52, "11 points · 2 plates checked"),
            ("kid2", "Charlie", "kid", "🦖", [12400, 9800, 10100, 8800], 86, "18 points · 3 plates checked"),
        ]
        let calendar = Calendar.current
        var days: [String: [String: FamilyDay]] = [:]
        for person in people {
            var mine: [String: FamilyDay] = [:]
            for (back, steps) in person.4.reversed().enumerated() {
                guard let date = calendar.date(byAdding: .day, value: -back, to: Date()) else { continue }
                mine[FamilyClient.dayKey(date)] = FamilyDay(score: back == 0 ? person.5 : 80, steps: steps, activeMinutes: steps / 180,
                                                            points: person.2 == "kid" ? steps / 600 : 0, streak: 4,
                                                            headline: back == 0 ? person.6 : "")
            }
            days[person.0] = mine
        }
        let now = Date().timeIntervalSince1970 * 1000
        // What the kids' phones share with the grown-ups: one having a middling day, one flying.
        var alex = makeKid()
        alex.stickers = ["🦄", "🚀", "🐙"]
        let first = KidGame.summary(data: alex)
        var charlieData = makeKid()
        charlieData.kid = KidProfile(name: "Charlie", age: 8, avatar: "🦖", parentPIN: "1234")
        if let index = charlieData.kidDays.firstIndex(where: { Calendar.current.isDateInToday($0.day) }) {
            charlieData.kidDays[index].steps = 8_800
            charlieData.kidDays[index].activeMinutes = 52
            charlieData.kidDays[index].water = 4
            charlieData.kidDays[index].playedOutside = true
        }
        charlieData.stickers = ["🦖", "🪐", "🏎️", "🌋", "🧲"]
        let second = KidGame.summary(data: charlieData)
        let today = FamilyClient.dayKey()
        return FamilySnapshot(
            me: me,
            members: people.map { FamilyMember(id: $0.0, name: $0.1, role: $0.2, avatar: $0.3, lastSeen: now) },
            days: days,
            cheers: [
                FamilyCheer(id: "1", from: "kid2", to: "dad", emoji: "💪", text: "", at: now - 3_600_000),
                FamilyCheer(id: "2", from: "dad", to: "kid1", emoji: "⭐️", text: "Great plate checking today!", at: now - 1_800_000),
                FamilyCheer(id: "3", from: "mum", to: "kid2", emoji: "🔥", text: "", at: now - 600_000),
            ],
            quest: FamilyGoal(id: "q", title: "Walk to Grandma's in Townsville", km: 1350, emoji: "👵",
                              startDay: FamilyClient.dayKey(Date().addingTimeInterval(-16 * 86400)), steps: 742_000, kmDone: 519.4,
                              completedAt: nil, byMember: ["dad": 201_000, "mum": 172_000, "kid1": 168_000, "kid2": 201_000]),
            kids: me == "dad" || me == "mum" ? ["kid1": first, "kid2": second] : nil,
            challenges: [
                FamilyChallenge(id: "c1", from: "dad", to: "kid2", title: "60 active minutes today", emoji: "🏃", kind: "active",
                                target: 60, bonus: 2, day: today, createdAt: now - 7_200_000, doneAt: nil),
                FamilyChallenge(id: "c2", from: "mum", to: "kid2", title: "Ride your bike to the park", emoji: "🚲", kind: "custom",
                                target: 0, bonus: 2, day: FamilyClient.dayKey(Date().addingTimeInterval(-86400)),
                                createdAt: now - 90_000_000, doneAt: now - 80_000_000),
                FamilyChallenge(id: "c3", from: "dad", to: "kid1", title: "8,000 steps today", emoji: "👟", kind: "steps",
                                target: 8_000, bonus: 2, day: today, createdAt: now - 3_600_000, doneAt: nil),
            ].filter { me == "dad" || me == "mum" || $0.to == me })
    }

    /// A kid a couple of weeks into using the app.
    static func makeKid(now: Date = Date()) -> AppData {
        var data = AppData()
        data.onboarded = true
        data.mode = .kid
        data.healthEnabled = true
        data.kid = KidProfile(name: "Alex", age: 10, avatar: "🦊", parentPIN: "1234")
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func plate(_ title: String, _ meal: Meal, _ hour: Int, _ daysAgo: Int, _ groups: [FoodGroup], _ foods: [String]) -> PlateCheck {
            let date = calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today) ?? now
            return PlateCheck(date: date, meal: meal, title: title, foods: foods, groups: groups, portion: .justRight,
                              cheer: "Great colours on this plate, and well done for checking it!",
                              tip: "Next time, try adding something crunchy and green.", calories: 450)
        }
        for back in 0..<12 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            let good = back % 4 != 3
            data.kidDays.append(KidDay(day: day, steps: back == 0 ? 6_400 : (good ? 10_800 + back * 150 : 5_200),
                                       activeMinutes: back == 0 ? 38 : (good ? 66 : 25), sleepHours: good ? 9.8 : 8.6,
                                       water: back == 0 ? 3 : (good ? 5 : 2), playedOutside: good))
            data.plates.append(plate("Weet-Bix with banana and milk", .breakfast, 7, back, [.grains, .fruit, .dairy], ["Weet-Bix", "Banana", "Milk"]))
            data.plates.append(plate("Ham and salad sandwich with an apple", .lunch, 12, back, [.grains, .protein, .vegetables, .fruit], ["Sandwich", "Apple"]))
            if back > 0 {
                data.plates.append(plate("Spaghetti bolognese with broccoli", .dinner, 18, back, [.grains, .protein, .vegetables], ["Spaghetti", "Beef mince sauce", "Broccoli"]))
                if good { data.plates.append(plate("Yoghurt and a biscuit", .snack, 15, back, [.dairy, .sometimes], ["Yoghurt", "Biscuit"])) }
            }
        }
        return data
    }

    static func make(library: ExerciseLibrary = .shared, now: Date = Date()) -> AppData {
        var data = AppData()
        data.onboarded = true
        data.profile = Profile(name: "Sam", age: 38, weightKg: 82.5, heightCm: 181, experience: .intermediate,
                               goal: .buildMuscle, daysPerWeek: 3, sessionMinutes: 60)

        var gym = Gym(name: "Snap Fitness New Farm")
        for type in GymPreset.commercial.equipment { gym.add(type) }
        data.gyms = [gym]
        data.homeGymID = gym.id
        data.activeGymID = gym.id

        var program = ProgramBuilder.build(profile: data.profile, gym: gym, library: library)

        // Nine sessions over three weeks, each a little better than the last.
        let efforts: [Effort] = [.moderate, .moderate, .hard]
        for index in 0..<9 {
            let day = program.days[index % program.days.count]
            let start = now.addingTimeInterval(-Double(9 - index) * 2.3 * 86400)
            let cycle = index / program.days.count
            var items: [SessionExercise] = []
            var setTimes: [Double] = []
            for planned in day.exercises {
                guard let exercise = library[planned.exerciseID] else { continue }
                var item = SessionExercise(exerciseID: planned.exerciseID, targetSets: planned.sets, repMin: planned.repMin,
                                           repMax: planned.repMax, restSeconds: planned.restSeconds)
                let base: Double = exercise.loadType == .weighted
                    ? (exercise.compound ? (exercise.pattern.isLowerBody ? 60 : 35) : 12) : 0
                let step = exercise.loadType == .weighted ? Coach.increment(for: exercise, at: base) : 0
                for set in 0..<planned.sets {
                    let reps = min(planned.repMin + cycle + (set == 0 ? 2 : 0), planned.repMax)
                    item.sets.append(LoggedSet(weightKg: base + step * Double(cycle), reps: reps,
                                               effort: efforts[min(set, efforts.count - 1)],
                                               at: start.addingTimeInterval(120 + Double(setTimes.count) * 170)))
                    setTimes.append(120 + Double(setTimes.count) * 170)
                }
                items.append(item)
            }
            var session = WorkoutSession(programID: program.id, dayName: day.name, gymID: gym.id, gymName: gym.name,
                                         exercises: items)
            session.startedAt = start
            session.endedAt = start.addingTimeInterval(54 * 60)
            session.overallEffort = 7
            session.savedToHealth = true
            // A plausible watch heart-rate trace: a spike at each set that settles a little faster each week.
            let settle = 60.0 - Double(index) * 3
            session.heart = stride(from: 0.0, to: 54 * 60, by: 5).map { t in
                let last = setTimes.last { $0 <= t + 20 }
                let bpm = last.map { 104 + 44 * exp(-max(t - $0, 0) / settle) } ?? 98
                return HeartPoint(t: Int(t), b: Int(bpm.rounded()))
            }
            session.usedWatch = true
            session.activeEnergy = 310 + Double(index) * 6
            HeartStats.annotate(&session)
            data.sessions.append(session)
        }
        program.nextDay = 9 % program.days.count
        data.programs = [program]

        // A fortnight of burn figures and a few days of food.
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        data.energy = (0..<14).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let scale = back == 0 ? 0.6 : 1.0
            return DayEnergy(day: day, active: (460 + Double((back * 37) % 160)) * scale, resting: 1790 * scale)
        }
        func meal(_ name: String, _ meal: Meal, _ hour: Int, _ daysAgo: Int, _ items: [FoodItem]) -> FoodEntry {
            let date = calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today) ?? now
            return FoodEntry(date: date, meal: meal, name: name, items: items, source: .described, confidence: "medium")
        }
        for daysAgo in 0..<6 {
            data.food.append(meal("Eggs on sourdough with avocado", .breakfast, 7, daysAgo, [
                FoodItem(name: "Scrambled eggs", portion: "2 eggs", calories: 190, protein: 13, carbs: 1, fat: 15),
                FoodItem(name: "Sourdough toast", portion: "2 slices", calories: 220, protein: 8, carbs: 42, fat: 2),
                FoodItem(name: "Avocado", portion: "half", calories: 120, protein: 1, carbs: 6, fat: 11)]))
            data.food.append(meal("Chicken burrito bowl", .lunch, 12, daysAgo, [
                FoodItem(name: "Grilled chicken", portion: "about 150 g", calories: 250, protein: 46, carbs: 0, fat: 6),
                FoodItem(name: "Rice and black beans", portion: "1.5 cups", calories: 380, protein: 12, carbs: 74, fat: 3),
                FoodItem(name: "Salsa, cheese, sour cream", portion: "toppings", calories: 150 + daysAgo * 20, protein: 6, carbs: 6, fat: 11)]))
            if daysAgo > 0 {
                data.food.append(meal("Salmon, potatoes and greens", .dinner, 19, daysAgo, [
                    FoodItem(name: "Baked salmon", portion: "about 180 g", calories: 370, protein: 38, carbs: 0, fat: 23),
                    FoodItem(name: "Roast potatoes", portion: "about 200 g", calories: 260 + daysAgo * 30, protein: 5, carbs: 40, fat: 9),
                    FoodItem(name: "Greens with olive oil", portion: "1 cup", calories: 90, protein: 3, carbs: 8, fat: 5)]))
                data.food.append(meal("Greek yoghurt and berries", .snack, 15, daysAgo, [
                    FoodItem(name: "Greek yoghurt with berries", portion: "200 g", calories: 210, protein: 18, carbs: 20, fat: 6)]))
            }
        }

        // Scales: three months of weigh-ins, drifting down.
        data.body = stride(from: 90, through: 0, by: -3).compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let wobble = Double((back * 7) % 5) * 0.12 - 0.24
            return BodyPoint(day: day, weightKg: 82.4 + Double(back) * 0.024 + wobble,
                             fatPct: 21.6 + Double(back) * 0.027 + wobble * 0.8)
        }
        data.nutrition.targetBodyFat = 16

        data.healthEnabled = true
        data.health = HealthSnapshot(updatedAt: now, weightKg: 82.5, heightCm: 181, age: 38, restingHeartRate: 58,
                                     vo2Max: 42.1, sleepHours: 7.2, dailySteps: 8400, dailyActiveEnergy: 520,
                                     workoutsLast7Days: 4, sleepLastNight: 7.6, hrvLastNight: 52, hrvBaseline: 47,
                                     restingHeartRateToday: 57, restingHeartRateBaseline: 58, activeEnergyYesterday: 540)
        return data
    }
}
