import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var apiKey = ""
    @State private var hasKey = Keychain.hasOwnKey
    @State private var usage = UsageLog.shared.thisMonth()
    @State private var showTravel = false
    @State private var editingGym: Gym?
    @State private var confirmReset = false
    @State private var profileChanged = false

    var body: some View {
        NavigationStack {
            Form {
                Section("You") {
                    NavigationLink {
                        ScrollView {
                            ProfileForm(profile: $store.data.profile).padding(16)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .background(Color(.systemGroupedBackground))
                        .navigationTitle("About you")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { KeyboardDoneButton() }
                        .onDisappear { profileChanged = true }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.data.profile.name.isEmpty ? "Profile" : store.data.profile.name)
                            Text("\(store.data.profile.goal.title) · \(store.data.profile.experience.title) · \(store.data.profile.daysPerWeek)×\(store.data.profile.sessionMinutes) min")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if profileChanged {
                        Text("Changed your goal or schedule? Use Redesign on the Program tab to rebuild your plan around it.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if hasKey {
                        Label("Claude API key saved", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        Button("Remove key", role: .destructive) {
                            Keychain.apiKey = nil
                            hasKey = false
                        }
                    } else {
                        if Keychain.canUseFamilyServer {
                            Label("Included through your family — nothing to set up", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                        } else if BuiltInKey.isPresent {
                            Label("Included with this build — nothing to set up", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                        }
                        SecureField(BuiltInKey.isPresent ? "Use your own key instead (optional)" : "sk-ant-…", text: $apiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Save key") {
                            Keychain.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            apiKey = ""
                            hasKey = Keychain.hasOwnKey
                        }
                        .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text("AI coach")
                } footer: {
                    Text("Powers photo recognition, program design, food estimates and coach chat. Your photos, training and food data are sent to Anthropic's API only when you use those features. Your own key, if you add one from console.anthropic.com, is kept in this iPhone's Keychain and used instead of the shared one.")
                }

                Section {
                    if let link = store.data.familyLink {
                        Label("In the family as \(link.name)", systemImage: "person.3.fill").foregroundStyle(.green)
                        Button("Leave the family", role: .destructive) { Task { await store.leaveFamily() } }
                    } else if ServerConfig.url != nil {
                        Button("Join your family") {
                            dismiss()
                            // Give this sheet a moment to close before the Family one opens.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { store.showFamily = true }
                        }
                    } else {
                        Text("Not available in this build").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Family")
                } footer: {
                    Text("Shares only activity: steps, active minutes, workouts done and streaks. Weight, body fat and food stay on this phone.")
                }

                if store.data.familyLink != nil && Keychain.canUseFamilyServer {
                    FamilyUsageSection()
                }

                Section {
                    LabeledContent("Requests", value: "\(usage.requests)")
                    LabeledContent("Estimated cost", value: String(format: "US$%.2f", usage.cost))
                    if BuiltInKey.isPresent && !hasKey {
                        LabeledContent("Monthly allowance", value: String(format: "US$%.0f", BuiltInKey.monthlyLimitUSD))
                    }
                    ForEach(usage.rows) { row in
                        HStack {
                            Text(row.feature).font(.footnote)
                            Spacer()
                            Text("\(row.requests) × · " + String(format: "$%.2f", row.cost))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("AI usage this month")
                } footer: {
                    Text("Counted on this phone from what each request used, at Claude list prices. The Anthropic Console has the exact bill.")
                }

                Section {
                    if store.data.healthEnabled {
                        Label("Connected", systemImage: "heart.fill").foregroundStyle(.pink)
                        Toggle("Save workouts to Health", isOn: $store.data.saveWorkoutsToHealth)
                        Button("Refresh now") { Task { await store.refreshHealth() } }
                        if let lines = store.data.health?.summaryLines {
                            ForEach(lines, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                        }
                    } else if HealthKitManager.shared.isAvailable {
                        Button("Connect Apple Health") { Task { await store.connectHealth() } }
                    } else {
                        Text("Not available on this device").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("With Spotter installed on your Apple Watch, starting a workout here starts it on the Watch too: it records heart rate and energy and saves the workout. Don't also start one in the Watch's Workout app, or you'll get two.")
                }

                Section {
                    ForEach(store.data.gyms) { gym in
                        Button {
                            editingGym = gym
                        } label: {
                            HStack {
                                Image(systemName: gym.kind == .travel ? "airplane" : "house.fill")
                                    .foregroundStyle(gym.kind == .travel ? Color.blue : Color.orange)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(gym.name).foregroundStyle(Color.primary)
                                    Text("\(gym.equipment.count) pieces of equipment").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if gym.id == store.activeGym?.id { Pill(text: "Training here", color: .green) }
                            }
                        }
                        .swipeActions {
                            if gym.kind == .travel {
                                Button("Delete", role: .destructive) { delete(gym) }
                                if gym.id != store.data.activeGymID {
                                    Button("Train here") { store.data.activeGymID = gym.id }.tint(.blue)
                                }
                            }
                        }
                    }
                    if store.isTravelling {
                        Button("End travel mode") { store.endTravel() }
                    }
                    Button {
                        showTravel = true
                    } label: {
                        Label("Set up a travel gym", systemImage: "airplane.departure")
                    }
                } header: {
                    Text("Gyms")
                } footer: {
                    Text("Swipe a travel gym to train there again or delete it.")
                }

                #if SCREEN_TIME_LAB
                Section {
                    NavigationLink("Screen time lab") { ScreenTimeLabView() }
                } footer: {
                    Text("Only in the lab build. Not in TestFlight or family-install builds.")
                }
                #endif

                Section {
                    Button("Erase everything and start again", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("Exercise photos and instructions are from the public-domain Free Exercise DB.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showTravel) {
                TravelSetupView().environmentObject(store)
            }
            .sheet(item: $editingGym) { gym in
                GymEditSheet(gym: gym).environmentObject(store)
            }
            .confirmationDialog("Erase all data?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Erase everything", role: .destructive) {
                    store.resetEverything()
                    dismiss()
                }
            } message: {
                Text("This deletes your profile, gyms, programs, workout history and API key from this iPhone.")
            }
        }
    }

    private func delete(_ gym: Gym) {
        if store.data.activeGymID == gym.id { store.endTravel() }
        store.data.programs.removeAll { $0.gymID == gym.id }
        store.data.gyms.removeAll { $0.id == gym.id }
    }
}

/// Travel mode: describe the hotel gym, get a temporary program that mirrors the home one.
struct TravelSetupView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var gym = Gym(name: "Hotel gym", kind: .travel)
    @State private var working = false
    @State private var note: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Card {
                        Label("Travel mode", systemImage: "airplane").font(.headline).foregroundStyle(.blue)
                        Text("Photograph or tick off what this gym has. Spotter re-maps your usual program onto it — same days, same structure — and switches back when you're home. Nothing here? Leave the list empty for a bodyweight plan.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    GymEditor(gym: $gym)
                    if let note {
                        Card {
                            Label("Used the built-in planner", systemImage: "info.circle").font(.subheadline.weight(.semibold))
                            Text(note).font(.footnote).foregroundStyle(.secondary)
                            Button("OK") { dismiss() }.buttonStyle(BigButtonStyle(prominent: false))
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 80)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await start() }
                } label: {
                    if working {
                        HStack {
                            ProgressView().tint(.white)
                            Text("Building your travel plan…")
                        }
                    } else {
                        Label("Build travel program", systemImage: "wand.and.stars")
                    }
                }
                .buttonStyle(BigButtonStyle())
                .disabled(working)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
            .navigationTitle("Travel gym")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(working) }
            }
            .interactiveDismissDisabled(working)
        }
    }

    private func start() async {
        working = true
        if gym.name.trimmingCharacters(in: .whitespaces).isEmpty { gym.name = "Travel gym" }
        store.upsert(gym)
        store.data.activeGymID = gym.id
        note = await store.designProgram(for: gym)
        working = false
        if note == nil { dismiss() }
    }
}
