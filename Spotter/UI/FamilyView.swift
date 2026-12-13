import SwiftUI

/// The family board: everyone's progress today against their own goal, the weekly quest, and cheers.
struct FamilyView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// True when shown as a sheet (adults), false as a tab (kids).
    var asSheet = false
    @State private var cheering: FamilyMember?
    @State private var sent: String?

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
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Family")
            .toolbar {
                if asSheet {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .refreshable { await store.syncFamily() }
            .task { await store.syncFamily() }
            .onAppear { store.newCheers = [] }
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
            Label("This week's family quest", systemImage: "map.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(quest.title).font(.headline)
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
            if quest.fraction >= 1 {
                Label("Made it! Everyone played a part.", systemImage: "flag.checkered").font(.footnote.weight(.semibold)).foregroundStyle(.green)
            }
        }

        VStack(spacing: 10) {
            SectionTitle("Today")
            ForEach(family.members.sorted { rank($0, family, today) > rank($1, family, today) }) { member in
                memberRow(member, day: family.days[member.id]?[today], isMe: member.id == family.me)
            }
            Text("Everyone is scored against their own goal for the day, so the board is fair for all ages.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
        HStack(spacing: 12) {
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
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                Text("See how everyone's going today, send each other cheers, and take on a weekly quest together. Only activity is shared: steps, active minutes, points and streaks. Weight and food stay on your own phone.")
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
