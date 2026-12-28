import SwiftUI
import UIKit

// The kids' side of the app: quests, plate checks and rewards. No calories, weight or gym program here.

struct KidRootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $store.selectedTab) {
            KidTodayView()
                .tabItem { Label("Today", systemImage: "star.fill") }
                .tag(0)
            KidPlateView()
                .tabItem { Label("My plate", systemImage: "fork.knife") }
                .tag(1)
            KidRewardsView()
                .tabItem { Label("Rewards", systemImage: "trophy.fill") }
                .tag(2)
            FamilyView()
                .tabItem { Label("Family", systemImage: "person.3.fill") }
                .tag(3)
        }
        .tint(.purple)
        .overlay {
            if let celebration = store.kidCelebration {
                CelebrationOverlay(celebration: celebration) { id in
                    if store.kidCelebration?.id == id { withAnimation { store.kidCelebration = nil } }
                }
                .id(celebration.id)
                .transition(.opacity)
            }
        }
        .screenCoachSheets()
        .task { await store.refreshKidDay() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await store.refreshKidDay()
                    await store.syncFamily()
                }
            }
        }
    }
}

// MARK: - Today

struct KidTodayView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showParents = false
    @State private var customising = false
    /// What had been finished the last time we looked, so only new wins are celebrated.
    @State private var seenDone: Set<String>?
    @State private var seenLevel: Int?

    var body: some View {
        let day = store.kidToday
        let quests = KidGame.quests(day: day, plates: store.platesToday, profile: store.data.kid)
        let today = quests.map(\.earned).reduce(0, +)
        let streak = KidGame.streak(data: store.data)
        let challenges = store.kidChallenges
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header(points: today, streak: streak)
                    ScreenCard()
                    if !challenges.isEmpty {
                        VStack(spacing: 10) {
                            ForEach(challenges) { challenge in
                                KidChallengeCard(challenge: challenge)
                            }
                        }
                    }
                    ChestCard(finished: quests.filter(\.done).count)
                    VStack(spacing: 10) {
                        SectionTitle("Today's quests")
                        ForEach(Array(quests.enumerated()), id: \.element.id) { index, quest in
                            QuestRow(quest: quest, day: day)
                                .popIn(delay: Double(index) * 0.05)
                        }
                    }
                    if !store.data.healthEnabled {
                        Card {
                            Label("Ask a grown-up to connect Apple Health", systemImage: "heart.fill").font(.subheadline.weight(.semibold))
                            Text("Then your steps and active minutes count by themselves.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(16)
            }
            .background { KidBackground() }
            .navigationTitle(store.data.kid.name.isEmpty ? "Today" : "Hi \(store.data.kid.name)!")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        customising = true
                    } label: {
                        Image(systemName: "paintbrush.fill")
                    }
                    .accessibilityLabel("Make it yours")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showParents = true
                    } label: {
                        Image(systemName: "lock.fill")
                    }
                    .accessibilityLabel("Grown-ups")
                }
            }
            .sheet(isPresented: $showParents) {
                ParentArea().environmentObject(store)
            }
            .sheet(isPresented: $customising) {
                KidCustomiseSheet().environmentObject(store)
            }
            .onAppear {
                if seenDone == nil { seenDone = Set(quests.filter(\.done).map(\.id)) }
                if seenLevel == nil { seenLevel = KidGame.level(total: KidGame.totalPoints(data: store.data)).level }
                if store.demoScreen == "kidparty" {
                    store.kidCelebration = Celebration(emoji: "⭐️", title: "All-rounder bonus!", points: 2, big: true)
                }
            }
            .onChange(of: quests.filter(\.done).map(\.id)) { _, done in
                celebrate(done: Set(done), quests: quests, total: today)
            }
            .onChange(of: today) { _, _ in store.checkChallenges() }
            .refreshable {
                await store.refreshKidDay()
                await store.syncFamily()
            }
        }
    }

    /// Works out what's newly finished and picks the best thing to celebrate.
    private func celebrate(done: Set<String>, quests: [KidGame.Quest], total: Int) {
        let before = seenDone ?? done
        seenDone = done
        let fresh = quests.filter { done.contains($0.id) && !before.contains($0.id) }
        let level = KidGame.level(total: KidGame.totalPoints(data: store.data)).level
        let levelledUp = seenLevel.map { level > $0 } ?? false
        seenLevel = level
        guard !fresh.isEmpty || levelledUp else { return }
        if total >= KidGame.maxPerDay {
            store.kidCelebration = Celebration(emoji: "🏆", title: "Perfect day! Every quest done.", points: total, big: true)
        } else if levelledUp {
            store.kidCelebration = Celebration(emoji: "🚀", title: "Level \(level)! You levelled up.", points: fresh.map(\.points).reduce(0, +), big: true)
        } else if let best = fresh.max(by: { ($0.kind == .bonus ? 10 : $0.points) < ($1.kind == .bonus ? 10 : $1.points) }) {
            store.kidCelebration = Celebration(emoji: best.emoji, title: "\(best.title) done!", points: best.points,
                                      big: best.points >= 3 || best.kind == .bonus)
        }
    }

    private func header(points: Int, streak: Int) -> some View {
        let level = KidGame.level(total: KidGame.totalPoints(data: store.data))
        let bonus = KidGame.bonusPoints(on: Date(), data: store.data)
        return Card {
            HStack(spacing: 16) {
                KidBuddy(avatar: store.data.kid.avatar, points: points)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(points + bonus)")
                            .font(.system(size: 34, weight: .heavy, design: .rounded))
                            .foregroundStyle(.purple)
                            .contentTransition(.numericText())
                            .animation(.snappy, value: points + bonus)
                        Text("points today").font(.headline)
                    }
                    if bonus > 0 {
                        Text("including \(bonus) bonus ⭐️").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    }
                    Text("Level \(level.level)").font(.subheadline.weight(.semibold)).foregroundStyle(.purple)
                    ProgressView(value: Double(level.into), total: Double(level.size)).tint(.purple)
                        .animation(.easeOut(duration: 0.6), value: level.into)
                    Text("\(level.size - level.into) points to level \(level.level + 1)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if streak > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill").symbolEffect(.pulse, options: .repeating)
                    Text("\(streak)-day streak! Keep it going.")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            }
            Text("Tap your buddy to play.").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

private struct QuestRow: View {
    var quest: KidGame.Quest
    var day: KidDay
    @EnvironmentObject private var store: AppStore
    @State private var pop = false
    @State private var showTip = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(quest.emoji)
                    .font(.title)
                    .frame(width: 50, height: 50)
                    .background((quest.done ? Color.green : Color.purple).opacity(0.14), in: Circle())
                    .scaleEffect(pop ? 1.4 : 1)
                    .rotationEffect(.degrees(pop ? 18 : 0))
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(quest.title).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(quest.done ? "+\(quest.points) ✓" : "\(quest.earned)/\(quest.points)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(quest.done ? Color.green : Color.secondary)
                            .contentTransition(.numericText())
                    }
                    Text(quest.detail).font(.caption).foregroundStyle(.secondary)
                    ProgressView(value: quest.progress).tint(quest.done ? .green : .purple)
                        .animation(.easeOut(duration: 0.6), value: quest.progress)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { showTip.toggle() }
                }
                action
            }
            if quest.kind == .water {
                WaterDrops(count: day.water, goal: store.data.kid.waterGoal) { glasses in
                    store.updateKidDay { $0.water = glasses }
                }
                .padding(.leading, 62)
            }
            if showTip {
                Text(KidGame.tip(quest.kind))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onChange(of: quest.done) { _, done in
            guard done else { return }
            withAnimation(.spring(response: 0.25, dampingFraction: 0.35)) { pop = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.5)) { pop = false }
            }
        }
    }

    /// The button for quests that are ticked off by hand.
    @ViewBuilder
    private var action: some View {
        switch quest.kind {
        case .water:
            tap("plus") { store.updateKidDay { $0.water += 1 } }
        case .outside:
            tap(day.playedOutside ? "checkmark" : "plus", on: day.playedOutside) {
                store.updateKidDay { $0.playedOutside.toggle() }
            }
        case .sleep where day.sleepHours == nil:
            tap(day.bedOnTime ? "checkmark" : "plus", on: day.bedOnTime) {
                store.updateKidDay { $0.bedOnTime.toggle() }
            }
        case .active where day.activeMinutes == nil:
            tap(day.activeByHand ? "checkmark" : "plus", on: day.activeByHand) {
                store.updateKidDay { $0.activeByHand.toggle() }
            }
        case .plates, .colour:
            tap("camera.fill") { store.selectedTab = 1 }
        default:
            EmptyView()
        }
    }

    private func tap(_ symbol: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.bold))
                .frame(width: 38, height: 38)
                .background(on ? Color.green : Color.purple.opacity(0.15), in: Circle())
                .foregroundStyle(on ? Color.white : Color.purple)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Plate check

