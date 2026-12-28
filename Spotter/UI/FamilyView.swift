import SwiftUI

/// The family board: everyone's progress today against their own goal, the weekly quest, and cheers.
struct FamilyView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// True when shown as a sheet (adults), false as a tab (kids).
    var asSheet = false
    @State private var cheering: FamilyMember?
    @State private var sent: String?
    @State private var editingMe = false
    @State private var editingGoal = false
    /// The kid whose progress a grown-up is looking at.
    @State private var viewingKid: FamilyMember?

    private let reactions = ["👏", "💪", "🔥", "⭐️", "🎉", "👋"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if store.data.familyLink == nil {
                        JoinFamilyCard()
                    } else if let family = store.family {
                        board(family)
                    } else {
                        Card {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(store.familyError ?? "Checking in with the family…").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background { if store.data.mode == .kid { KidBackground() } else { Color(.systemGroupedBackground).ignoresSafeArea() } }
            .navigationTitle("Family")
            .toolbar {
                if asSheet {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
                if store.data.familyLink != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button("Change my name or picture", systemImage: "person.crop.circle") { editingMe = true }
                            if store.data.mode == .adult {
                                Button("Set a family goal", systemImage: "flag.checkered") { editingGoal = true }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .navigationDestination(item: $viewingKid) { kid in
                KidProgressView(member: kid)
            }
            .sheet(isPresented: $editingMe) { EditFamilyProfileSheet().environmentObject(store) }
            .sheet(isPresented: $editingGoal) { FamilyGoalSheet().environmentObject(store) }
            .refreshable { await store.syncFamily() }
            .task { await store.syncFamily() }
            .onAppear {
                store.newCheers = []
                if store.demoScreen == "parentview" { viewingKid = store.family?.members.first { $0.id == "kid2" } }
            }
            .confirmationDialog(cheering.map { "Send \($0.name) a cheer" } ?? "", isPresented: Binding(
                get: { cheering != nil }, set: { if !$0 { cheering = nil } }), titleVisibility: .visible) {
                ForEach(reactions, id: \.self) { emoji in
                    Button(emoji) { send(emoji) }
                }
            }
        }
    }

    @ViewBuilder
    private func board(_ family: FamilySnapshot) -> some View {
        let today = FamilyClient.dayKey()
        let quest = FamilyQuest.progress(family)

        Card {
            HStack {
                Label(quest.isCustom ? "Our family goal" : "This week's family quest", systemImage: "map.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if store.data.mode == .adult {
                    Button(quest.isCustom ? "Change" : "Set our own") { editingGoal = true }
                        .font(.caption.weight(.semibold))
                }
            }
            Text(quest.isCustom ? "\(quest.emoji) \(quest.title)" : quest.title).font(.headline)
            ProgressView(value: quest.fraction).tint(.green)
            HStack {
                Text(String(format: "%.0f of %.0f km", quest.km, quest.targetKm)).font(.subheadline.weight(.semibold).monospacedDigit())
                Spacer()
                Text("\(quest.steps.formatted()) steps together").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                ForEach(Array(quest.contributions.enumerated()), id: \.offset) { _, person in
                    VStack(spacing: 2) {
                        Text(person.avatar).font(.title3)
                        Text("\(person.steps / 1000)k").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if !quest.note.isEmpty {
                Text(quest.note).font(.caption).foregroundStyle(.secondary)
            }
            if quest.fraction >= 1 || quest.completed {
                Label("Made it! Everyone played a part.", systemImage: "flag.checkered").font(.footnote.weight(.semibold)).foregroundStyle(.green)
            }
        }

        VStack(spacing: 10) {
            SectionTitle("Today")
            ForEach(family.members.sorted { rank($0, family, today) > rank($1, family, today) }) { member in
                memberRow(member, day: family.days[member.id]?[today], isMe: member.id == family.me)
            }
            if store.data.mode == .adult, family.members.contains(where: \.isKid) {
                Text("Tap one of the kids to see their quests and pocket money, send a message or set a challenge.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Everyone is scored against their own goal for the day, so the board is fair for all ages.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        // Grown-ups only: kids never see each other's screen time.
        if store.data.mode == .adult, family.members.contains(where: \.isKid) {
            ScreenParentCard(kids: family.members.filter(\.isKid))
        }

        if let sent {
            Label(sent, systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(.green)
        }

        let names = Dictionary(family.members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recent = family.cheers.sorted { $0.at > $1.at }.prefix(12)
        if !recent.isEmpty {
            VStack(spacing: 8) {
                SectionTitle("Cheers")
                ForEach(Array(recent)) { cheer in
                    HStack(alignment: .top, spacing: 10) {
                        Text(cheer.emoji).font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(names[cheer.from]?.name ?? "Someone") → \(cheer.to == family.me ? "you" : (names[cheer.to]?.name ?? "someone"))")
                                .font(.subheadline.weight(.medium))
                            if !cheer.text.isEmpty { Text(cheer.text).font(.footnote).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text(Date(timeIntervalSince1970: cheer.at / 1000).formatted(.relative(presentation: .named)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func rank(_ member: FamilyMember, _ family: FamilySnapshot, _ today: String) -> Int {
        family.days[member.id]?[today]?.score ?? -1
    }

    private func memberRow(_ member: FamilyMember, day: FamilyDay?, isMe: Bool) -> some View {
        // Grown-ups can open a kid's row for the full picture.
        let opens = store.data.mode == .adult && member.isKid
        let summary = opens ? store.family?.kids?[member.id] : nil
        return HStack(spacing: 12) {
            ZStack {
                Circle().stroke(Color.green.opacity(0.18), lineWidth: 6)
                Circle().trim(from: 0, to: Double(day?.score ?? 0) / 100)
                    .stroke(Color.green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(member.avatar).font(.title2)
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(isMe ? "\(member.name) (you)" : member.name).font(.subheadline.weight(.semibold))
                    if let streak = day?.streak, streak >= 3, member.isKid {
                        Text("🔥\(streak)").font(.caption.weight(.semibold))
                    }
                }
                if let day {
                    Text("\(day.steps.formatted()) steps · \(day.activeMinutes) active min").font(.caption).foregroundStyle(.secondary)
                    if !day.headline.isEmpty { Text(day.headline).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                } else {
                    Text("Nothing yet today").font(.caption).foregroundStyle(.secondary)
                }
                if let summary {
                    Text(String(format: "💰 $%.2f this week · level %d", summary.weekDollars, summary.level))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.purple)
                }
            }
            Spacer(minLength: 0)
            Text("\(day?.score ?? 0)%").font(.headline.monospacedDigit()).foregroundStyle(day == nil ? Color.secondary : Color.primary)
            if !isMe {
                Button {
                    cheering = member
                } label: {
                    Image(systemName: "hands.clap.fill")
                        .frame(width: 38, height: 38)
                        .background(Color.orange.opacity(0.15), in: Circle())
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cheer \(member.name)")
            }
            if opens {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if opens { viewingKid = member }
        }
    }

    private func send(_ emoji: String) {
        guard let member = cheering else { return }
        cheering = nil
        Task {
            do {
                try await FamilyClient().cheer(to: member.id, emoji: emoji)
                sent = "Sent \(emoji) to \(member.name)"
                await store.syncFamily()
            } catch {
                sent = error.localizedDescription
            }
        }
    }
}

/// Enter the family code to join. A grown-up does this on a kid's phone.
struct JoinFamilyCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var code = ""
    @State private var name = ""
    @State private var working = false
    @State private var errorText: String?

    private var defaultName: String {
        store.data.mode == .kid ? store.data.kid.name : store.data.profile.name
    }

    var body: some View {
        Card {
            Label("Join your family", systemImage: "person.3.fill").font(.headline)
            if ServerConfig.url == nil {
                Text("Family sharing isn't switched on in this build.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("See how everyone's going today, send each other cheers, and take on a weekly quest together. Only activity is shared: steps, active minutes, points and streaks. Weight and food stay on your own phone. On a kid's phone, their quests and pocket money are also shown to the grown-ups in the family.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextField("Your name", text: $name).textContentType(.givenName)
                Divider()
                SecureField("Family code", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
                }
                Button {
                    Task { await join() }
                } label: {
                    if working {
                        ProgressView().tint(.white)
                    } else {
                        Text("Join")
                    }
                }
                .buttonStyle(BigButtonStyle())
                .disabled(working || code.trimmingCharacters(in: .whitespaces).isEmpty || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear { if name.isEmpty { name = defaultName } }
    }

    private func join() async {
        working = true
        errorText = nil
        defer { working = false }
        hideKeyboard()
        do {
            let avatar = store.data.mode == .kid ? store.data.kid.avatar : "🙂"
            try await store.joinFamily(code: code, name: name.trimmingCharacters(in: .whitespaces), avatar: avatar)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// A compact family strip for the adults' Today screen.
struct FamilyStrip: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Button {
            store.showFamily = true
        } label: {
            HStack(spacing: 12) {
                if let family = store.family {
                    let today = FamilyClient.dayKey()
                    ForEach(family.members.prefix(6)) { member in
                        ZStack {
                            Circle().stroke(Color.green.opacity(0.18), lineWidth: 4)
                            Circle().trim(from: 0, to: Double(family.days[member.id]?[today]?.score ?? 0) / 100)
                                .stroke(Color.green, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text(member.avatar).font(.body)
                        }
                        .frame(width: 38, height: 38)
                    }
                    Spacer(minLength: 0)
                    if !store.newCheers.isEmpty {
                        Text("\(store.newCheers.count) new \(store.newCheers.first?.emoji ?? "👏")").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    }
                } else {
                    Image(systemName: "person.3.fill").foregroundStyle(.green)
                    Text(store.data.familyLink == nil ? "Join your family" : "Family").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
                    Spacer(minLength: 0)
                }
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// For Settings: who's using how much of the family's AI allowance this month.
struct FamilyUsageSection: View {
    @State private var usage: FamilyUsage?
    @State private var errorText: String?

    var body: some View {
        Section {
            if let usage {
                ForEach(usage.members) { row in
                    HStack {
                        Text(row.name)
                        Spacer()
                        Text("\(row.requests) requests · " + String(format: "US$%.2f of $%.0f", row.cost, row.limit))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(errorText ?? "Loading…").font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Family AI usage this month")
        } footer: {
            Text("Counted by the family server for everyone who uses the family's key. Each person has a monthly allowance; a phone with its own key in Settings isn't counted here.")
        }
        .task {
            do {
                usage = try await FamilyClient().usage()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

/// Change how you appear on the family board.
struct EditFamilyProfileSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var avatar = "🙂"
    @State private var saving = false

    private let grownUps = ["🙂", "😎", "🧔", "👨", "👩", "🧑", "👴", "👵", "👨‍🦱", "👩‍🦰", "👱‍♀️", "👨‍🦲", "🦸", "🏃", "🚴", "🏋️", "🧘", "⭐️"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Name on the family board") {
                    TextField("Name", text: $name).textContentType(.nickname)
                }
                Section("Picture") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                        ForEach(store.data.mode == .kid ? KidLook.avatars : grownUps, id: \.self) { option in
                            Button {
                                avatar = option
                            } label: {
                                Text(option)
                                    .font(.title)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(avatar == option ? Color.orange.opacity(0.25) : Color(.tertiarySystemFill),
                                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("You")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            let trimmed = name.trimmingCharacters(in: .whitespaces)
                            if store.data.mode == .kid { store.data.kid.avatar = avatar }
                            await store.updateFamilyProfile(name: trimmed, avatar: avatar)
                            dismiss()
                        }
                    }
                    .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                name = store.data.familyLink?.name ?? ""
                avatar = store.data.familyLink?.avatar ?? "🙂"
            }
        }
    }
}

/// Set the family's own goal: a place to "walk" to together, however long it takes.
struct FamilyGoalSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var km: Double?
    @State private var emoji = "🏁"
    @State private var fromMonday = false
    @State private var working = false
    @State private var errorText: String?

    private let emojis = ["🏁", "👵", "👴", "🏖️", "🏔️", "🎢", "🏟️", "🌏", "🦘", "🐨", "🚀", "🎄"]
    /// Rough road distances from Brisbane, as a starting point.
    private let ideas: [(String, Double, String)] = [
        ("Walk to Grandma's in Townsville", 1350, "👵"), ("Walk to the Gold Coast", 80, "🏖️"),
        ("Walk to Sydney", 915, "🌏"), ("Walk to Cairns", 1700, "🐨"), ("Walk to Melbourne", 1770, "🏟️"), ("Walk to Uluru", 3000, "🦘"),
    ]

    private var estimate: String? {
        guard let km, km > 0 else { return nil }
        let people = max(store.family?.members.count ?? 4, 1)
        let perWeek = Double(people) * 8_500 * 7 * 0.0007
        let weeks = km / perWeek
        return weeks < 1.5
            ? String(format: "About %.0f days if everyone averages 8,500 steps a day.", (weeks * 7).rounded(.up))
            : String(format: "About %.0f weeks if everyone averages 8,500 steps a day.", weeks.rounded(.up))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Walk to Grandma's in Townsville", text: $title)
                    LabeledContent("Distance (km)") {
                        TextField("km", value: $km, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    if let estimate { Text(estimate).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Our goal")
                } footer: {
                    Text("Everyone's steps are added together and turned into kilometres. Look the distance up in Maps, or make it up.")
                }
                Section("Picture") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(emojis, id: \.self) { option in
                                Button {
                                    emoji = option
                                } label: {
                                    Text(option).font(.title2).frame(width: 44, height: 44)
                                        .background(emoji == option ? Color.orange.opacity(0.25) : Color(.tertiarySystemFill), in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Section("Ideas (from Brisbane, roughly)") {
                    ForEach(ideas.indices, id: \.self) { index in
                        let idea = ideas[index]
                        Button {
                            title = idea.0
                            km = idea.1
                            emoji = idea.2
                        } label: {
                            HStack {
                                Text("\(idea.2) \(idea.0)").foregroundStyle(Color.primary)
                                Spacer()
                                Text("\(Int(idea.1)) km").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    Toggle("Count steps from Monday", isOn: $fromMonday)
                } footer: {
                    Text("Off: the goal starts from today. On: this week's steps so far count too.")
                }
                if let errorText {
                    Section { Label(errorText, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red) }
                }
                if store.family?.quest != nil {
                    Section {
                        Button("Go back to the weekly walk", role: .destructive) {
                            Task {
                                try? await FamilyClient().clearGoal()
                                await store.syncFamily()
                                dismiss()
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Family goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { Task { await start() } }
                        .disabled(working || title.trimmingCharacters(in: .whitespaces).isEmpty || (km ?? 0) < 1)
                }
            }
            .onAppear {
                if let goal = store.family?.quest {
                    title = goal.title
                    km = goal.km
                    emoji = goal.emoji
                }
            }
        }
    }

    private func start() async {
        working = true
        errorText = nil
        defer { working = false }
        let startDate = fromMonday ? KidGame.weekStart(Date()) : Date()
        do {
            try await FamilyClient().setGoal(title: title.trimmingCharacters(in: .whitespaces), km: km ?? 0, emoji: emoji,
                                             startDay: FamilyClient.dayKey(startDate))
            await store.syncFamily()
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
