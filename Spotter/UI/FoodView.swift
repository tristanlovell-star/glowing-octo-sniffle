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
                    .accessibilityLabel("Calorie target")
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
                    if let goal = targets.protein {
                        stat("bolt.fill", .green, "Protein", "\(protein) of \(goal) g")
                    } else if protein > 0 {
                        stat("bolt.fill", .green, "Protein", "\(protein) g")
                    }
                }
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
        let history = Nutrition.history(food: store.data.food, energy: store.data.energy, profile: store.data.profile)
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

/// See and change the daily calorie target.
struct CalorieTargetSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var custom = false
    @State private var value: Int?

    var body: some View {
        let targets = store.nutritionTargets
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Daily target", value: "\(targets.calories) kcal")
                    if let protein = targets.protein {
                        LabeledContent("Protein", value: "\(protein) g")
                    }
                    Text(targets.explanation).font(.footnote).foregroundStyle(.secondary)
                } footer: {
                    Text("The target follows your goal (Settings › You) and updates as Apple Health learns how much you burn. Protein is set from your body weight.")
                }
                Section {
                    Toggle("Set my own target", isOn: $custom)
                    if custom {
                        LabeledContent("Calories per day") {
                            TextField("kcal", value: $value, format: .number)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
            .navigationTitle("Calorie target")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        store.data.nutrition.manualCalorieTarget = custom ? value : nil
                        dismiss()
                    }
                }
            }
            .onAppear {
                custom = store.data.nutrition.manualCalorieTarget != nil
                value = store.data.nutrition.manualCalorieTarget ?? targets.calories
            }
        }
    }
}
