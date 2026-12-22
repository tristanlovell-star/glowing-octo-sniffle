import SwiftUI

struct MicView: View {
    @EnvironmentObject var model: PhoneModel
    @FocusState private var editingName: Bool

    private var slot: Int? {
        if case let .connected(_, slot) = model.link { return slot }
        return nil
    }

    private var color: Color { slot.map(PlayerStyle.color) ?? Color(white: 0.45) }

    var body: some View {
        ZStack {
            PlayerStyle.backdrop.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 26) {
                    connection
                    microphone
                    if model.status.phase == .singing, let turn = model.status.turn { turnCard(turn) }
                    if model.status.phase != .lobby { scoreCard }
                    settings
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var connection: some View {
        HStack(spacing: 14) {
            Image(systemName: slot == nil ? "appletv" : "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                switch model.link {
                case .searching:
                    Text("Looking for your Apple TV…").font(.headline)
                    Text("Open Pitch Party on the Apple TV. Both need to be on the same Wi-Fi.")
                        .font(.footnote).foregroundStyle(.secondary)
                case let .connecting(tv):
                    Text("Connecting to \(tv)…").font(.headline)
                case let .connected(tv, slot):
                    Text("Connected to \(tv)").font(.headline)
                    Text("You're the \(PlayerStyle.name(slot).lowercased()) singer")
                        .font(.footnote).foregroundStyle(.secondary)
                case let .full(tv):
                    Text("\(tv) already has four singers").font(.headline)
                    Text("Wait for someone to leave, then reopen the app.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if isBusy { ProgressView() }
        }
        .padding(16)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
    }

    private var isBusy: Bool {
        switch model.link {
        case .searching, .connecting: return true
        default: return false
        }
    }

    private var microphone: some View {
        let gateLevel = PhoneModel.silenceLevel(forGate: model.gate)
        let loud = model.level >= gateLevel
        let swell = CGFloat(min(1, model.level * 5))
        return VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.25))
                    .frame(width: 230, height: 230)
                    .scaleEffect(1 + 0.25 * swell)
                    .animation(.easeOut(duration: 0.1), value: swell)
                Circle()
                    .fill(color)
                    .frame(width: 190, height: 190)
                if model.micAllowed == false {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 70))
                } else if let note = model.note {
                    Text(PitchMath.noteName(note))
                        .font(.system(size: 76, weight: .heavy, design: .rounded))
                } else {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 70))
                        .opacity(loud ? 1 : 0.6)
                }
            }
            .frame(height: 290)
            .accessibilityElement()
            .accessibilityLabel(model.note.map { "Singing \(PitchMath.noteName($0))" } ?? "Microphone")

            if model.micAllowed == false {
                Text("Pitch Party needs the microphone. Turn it on in Settings → Apps → Pitch Party.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.bordered)
            } else if let error = model.micError {
                Text(error).font(.footnote).multilineTextAlignment(.center)
            } else {
                Text("Hold the phone like a microphone, the bottom edge near your mouth.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// Shown when singers take turns.
    private func turnCard(_ mine: Bool) -> some View {
        Label(mine ? "Your turn. Sing!" : "Wait for your turn", systemImage: mine ? "mic.fill" : "hourglass")
            .font(.title2.bold())
            .frame(maxWidth: .infinity)
            .padding(18)
            .background(mine ? color : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
            .sensoryFeedback(.success, trigger: mine) { _, now in now }
    }

    private var scoreCard: some View {
        VStack(spacing: 4) {
            Text(model.status.phase == .results ? "Final score" : (model.status.song ?? "Singing"))
                .font(.headline)
                .lineLimit(1)
            Text("\(model.status.score ?? 0)")
                .font(.system(size: 64, weight: .heavy, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(color.opacity(0.3), in: RoundedRectangle(cornerRadius: 18))
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your name").font(.subheadline.bold())
                TextField("Singer", text: $model.name)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($editingName)
                    .onSubmit { editingName = false }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(model.voice <= 0.01 ? "My voice through the TV: off" : "My voice through the TV").font(.subheadline.bold())
                Slider(value: $model.voice, in: 0...1)
                Text("Slide right to hear yourself through the TV's speakers. It arrives a moment late, like an echo, so a little goes a long way. If it squeals, turn it down or move away from the TV.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Ignore background sound").font(.subheadline.bold())
                Slider(value: $model.gate, in: 0...1)
                Text("If the note above jumps around when nobody is singing, slide right so the TV's music is ignored. If it misses your voice, slide left.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
    }
}