struct KidPlateView: View {
    @EnvironmentObject private var store: AppStore
    @State private var checking = false
    @State private var showing: PlateCheck?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Button {
                        checking = true
                    } label: {
                        Label("Check my plate", systemImage: "camera.fill")
                    }
                    .buttonStyle(BigButtonStyle())
                    .tint(.purple)

                    todayGroups

                    let recent = store.data.plates.sorted { $0.date > $1.date }.prefix(30)
                    if recent.isEmpty {
                        Card {
                            Text("Snap a photo of your meal").font(.headline)
                            Text("You'll see what food groups are on your plate and earn a point every time you check one. Treats count too — every plate you check is a point.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(spacing: 8) {
                            SectionTitle("My plates")
                            ForEach(Array(recent)) { plate in
                                Button {
                                    showing = plate
                                } label: {
                                    PlateRow(plate: plate)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background { KidBackground() }
            .navigationTitle("My plate")
            .sheet(isPresented: $checking) {
                PlateCheckSheet().environmentObject(store)
            }
            .sheet(item: $showing) { plate in
                NavigationStack {
                    ScrollView { PlateResult(plate: plate).padding(16) }
                        .background(Color(.systemGroupedBackground))
                        .navigationTitle(plate.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = nil } }
                        }
                }
            }
        }
    }

    /// Which food groups have turned up today.
    private var todayGroups: some View {
        let seen = Set(store.platesToday.flatMap(\.groups))
        let main = FoodGroup.allCases.filter { $0 != .sometimes }
        return Card {
            Text("Food groups today").font(.headline)
            HStack(spacing: 6) {
                ForEach(main) { group in
                    VStack(spacing: 4) {
                        Text(group.emoji)
                            .font(.title2)
                            .frame(width: 48, height: 48)
                            .background(seen.contains(group) ? Color.green.opacity(0.2) : Color(.tertiarySystemFill), in: Circle())
                            .opacity(seen.contains(group) ? 1 : 0.4)
                        Text(group.title).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            let count = main.filter { seen.contains($0) }.count
            Text(count == main.count ? "All five today. Amazing!" : "\(count) of 5 so far today.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct PlateRow: View {
    var plate: PlateCheck

    var body: some View {
        HStack(spacing: 12) {
            if plate.photoFile != nil {
                StoredPhoto(file: plate.photoFile)
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text("🍽️").font(.title).frame(width: 58, height: 58)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(plate.title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(2)
                Text(plate.groups.map(\.emoji).joined(separator: " ")).font(.subheadline)
                Text(plate.date.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// What the kid sees about a plate: food groups, a portion check, a cheer and a tip.
struct PlateResult: View {
    var plate: PlateCheck

    var body: some View {
        VStack(spacing: 14) {
            if plate.photoFile != nil {
                StoredPhoto(file: plate.photoFile)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Card {
                Text(plate.title).font(.title3.bold())
                if !plate.cheer.isEmpty {
                    Text(plate.cheer).font(.body)
                }
            }
            Card {
                Text("On your plate").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(Array(plate.groups.enumerated()), id: \.element.id) { index, group in
                        Text("\(group.emoji) \(group.title)")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity)
                            .background((group == .sometimes ? Color.orange : Color.green).opacity(0.16), in: Capsule())
                            .popIn(delay: 0.15 + Double(index) * 0.1)
                    }
                }
                if !plate.foods.isEmpty {
                    Text(plate.foods.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Card {
                Text("How much").font(.headline)
                HStack(spacing: 6) {
                    portion("A little", .small)
                    portion("Just right", .justRight)
                    portion("A lot", .large)
                }
            }
            if !plate.tip.isEmpty {
                Card {
                    Label("Try next time", systemImage: "lightbulb.fill")
                        .font(.headline)
                        .labelStyle(TintedIconLabel(color: .yellow))
                    Text(plate.tip).font(.body)
                }
            }
        }
    }

    private func portion(_ title: String, _ value: PlateCheck.Portion) -> some View {
        Text(title)
            .font(.subheadline.weight(plate.portion == value ? .bold : .regular))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(plate.portion == value ? Color.purple.opacity(0.2) : Color(.tertiarySystemFill),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(plate.portion == value ? Color.purple : Color.secondary)
    }
}

struct PlateCheckSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var photo: UIImage?
    @State private var note = ""
    @State private var working = false
    @State private var errorText: String?
    @State private var result: PlateCheck?
    @State private var earned = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let result {
                        Label("+\(earned) point\(earned == 1 ? "" : "s")!", systemImage: "star.fill")
                            .font(.title2.bold())
                            .foregroundStyle(.purple)
                            .popIn()
                        PlateResult(plate: result)
                        Button("Done") { dismiss() }.buttonStyle(BigButtonStyle())
                    } else {
                        if let photo {
                            Image(uiImage: photo)
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity)
                                .frame(height: 240)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        } else {
                            Card {
                                Text("Take a photo of your whole plate").font(.headline)
                                Text("Hold your phone above it so everything is in the picture.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        PhotoSourceButtons(maxSelection: 1) { images in
                            photo = images.first
                            errorText = nil
                        }
                        Card {
                            Text("Want to say what it is? (you don't have to)").font(.subheadline)
                            TextField("e.g. chicken wrap and a juice", text: $note, axis: .vertical).lineLimit(1...3)
                        }
                        if let errorText {
                            Label(errorText, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
                        }
                        Button {
                            Task { await check() }
                        } label: {
                            if working {
                                HStack(spacing: 8) {
                                    ProgressView().tint(.white)
                                    Text("Looking at your plate…")
                                }
                            } else {
                                Label("Check it", systemImage: "sparkles")
                            }
                        }
                        .buttonStyle(BigButtonStyle())
                        .disabled(working || (photo == nil && note.trimmingCharacters(in: .whitespaces).isEmpty))

                        if !Keychain.hasKey || errorText != nil {
                            Button("Just log it without checking") { logPlain() }
                                .font(.subheadline)
                                .disabled(photo == nil && note.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Check my plate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                if result == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(working) }
                }
            }
            .interactiveDismissDisabled(working)
        }
    }

    private func check() async {
        working = true
        errorText = nil
        defer { working = false }
        hideKeyboard()
        let jpeg = photo?.downscaledJPEG(maxEdge: 1280)
        do {
            let review = try await ClaudeClient().checkPlate(photo: jpeg, description: note, age: store.data.kid.age)
            var plate = PlateCheck(meal: Meal.likely(), title: review.title, foods: review.foods,
                                   groups: review.groups.compactMap(FoodGroup.init(rawValue:)),
                                   portion: PlateCheck.Portion(rawValue: review.portion) ?? .justRight,
                                   cheer: review.cheer, tip: review.tip, calories: max(review.calories, 0))
            if let jpeg { plate.photoFile = AppStore.savePhoto(jpeg) }
            save(plate)
        } catch {
            errorText = "Couldn't check that one. You can try again, or just log it."
        }
    }

    /// Logging still earns the point when the checker isn't available: the habit is what counts.
    private func logPlain() {
        var plate = PlateCheck(meal: Meal.likely(), title: note.trimmingCharacters(in: .whitespaces).isEmpty ? "My plate" : note,
                               cheer: "Logged! Nice work keeping track.")
        if let jpeg = photo?.downscaledJPEG(maxEdge: 1280) { plate.photoFile = AppStore.savePhoto(jpeg) }
        save(plate)
    }

    private func save(_ plate: PlateCheck) {
        let before = KidGame.points(on: Date(), data: store.data)
        store.data.plates.append(plate)
        earned = max(KidGame.points(on: Date(), data: store.data) - before, 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        result = plate
    }
}

// MARK: - Rewards

struct KidRewardsView: View {
    @EnvironmentObject private var store: AppStore
    /// Starts at zero so the money counts up and the bars grow when the tab opens.
    @State private var grown = false

    var body: some View {
        let start = KidGame.weekStart(Date())
        let points = KidGame.weekPoints(starting: start, data: store.data)
        let money = KidGame.dollars(points: points, rewards: store.data.rewards)
        let capPoints = Int((store.data.rewards.weeklyCap / max(store.data.rewards.dollarsPer100, 0.01) * 100).rounded())
        let badges = KidGame.badges(data: store.data)
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Card {
                        Text("THIS WEEK").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline) {
                            Text(String(format: "$%.2f", grown ? money : 0)).font(.system(size: 44, weight: .bold, design: .rounded))
                                .contentTransition(.numericText())
                            Text("pocket money earned").font(.subheadline).foregroundStyle(.secondary)
                        }
                        CoinRow(dollars: money)
                        ProgressView(value: grown ? min(Double(points), Double(capPoints)) : 0, total: Double(max(capPoints, 1))).tint(.purple)
                        HStack {
                            Text("\(points) points").font(.footnote.weight(.semibold))
                            Spacer()
                            Text(String(format: "100 points = $%.0f · most you can earn: $%.0f", store.data.rewards.dollarsPer100, store.data.rewards.weeklyCap))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    weekStrip(start: start)

                    VStack(spacing: 8) {
                        SectionTitle("Badges · \(badges.filter(\.earned).count) of \(badges.count)")
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            ForEach(badges) { badge in
                                BadgeTile(badge: badge)
                            }
                        }
                        Text("Tap a badge to give it a spin.").font(.caption).foregroundStyle(.secondary)
                    }

                    StickerBook(owned: store.data.stickers)

                    if !store.data.payouts.isEmpty {
                        VStack(spacing: 8) {
                            SectionTitle("Paid")
                            ForEach(store.data.payouts.sorted { $0.weekStart > $1.weekStart }.prefix(8)) { payout in
                                HStack {
                                    Text("Week of \(payout.weekStart.formatted(.dateTime.day().month(.abbreviated)))").font(.subheadline)
                                    Spacer()
                                    Text(String(format: "%d points · $%.2f", payout.points, payout.amount))
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background { KidBackground() }
            .navigationTitle("Rewards")
            .onAppear {
                withAnimation(.spring(response: 0.9, dampingFraction: 0.75).delay(0.15)) { grown = true }
            }
            .onDisappear { grown = false }
        }
    }

    private func weekStrip(start: Date) -> some View {
        Card {
            Text("Points each day").font(.headline)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<7, id: \.self) { offset in
                    let day = Calendar.current.date(byAdding: .day, value: offset, to: start) ?? start
                    let points = KidGame.points(on: day, data: store.data)
                    let future = day > Date()
                    VStack(spacing: 4) {
                        Text(future ? "" : "\(points)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Calendar.current.isDateInToday(day) ? Color.purple : Color.purple.opacity(0.45))
                            .frame(height: max(min(CGFloat(points) / CGFloat(KidGame.maxPerDay), 1) * 80 * (grown ? 1 : 0.05), future ? 0 : 3))
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 116, alignment: .bottom)
        }
    }
}

// MARK: - Grown-ups

/// Settings, goals, pocket money and the calorie view, behind the PIN a parent set during setup.
struct ParentArea: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var entered = ""
    @State private var unlocked = false
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Group {
                if unlocked || store.data.kid.parentPIN.isEmpty {
                    if store.data.screenCompanion { ScreenCompanionSettings() } else { settings }
                } else {
                    gate
                }
            }
            .navigationTitle("Grown-ups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var gate: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
            Text("Enter the grown-up PIN").font(.headline)
            SecureField("PIN", text: $entered)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.title2.monospacedDigit())
                .padding(12)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxWidth: 180)
                .onChange(of: entered) { _, value in
                    if value == store.data.kid.parentPIN { unlocked = true }
                }
            Spacer()
        }
        .padding(30)
    }

    private var settings: some View {
        let thisWeek = KidGame.weekStart(Date())
        let lastWeek = Calendar.current.date(byAdding: .day, value: -7, to: thisWeek) ?? thisWeek
        return Form {
            Section {
                NavigationLink("Screen time coach") { ScreenSetupView() }
            } footer: {
                Text("Break prompts, bedtime and a daily limit for games, videos and scrolling on this device.")
            }

            Section {
                payRow("This week so far", week: thisWeek, payable: false)
                payRow("Last week", week: lastWeek, payable: true)
            } header: {
                Text("Pocket money")
            } footer: {
                Text("Pay the amount in Spriggy, then tap Mark paid so it shows on the Rewards tab. Points come from being active, sleeping well, and checking plates — whatever is on them.")
            }

            Section("Reward rules") {
                LabeledContent("Dollars for 100 points") {
                    TextField("$", value: $store.data.rewards.dollarsPer100, format: .number)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
                LabeledContent("Most in one week") {
                    TextField("$", value: $store.data.rewards.weeklyCap, format: .number)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
            }

            Section {
                TextField("Name", text: $store.data.kid.name)
                Stepper("Age \(store.data.kid.age)", value: $store.data.kid.age, in: 4...17)
                Stepper("Steps goal \(store.data.kid.stepsGoal.formatted())", value: $store.data.kid.stepsGoal, in: 3_000...20_000, step: 500)
                Stepper("Active minutes \(store.data.kid.activeMinutesGoal)", value: $store.data.kid.activeMinutesGoal, in: 20...120, step: 5)
                Stepper(String(format: "Sleep goal %.1f hours", store.data.kid.sleepHoursGoal), value: $store.data.kid.sleepHoursGoal, in: 7...12, step: 0.5)
                Stepper("Water \(store.data.kid.waterGoal) glasses", value: $store.data.kid.waterGoal, in: 2...10)
            } header: {
                Text("Goals")
            } footer: {
                Text("Defaults follow Australian guidelines for 5–13 year olds: 60 active minutes a day and 9–11 hours of sleep.")
            }

            Section {
                if store.data.healthEnabled {
                    Label("Apple Health connected", systemImage: "heart.fill").foregroundStyle(.pink)
                    Button("Refresh activity now") { Task { await store.refreshKidDay() } }
                } else {
                    Button("Connect Apple Health") {
                        Task {
                            await store.connectHealth()
                            await store.refreshKidDay()
                        }
                    }
                }
            } footer: {
                Text("Steps come from the iPhone; active minutes and sleep need an Apple Watch. Until then, those quests are ticked by hand.")
            }

            Section {
                let recent = store.data.plates.sorted { $0.date > $1.date }.prefix(14)
                if recent.isEmpty {
                    Text("No plates checked yet").foregroundStyle(.secondary)
                }
                ForEach(Array(recent)) { plate in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plate.title).font(.subheadline).lineLimit(1)
                            Text(plate.date.formatted(.dateTime.weekday(.abbreviated).day().hour().minute()))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(plate.calories.map { "≈ \($0) kcal" } ?? "–").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Plates, with estimated energy")
            } footer: {
                Text("Rough estimates, for you only. They never appear on the kids' screens.")
            }

            Section {
                if let link = store.data.familyLink {
                    Label("In the family as \(link.name)", systemImage: "person.3.fill").foregroundStyle(.green)
                    Button("Leave the family", role: .destructive) { Task { await store.leaveFamily() } }
                } else {
                    Text("Join from the Family tab with the family code.").font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Family")
            }

            Section("AI usage this month") {
                let usage = UsageLog.shared.thisMonth()
                LabeledContent("Plate checks", value: "\(usage.requests)")
                LabeledContent("Estimated cost", value: String(format: "US$%.2f", usage.cost))
            }

            Section {
                TextField("Grown-up PIN", text: $store.data.kid.parentPIN).keyboardType(.numberPad)
                Button("Erase everything on this phone", role: .destructive) { confirmReset = true }
            }
        }
        .confirmationDialog("Erase all data?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Erase everything", role: .destructive) {
                store.resetEverything()
                dismiss()
            }
        }
    }

    private func payRow(_ title: String, week: Date, payable: Bool) -> some View {
        let points = KidGame.weekPoints(starting: week, data: store.data)
        let amount = KidGame.dollars(points: points, rewards: store.data.rewards)
        let paid = store.data.payouts.contains { $0.weekStart == week }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text("\(points) points").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(String(format: "$%.2f", amount)).font(.headline.monospacedDigit())
            if payable {
                if paid {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Mark paid") {
                        store.data.payouts.append(Payout(weekStart: week, points: points, amount: amount))
                    }
                    .buttonStyle(.bordered)
                    .disabled(points == 0)
                }
            }
        }
    }
}

// MARK: - Setup

/// First-run setup for a kid's phone. A grown-up does this with them.
struct KidSetupView: View {
    var onBack: () -> Void
    @EnvironmentObject private var store: AppStore
    @State private var kid = KidProfile()
    @State private var healthConnected = false

    private let avatars = Array(KidLook.avatars.prefix(18))

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Card {
                        Text("Who's this for?").font(.headline)
                        TextField("First name", text: $kid.name).textContentType(.givenName).font(.title3)
                        Stepper("Age \(kid.age)", value: $kid.age, in: 4...17)
                    }
                    Card {
                        Text("Pick your character").font(.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                            ForEach(avatars, id: \.self) { avatar in
                                Button {
                                    kid.avatar = avatar
                                } label: {
                                    Text(avatar)
                                        .font(.title)
                                        .frame(maxWidth: .infinity, minHeight: 46)
                                        .background(kid.avatar == avatar ? Color.purple.opacity(0.25) : Color(.tertiarySystemFill),
                                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Card {
                        Label("Apple Health", systemImage: "heart.fill").font(.headline).foregroundStyle(.pink)
                        Text("Lets steps, active minutes and sleep from the iPhone and Apple Watch count toward quests by themselves.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if healthConnected {
                            Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Connect Apple Health") {
                                Task {
                                    await store.connectHealth()
                                    healthConnected = store.data.healthEnabled
                                }
                            }
                            .buttonStyle(BigButtonStyle(prominent: false))
                        }
                    }
                    Card {
                        Label("Grown-up PIN", systemImage: "lock.fill").font(.headline)
                        Text("A parent chooses this. It opens the grown-ups area: goals, pocket money and settings.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        TextField("4 digits", text: $kid.parentPIN)
                            .keyboardType(.numberPad)
                            .font(.title3.monospacedDigit())
                    }
                }
                .padding(16)
                .padding(.bottom, 90)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Kid setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KeyboardDoneButton()
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button("Let's go!") {
                    kid.name = kid.name.trimmingCharacters(in: .whitespaces)
                    store.data.kid = kid
                    store.data.mode = .kid
                    store.selectedTab = 0
                    store.data.onboarded = true
                    Task { await store.refreshKidDay() }
                }
                .buttonStyle(BigButtonStyle())
                .disabled(kid.name.trimmingCharacters(in: .whitespaces).isEmpty || kid.parentPIN.count < 4)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
    }
}
