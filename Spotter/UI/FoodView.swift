import SwiftUI
import Charts
import UIKit

/// The food diary: what you've eaten against your target, and what Apple Health says you've burned.
struct FoodView: View {
    @EnvironmentObject private var store: AppStore
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var adding = false
    @State private var editing: FoodEntry?
    @State private var showTarget = false
    @State private var showIdeas = false

    private var entries: [FoodEntry] { Nutrition.entries(store.data.food, on: day) }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var targets: Nutrition.Targets { store.nutritionTargets }
    private var energy: DayEnergy? {
        store.data.energy.first { Calendar.current.isDate($0.day, inSameDayAs: day) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    dayPicker
                    summary
                    Button {
                        adding = true
                    } label: {
                        Label("Log food", systemImage: "plus")
                    }
                    .buttonStyle(BigButtonStyle())

                    if isToday { nextMeal }

                    if entries.isEmpty {
                        Card {
                            Text(isToday ? "Nothing logged yet today" : "Nothing logged this day").font(.headline)
                            Text("Snap a photo of your plate, describe what you ate, or type the calories in.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(Meal.allCases) { meal in
                        mealSection(meal)
                    }
                    trend
                    bodyCard
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Food")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showTarget = true
                    } label: {
                        Image(systemName: "target")
                    }
                    .accessibilityLabel("Goal and targets")
                }
            }
            .sheet(isPresented: $adding) {
                FoodEntrySheet(entry: nil, day: day).environmentObject(store)
            }
            .sheet(item: $editing) { entry in
                FoodEntrySheet(entry: entry, day: day).environmentObject(store)
            }
            .sheet(isPresented: $showTarget) {
                CalorieTargetSheet().environmentObject(store)
            }
            .sheet(isPresented: $showIdeas) {
                MealIdeasSheet(plan: MealPlanner.plan(food: store.data.food, targets: targets)).environmentObject(store)
            }
            .task { await store.refreshHealth() }
        }
    }

    private var dayPicker: some View {
        HStack {
            Button {
                shift(-1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 40, height: 36)
            }
            Spacer()
            Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                .font(.headline)
            Spacer()
            Button {
                shift(1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 40, height: 36)
            }
            .disabled(isToday)
        }
    }

    private func shift(_ days: Int) {
        if let next = Calendar.current.date(byAdding: .day, value: days, to: day) { day = next }
    }

    // MARK: Summary

    private var summary: some View {
        let eaten = entries.map(\.calories).reduce(0, +)
        let protein = entries.map(\.protein).reduce(0, +)
        let remaining = targets.calories - eaten
        let fraction = min(Double(eaten) / Double(max(targets.calories, 1)), 1)
        let over = eaten > targets.calories
        return Card {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.orange.opacity(0.18), lineWidth: 10)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(over ? Color.red : Color.orange, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(abs(remaining))").font(.title2.bold().monospacedDigit())
                        Text(over ? "kcal over" : "kcal left").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 104, height: 104)

                VStack(alignment: .leading, spacing: 7) {
                    stat("fork.knife", .orange, "Eaten", "\(eaten) of \(targets.calories) kcal")
                    if let energy {
                        stat("flame.fill", .red, "Active burn", "\(Int(energy.active.rounded())) kcal")
                        if let resting = energy.resting {
                            stat("bed.double.fill", .blue, "Resting burn", "\(Int(resting.rounded())) kcal" + (isToday ? " so far" : ""))
                        }
                    } else {
                        stat("flame.fill", .red, "Active burn", store.data.healthEnabled ? "No data yet" : "Connect Apple Health")
                    }
                }
            }
            HStack(spacing: 12) {
                macro("Protein", protein, targets.protein, .green)
                macro("Carbs", entries.map(\.carbs).reduce(0, +), targets.carbs, .blue)
                macro("Fat", entries.map(\.fat).reduce(0, +), targets.fat, .purple)
            }
            if let energy, !isToday {
                let burned = Int(((energy.resting ?? Nutrition.estimatedResting(profile: store.data.profile)) + energy.active).rounded())
                let net = eaten - burned
                Text("Burned \(burned) kcal in total that day: \(abs(net)) kcal \(net > 0 ? "more eaten than burned" : "less eaten than burned").")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func macro(_ title: String, _ eaten: Int, _ goal: Int?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(goal.map { "\(eaten) / \($0) g" } ?? "\(eaten) g").font(.footnote.weight(.semibold).monospacedDigit())
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.18))
                    Capsule().fill(color)
                        .frame(width: proxy.size.width * min(Double(eaten) / Double(max(goal ?? max(eaten, 1), 1)), 1))
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: What to eat next

    private var nextMeal: some View {
        let plan = MealPlanner.plan(food: store.data.food, targets: targets)
        return Card {
            Label(plan.headline, systemImage: "lightbulb.fill")
                .font(.headline)
                .labelStyle(TintedIconLabel(color: .yellow))
            Text(plan.detail).font(.footnote).foregroundStyle(.secondary)
            ForEach(plan.suggestions) { suggestion in
                Divider()
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(suggestion.entry.name).font(.subheadline.weight(.medium)).lineLimit(2)
                        Text("\(suggestion.portionText) · \(suggestion.calories) kcal · \(suggestion.protein) g protein")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Log") {
                        var entry = suggestion.scaled
                        entry.date = Date()
                        entry.meal = plan.meal
                        store.saveFood(entry)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
            }
            if plan.suggestions.isEmpty && plan.remainingCalories > 80 {
                Text("Once you've logged a few days, Spotter suggests meals you've had before that fit what's left.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if Keychain.hasKey && plan.remainingCalories > 80 {
                Divider()
                Button {
                    showIdeas = true
                } label: {
                    Label("More ideas from your coach", systemImage: "sparkles").font(.subheadline.weight(.medium))
                }
            }
        }
    }

    // MARK: Body

    @ViewBuilder
    private var bodyCard: some View {
        let points = store.data.body
        let now = Nutrition.current(body: points, profile: store.data.profile)
        Card {
            HStack {
                Label("Body", systemImage: "figure").font(.headline).labelStyle(TintedIconLabel(color: .teal))
                Spacer()
                Button("Goal") { showTarget = true }.font(.subheadline.weight(.medium))
            }
            if points.isEmpty {
                Text("Weigh in on scales that save to Apple Health and your weight and body fat appear here. Spotter then sets protein from your lean mass and paces fat loss to your body-fat level.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    if let weight = now.weightKg { bodyStat(String(format: "%.1f kg", weight), "weight", change(\.weightKg, "kg")) }
                    if let fat = now.fatPct { bodyStat(String(format: "%.1f%%", fat), "body fat", change(\.fatPct, "pts")) }
                    if let lean = now.leanKg { bodyStat(String(format: "%.1f kg", lean), "lean mass", nil) }
                }
                let recent = points.suffix(90)
                if recent.filter({ $0.weightKg != nil }).count >= 3 {
                    Chart {
                        ForEach(Array(recent)) { point in
                            if let weight = point.weightKg {
                                LineMark(x: .value("Day", point.day), y: .value("kg", weight))
                                    .foregroundStyle(Color.teal)
                                    .interpolationMethod(.monotone)
                            }
                        }
                        if let goal = store.data.nutrition.targetWeightKg {
                            RuleMark(y: .value("Goal", goal))
                                .foregroundStyle(Color.secondary)
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 120)
                }
                if recent.filter({ $0.fatPct != nil }).count >= 3 {
                    Chart {
                        ForEach(Array(recent)) { point in
                            if let fat = point.fatPct {
                                LineMark(x: .value("Day", point.day), y: .value("%", fat))
                                    .foregroundStyle(Color.orange)
                                    .interpolationMethod(.monotone)
                            }
                        }
                        if let goal = store.data.nutrition.targetBodyFat {
                            RuleMark(y: .value("Goal", goal))
                                .foregroundStyle(Color.secondary)
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 100)
                    Text("Weight (top) and body fat % (bottom), last 90 days. Scales estimate body fat from a small electrical current, so single readings jump around with hydration — watch the trend, and weigh at the same time of day.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let projection = targets.projection {
                    Label(projection, systemImage: "flag.checkered").font(.footnote)
                } else if store.data.nutrition.targetBodyFat == nil && store.data.nutrition.targetWeightKg == nil {
                    Text("Tap Goal to set a body-fat or weight target and see how long it should take.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func bodyStat(_ value: String, _ label: String, _ change: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.title3.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
            if let change { Text(change).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Change over about the last 30 days in one of the scale readings.
    private func change(_ value: KeyPath<BodyPoint, Double?>, _ unit: String) -> String? {
        let readings = store.data.body.filter { $0[keyPath: value] != nil }.sorted { $0.day < $1.day }
        guard let last = readings.last, let lastValue = last[keyPath: value] else { return nil }
        let cutoff = last.day.addingTimeInterval(-30 * 86400)
        guard let earlier = readings.last(where: { $0.day <= cutoff }) ?? readings.first, earlier.day < last.day,
              let earlierValue = earlier[keyPath: value] else { return nil }
        let days = Int(last.day.timeIntervalSince(earlier.day) / 86400)
        return String(format: "%+.1f %@ in %d days", lastValue - earlierValue, unit, days)
    }

    private func stat(_ symbol: String, _ color: Color, _ title: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color).font(.caption).frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.footnote.weight(.medium).monospacedDigit())
            }
        }
    }

    // MARK: Meals

    @ViewBuilder
    private func mealSection(_ meal: Meal) -> some View {
        let items = entries.filter { $0.meal == meal }
        if !items.isEmpty {
            VStack(spacing: 8) {
                HStack {
                    SectionTitle(meal.title)
                    Text("\(items.map(\.calories).reduce(0, +)) kcal")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ForEach(items) { entry in
                    Button {
                        editing = entry
                    } label: {
                        FoodRow(entry: entry)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Log again today", systemImage: "arrow.clockwise") { relog(entry) }
                        Button("Delete", systemImage: "trash", role: .destructive) { store.deleteFood(entry) }
                    }
                }
            }
        }
    }

    private func relog(_ entry: FoodEntry) {
        var copy = entry
        copy.id = UUID()
        copy.date = Date()
        copy.meal = Meal.likely()
        store.saveFood(copy)
    }

    // MARK: Trend

    @ViewBuilder
    private var trend: some View {
        let history = Nutrition.history(food: store.data.food, energy: store.data.energy, profile: store.data.profile,
                                        body: store.data.body)
        if history.contains(where: { $0.eaten > 0 }) {
            Card {
                Text("Last 14 days").font(.headline)
                Chart {
                    ForEach(history) { point in
                        BarMark(x: .value("Day", point.day, unit: .day), y: .value("Eaten", point.eaten))
                            .foregroundStyle(Color.orange)
                            .cornerRadius(3)
                        if let burned = point.burned {
                            LineMark(x: .value("Day", point.day, unit: .day), y: .value("Burned", burned))
                                .foregroundStyle(Color.red)
                                .interpolationMethod(.monotone)
                        }
                    }
                    RuleMark(y: .value("Target", targets.calories))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                .frame(height: 170)
                HStack(spacing: 14) {
                    Label("Eaten", systemImage: "square.fill").labelStyle(TintedIconLabel(color: .orange))
                    Label("Burned", systemImage: "minus").labelStyle(TintedIconLabel(color: .red))
                    Label("Target", systemImage: "ellipsis").labelStyle(TintedIconLabel(color: .secondary))
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if let average = Nutrition.averageBalance(history) {
                    Divider()
                    let weekly = Double(average.balance) * 7 / 7700
                    Text(String(format: "Over %d fully logged days you averaged %d kcal eaten, %@%d kcal against what you burned.",
                                average.days, average.intake, average.balance > 0 ? "+" : "−", abs(average.balance)))
                        .font(.footnote)
                    Text(String(format: "Kept up, that's roughly %.1f kg %@ a week. Photo estimates and Watch calorie figures can each be 10–20%% out, so judge it against the scales over a few weeks.",
                                abs(weekly), weekly > 0 ? "gained" : "lost"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct FoodRow: View {
    var entry: FoodEntry

    var body: some View {
        HStack(spacing: 12) {
            if entry.photoFile != nil {
                StoredPhoto(file: entry.photoFile)
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Image(systemName: entry.meal.symbol)
                    .frame(width: 54, height: 54)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(2)
                Text("\(entry.date.formatted(date: .omitted, time: .shortened)) · P \(entry.protein) g · C \(entry.carbs) g · F \(entry.fat) g")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(entry.calories)").font(.headline.monospacedDigit()).foregroundStyle(Color.primary)
                Text("kcal").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Log a meal: photograph it, describe it, or type it in. Also used to edit an existing entry.
struct FoodEntrySheet: View {
    var existing: FoodEntry?
    var day: Date

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable, Identifiable {
        case photo = "Photo", describe = "Describe", manual = "Manual"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .photo
    @State private var draft: FoodEntry
    @State private var photo: UIImage?
    @State private var description = ""
    @State private var estimating = false
    @State private var errorText: String?
    @State private var hasKey = Keychain.hasKey
    @State private var manualName = ""
    @State private var manualCalories: Int?
    @State private var manualProtein: Int?

    init(entry: FoodEntry?, day: Date) {
        existing = entry
        self.day = day
        var start = entry ?? FoodEntry(name: "")
        if entry == nil {
            // Logging for an earlier day keeps that date; today uses the current time.
            start.date = Calendar.current.isDateInToday(day) ? Date() : (Calendar.current.date(byAdding: .hour, value: 12, to: day) ?? day)
            start.meal = Calendar.current.isDateInToday(day) ? Meal.likely() : .lunch
        }
        _draft = State(initialValue: start)
        _mode = State(initialValue: Keychain.hasKey ? .photo : .manual)
    }

    private var hasResult: Bool { !draft.items.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                if !hasResult {
                    input
                } else {
                    result
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing == nil ? "Log food" : "Edit food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if hasResult {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            store.saveFood(draft)
                            dismiss()
                        }
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .interactiveDismissDisabled(estimating)
        }
    }

    // MARK: Step 1: what did you eat?

    @ViewBuilder
    private var input: some View {
        Section {
            Picker("How", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }

        if mode != .manual && !hasKey {
            Section {
                Label("Photo and description estimates use the AI coach. Add a Claude API key in Settings, or enter the calories yourself under Manual.", systemImage: "sparkles")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        switch mode {
        case .photo:
            Section {
                if let photo {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .listRowInsets(EdgeInsets())
                }
                PhotoSourceButtons(maxSelection: 1) { images in
                    photo = images.first
                    errorText = nil
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            } footer: {
                Text("Get the whole plate in shot, from above or at an angle. Something for scale (cutlery, your hand) helps.")
            }
            Section("Anything the photo doesn't show? (optional)") {
                TextField("e.g. cooked in butter, large flat white with oat milk, ate about half", text: $description, axis: .vertical)
                    .lineLimit(2...5)
            }
            estimateButton(disabled: photo == nil)
        case .describe:
            Section {
                TextField("e.g. two scrambled eggs on sourdough with avocado, and a long black", text: $description, axis: .vertical)
                    .lineLimit(4...8)
            } footer: {
                Text("Amounts, brands and how it was cooked make the estimate much better.")
            }
            estimateButton(disabled: description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        case .manual:
            Section {
                TextField("What was it?", text: $manualName)
                LabeledContent("Calories") {
                    TextField("kcal", value: $manualCalories, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Protein (optional)") {
                    TextField("g", value: $manualProtein, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
            }
            Section {
                Button("Continue") {
                    draft.name = manualName.trimmingCharacters(in: .whitespaces)
                    draft.items = [FoodItem(name: draft.name, calories: manualCalories ?? 0, protein: manualProtein ?? 0)]
                    draft.source = .manual
                }
                .disabled(manualName.trimmingCharacters(in: .whitespaces).isEmpty || (manualCalories ?? 0) <= 0)
            }
        }

        if let errorText {
            Section {
                Label(errorText, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
            }
        }

        let recent = recents
        if !recent.isEmpty {
            Section("Log again") {
                ForEach(recent) { entry in
                    Button {
                        var copy = entry
                        copy.id = draft.id
                        copy.date = draft.date
                        copy.meal = draft.meal
                        draft = copy
                    } label: {
                        HStack {
                            Text(entry.name).foregroundStyle(Color.primary).lineLimit(1)
                            Spacer()
                            Text("\(entry.calories) kcal").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    /// The most recent distinct things eaten, for one-tap re-logging.
    private var recents: [FoodEntry] {
        var seen: Set<String> = []
        return store.data.food.sorted { $0.date > $1.date }
            .filter { seen.insert($0.name.lowercased()).inserted }
            .prefix(6)
            .map { $0 }
    }

    private func estimateButton(disabled: Bool) -> some View {
        Section {
            Button {
                Task { await estimate() }
            } label: {
                if estimating {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Estimating…")
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Label("Estimate calories", systemImage: "sparkles").frame(maxWidth: .infinity).fontWeight(.semibold)
                }
            }
            .disabled(disabled || estimating || !hasKey)
        }
    }

    private func estimate() async {
        estimating = true
        errorText = nil
        defer { estimating = false }
        hideKeyboard()
        let jpeg = mode == .photo ? photo?.downscaledJPEG(maxEdge: 1280) : nil
        do {
            let found = try await ClaudeClient().estimateFood(photo: jpeg, description: description)
            draft.name = found.name
            draft.items = found.items.map {
                FoodItem(name: $0.name, portion: $0.portion, calories: max($0.calories, 0), protein: max($0.protein, 0),
                         carbs: max($0.carbs, 0), fat: max($0.fat, 0))
            }
            draft.confidence = found.confidence
            draft.note = found.note
            draft.source = jpeg == nil ? .described : .photo
            if let jpeg { draft.photoFile = AppStore.savePhoto(jpeg) }
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: Step 2: check and save

    @ViewBuilder
    private var result: some View {
        Section {
            if draft.photoFile != nil {
                StoredPhoto(file: draft.photoFile)
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .listRowInsets(EdgeInsets())
            }
            TextField("Name", text: $draft.name).font(.headline)
            HStack(alignment: .firstTextBaseline) {
                Text("\(draft.calories)").font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                Text("kcal").foregroundStyle(.secondary)
                Spacer()
                Text("P \(draft.protein) · C \(draft.carbs) · F \(draft.fat) g").font(.footnote).foregroundStyle(.secondary)
            }
            if let confidence = draft.confidence {
                Label(confidenceText(confidence), systemImage: confidence == "high" ? "checkmark.seal.fill" : "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(confidence == "low" ? Color.orange : Color.secondary)
            }
        }

        Section {
            Picker("Meal", selection: $draft.meal) {
                ForEach(Meal.allCases) { Text($0.title).tag($0) }
            }
            DatePicker("When", selection: $draft.date, in: ...Date())
            VStack(alignment: .leading, spacing: 6) {
                Text("How much of it did you eat? \(portionText)").font(.subheadline)
                Slider(value: $draft.portion, in: 0.25...2, step: 0.25)
            }
        }

        Section {
            ForEach($draft.items) { $item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Food", text: $item.name)
                        if !item.portion.isEmpty {
                            Text(item.portion).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    TextField("kcal", value: $item.calories, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                        .font(.body.monospacedDigit())
                    Text("kcal").font(.caption).foregroundStyle(.secondary)
                }
            }
            .onDelete { draft.items.remove(atOffsets: $0) }
            Button("Add an item", systemImage: "plus") {
                draft.items.append(FoodItem(name: "", calories: 0))
            }
        } header: {
            Text("What's in it")
        } footer: {
            Text("Tap a number to correct it. Swipe an item away if it wasn't on the plate.")
        }

        if existing != nil {
            Section {
                Button("Delete entry", role: .destructive) {
                    store.deleteFood(draft)
                    dismiss()
                }
            }
        } else if draft.source != .manual {
            Section {
                Button("Start again") {
                    draft.items = []
                    draft.confidence = nil
                    draft.note = ""
                }
            }
        }
    }

    private var portionText: String {
        switch draft.portion {
        case 1: return "All of it"
        case 0.5: return "Half"
        case 0.25: return "A quarter"
        case 0.75: return "Three quarters"
        default: return String(format: "%g×", draft.portion)
        }
    }

    private func confidenceText(_ confidence: String) -> String {
        let lead: String
        switch confidence {
        case "high": lead = "Confident estimate."
        case "low": lead = "Rough estimate."
        default: lead = "Reasonable estimate."
        }
        return draft.note.isEmpty ? lead : "\(lead) \(draft.note)"
    }
}

/// Body goal and daily targets: see how they're worked out, or set your own.
struct CalorieTargetSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var custom = false
    @State private var value: Int?
    @State private var bodyFatGoal: Double?
    @State private var weightGoal: Double?

    var body: some View {
        let targets = store.nutritionTargets
        let now = Nutrition.current(body: store.data.body, profile: store.data.profile)
        NavigationStack {
            Form {
                Section {
                    if let weight = now.weightKg {
                        LabeledContent("Now", value: String(format: "%.1f kg", weight) + (now.fatPct.map { String(format: " · %.1f%% body fat", $0) } ?? ""))
                    }
                    LabeledContent("Target body fat") {
                        TextField("%", value: $bodyFatGoal, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Target weight (optional)") {
                        TextField("kg", value: $weightGoal, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Body goal")
                } footer: {
                    Text("Leave both empty to follow your training goal instead. With a body-fat target, Spotter assumes you keep your lean mass and lose fat.")
                }
                Section {
                    LabeledContent("Calories", value: "\(targets.calories) kcal")
                    if let protein = targets.protein { LabeledContent("Protein", value: "\(protein) g") }
                    if let carbs = targets.carbs { LabeledContent("Carbs", value: "\(carbs) g") }
                    if let fat = targets.fat { LabeledContent("Fat", value: "\(fat) g") }
                    Text(targets.explanation).font(.footnote).foregroundStyle(.secondary)
                    if let projection = targets.projection {
                        Label(projection, systemImage: "flag.checkered").font(.footnote)
                    }
                } header: {
                    Text("Daily targets")
                } footer: {
                    Text("Protein is set from your lean mass to protect muscle, fat is kept at a healthy minimum, and carbs take the rest. The calorie figure corrects itself as your food log and the scales show what you really burn.")
                }
                Section {
                    Toggle("Set my own calorie target", isOn: $custom)
                    if custom {
                        LabeledContent("Calories per day") {
                            TextField("kcal", value: $value, format: .number)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Goal and targets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                custom = store.data.nutrition.manualCalorieTarget != nil
                value = store.data.nutrition.manualCalorieTarget ?? targets.calories
                bodyFatGoal = store.data.nutrition.targetBodyFat
                weightGoal = store.data.nutrition.targetWeightKg
            }
            // Saved as you type, so the targets above update live.
            .onChange(of: bodyFatGoal) { _, goal in
                store.data.nutrition.targetBodyFat = goal.flatMap { $0 >= 4 && $0 <= 50 ? $0 : nil }
            }
            .onChange(of: weightGoal) { _, goal in
                store.data.nutrition.targetWeightKg = goal.flatMap { $0 >= 35 && $0 <= 250 ? $0 : nil }
            }
            .onChange(of: custom) { _, on in
                store.data.nutrition.manualCalorieTarget = on ? value : nil
            }
            .onChange(of: value) { _, kcal in
                if custom { store.data.nutrition.manualCalorieTarget = kcal }
            }
        }
    }
}

/// Meal ideas from the AI coach for the next meal, built on what you usually eat.
struct MealIdeasSheet: View {
    var plan: MealPlanner.Plan
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var ideas: [FoodEntry] = []
    @State private var reasons: [UUID: String] = [:]
    @State private var loading = true
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking at what you usually eat…").foregroundStyle(.secondary)
                    }
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
                }
                ForEach(ideas) { idea in
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(idea.name).font(.headline)
                            Text("\(idea.calories) kcal · P \(idea.protein) g · C \(idea.carbs) g · F \(idea.fat) g")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if let why = reasons[idea.id] { Text(why).font(.footnote) }
                        }
                        ForEach(idea.items) { item in
                            HStack {
                                Text(item.name).font(.subheadline)
                                Spacer()
                                Text(item.portion).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Button("Log this for \(plan.meal.title.lowercased())") {
                            var entry = idea
                            entry.date = Date()
                            store.saveFood(entry)
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .navigationTitle("\(plan.meal.title) ideas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task { await load() }
        }
    }

    private func load() async {
        guard ideas.isEmpty else { return }
        var remaining = "\(plan.remainingCalories) kcal left of today's target"
        if let protein = plan.remainingProtein { remaining += ", \(protein) g of protein still to get" }
        remaining += ". It's \(Date().formatted(date: .omitted, time: .shortened))."
        do {
            let found = try await ClaudeClient().suggestMeals(
                meal: plan.meal.title, budget: plan.budget, proteinAim: plan.proteinAim, remaining: remaining,
                regulars: MealPlanner.regulars(food: store.data.food), context: store.coachContext())
            var built: [FoodEntry] = []
            for idea in found.ideas.prefix(4) {
                let items = idea.items.map {
                    FoodItem(name: $0.name, portion: $0.portion, calories: max($0.calories, 0), protein: max($0.protein, 0),
                             carbs: max($0.carbs, 0), fat: max($0.fat, 0))
                }
                guard !items.isEmpty else { continue }
                let entry = FoodEntry(meal: plan.meal, name: idea.name, items: items, source: .described, confidence: "medium")
                reasons[entry.id] = idea.why
                built.append(entry)
            }
            ideas = built
            if built.isEmpty { errorText = "The coach didn't come back with anything usable. Try again." }
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
    }
}
