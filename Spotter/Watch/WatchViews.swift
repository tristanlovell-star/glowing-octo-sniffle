import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject private var workout: WatchWorkout

    var body: some View {
        if workout.running {
            TabView {
                WatchSetView()
                WatchControlsView()
            }
            .tabViewStyle(.verticalPage)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 34))
                    .foregroundStyle(.orange)
                if let summary = workout.finishedSummary {
                    Text("Workout done").font(.headline)
                    Text(summary).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Spotter").font(.headline)
                    Text("Start a workout on your iPhone and it appears here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
    }
}

/// The current exercise: heart rate, what's next, and logging a set from the wrist.
struct WatchSetView: View {
    @EnvironmentObject private var workout: WatchWorkout
    @State private var reps = 10.0
    @State private var choosingEffort = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "heart.fill").foregroundStyle(.red)
                Text(workout.heartRate.map { "\(Int($0.rounded()))" } ?? "–")
                    .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                Spacer()
                if let start = workout.startDate {
                    Text(start, style: .timer)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let state = workout.state {
                Text(state.allDone ? "All exercises done" : state.exercise)
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if !state.allDone {
                    Text("Set \(state.setNumber) of \(state.targetSets)" + (state.load.isEmpty ? "" : " · \(state.load)"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                if let restEnds = state.restEnds, restEnds > Date() {
                    rest(until: restEnds)
                } else if state.allDone {
                    Text("Finish on your iPhone, or swipe up to end here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    logger(state)
                }
            } else {
                Spacer()
                Text("Waiting for your iPhone…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 6)
        .onChange(of: workout.state?.reps) { _, value in
            if let value { reps = Double(value) }
        }
        .onAppear {
            if let value = workout.state?.reps { reps = Double(value) }
        }
        .sheet(isPresented: $choosingEffort) { effortPicker }
    }

    private func rest(until date: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Rest").font(.footnote).foregroundStyle(.blue)
                Text(timerInterval: Date()...date, countsDown: true)
                    .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(.blue)
            }
            Button("Skip rest") { workout.skipRest() }
                .tint(.blue)
        }
    }

    private func logger(_ state: PhoneState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(Int(reps))")
                    .font(.system(.title, design: .rounded).weight(.bold).monospacedDigit())
                Text(state.unit).font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "digitalcrown.horizontal.arrow.clockwise")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .focusable()
            .digitalCrownRotation($reps, from: 0, through: 200, by: state.unit == "sec" ? 5 : 1,
                                  sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            Button {
                choosingEffort = true
            } label: {
                Label("Log set", systemImage: "checkmark")
            }
            .tint(.orange)
        }
    }

    private var effortPicker: some View {
        let options: [(String, Int, Color)] = [("Easy", 6, .green), ("Solid", 7, .blue), ("Hard", 9, .orange), ("Max", 10, .red)]
        return VStack(spacing: 6) {
            Text("How did it feel?").font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    Button(option.0) {
                        workout.logSet(reps: Int(reps), effort: option.1)
                        choosingEffort = false
                    }
                    .tint(option.2)
                }
            }
        }
        .padding(.horizontal, 4)
    }
}

/// Second page: totals, and ending the workout from the wrist.
struct WatchControlsView: View {
    @EnvironmentObject private var workout: WatchWorkout
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 8) {
            if let playing = workout.state?.playing {
                if let track = workout.state?.track {
                    Text(track).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Button { workout.music("previous") } label: { Image(systemName: "backward.fill") }
                    Button { workout.music("toggle") } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                        .tint(.pink)
                    Button { workout.music("next") } label: { Image(systemName: "forward.fill") }
                }
            } else if workout.state != nil {
                Text("Connect Apple Music in the iPhone workout to control it here.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack {
                if let energy = workout.activeEnergy {
                    Label("\(Int(energy)) kcal", systemImage: "flame.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Button("End workout", role: .destructive) { confirming = true }
        }
        .padding(.horizontal, 6)
        .confirmationDialog("End this workout?", isPresented: $confirming, titleVisibility: .visible) {
            Button("End and save") { workout.end(save: true) }
            Button("Discard", role: .destructive) { workout.end(save: false) }
        } message: {
            Text("Finishing on your iPhone ends it here too.")
        }
    }
}
