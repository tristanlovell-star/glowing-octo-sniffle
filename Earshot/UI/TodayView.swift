import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var model: AppModel
    @State private var path: [UUID] = []
    @State private var showPack = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section { ListeningCard() }
                    .listRowInsets(EdgeInsets())

                if let notice = model.notice {
                    Section {
                        Label(notice, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                }
                if let activity = model.activity {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(activity).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                SetupSection()

                let day = model.today
                Section {
                    if day.engagements.isEmpty {
                        Text("Nothing yet. Conversations appear here a couple of minutes after they end.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(day.engagements.sorted { $0.start > $1.start }) { engagement in
                        NavigationLink(value: engagement.id) { EngagementRow(engagement: engagement) }
                    }
                } header: {
                    Text("Today")
                } footer: {
                    if !day.engagements.isEmpty {
                        Text("\(day.kept.count) kept · \(day.items.count) notes · \(DayPack.duration(day.speechSeconds)) of speech")
                    }
                }

                if !day.engagements.isEmpty {
                    Section {
                        Button { showPack = true } label: { Label("Preview today's day pack", systemImage: "doc.text.magnifyingglass") }
                        Button {
                            Task { await model.pack(model.todayKey, manual: true) }
                        } label: {
                            Label(day.packedAt == nil ? "Send the day pack now" : "Send the day pack again", systemImage: "envelope")
                        }
                    } footer: {
                        Text(packFooter(day))
                    }
                }
            }
            .navigationTitle("Earshot")
            .navigationDestination(for: UUID.self) { ConversationView(id: $0) }
            .sheet(isPresented: $showPack) { PackPreview(day: model.today) }
            .onAppear {
                if model.demoScreen == "conversation", path.isEmpty { path = [DemoData.ids[1]] }
                if model.demoScreen == "pack" { showPack = true }
            }
        }
    }

    private func packFooter(_ day: DayLog) -> String {
        let time = model.packTime(on: Date()).formatted(date: .omitted, time: .shortened)
        if let sent = day.packedAt {
            return (day.emailed ? "Emailed at " : "Made ready at ") + sent.formatted(date: .omitted, time: .shortened) + ". Anything heard later goes into tomorrow's pack."
        }
        return "It's sent automatically at \(time)."
    }
}

/// The big status panel: whether the app is listening, and the controls for it.
struct ListeningCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let status = model.status
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(colour.opacity(0.15)).frame(width: 62, height: 62)
                    Image(systemName: symbol).font(.system(size: 26, weight: .semibold)).foregroundStyle(colour)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if status.mode == .listening {
                LevelBar(level: status.level, hearing: status.hearing)
            }
            HStack(spacing: 10) {
                switch status.mode {
                case .off:
                    Button { model.startListening() } label: { Label("Start listening", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                case .listening:
                    Menu {
                        Button("For 15 minutes") { model.pause(minutes: 15) }
                        Button("For an hour") { model.pause(minutes: 60) }
                        Button("Until I resume") { model.pause() }
                        Divider()
                        Button("Stop for today", role: .destructive) { model.stopListening() }
                    } label: {
                        Label("Pause", systemImage: "pause.fill").padding(.horizontal, 6)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    Button { model.mark() } label: {
                        Label("Mark moment", systemImage: "flag.fill").lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                case .paused, .interrupted:
                    Button { model.resume() } label: { Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Button(role: .destructive) { model.stopListening() } label: { Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                }
            }
            .controlSize(.large)
        }
        .padding(16)
    }

    private var colour: Color {
        switch model.status.mode {
        case .listening: return model.status.hearing ? .green : .accent
        case .paused, .interrupted: return .orange
        case .off: return .secondary
        }
    }

    private var symbol: String {
        switch model.status.mode {
        case .listening: return model.status.hearing ? "waveform" : "ear"
        case .paused: return "pause.fill"
        case .interrupted: return "phone.fill"
        case .off: return "ear.trianglebadge.exclamationmark"
        }
    }

    private var title: String {
        switch model.status.mode {
        case .listening: return model.status.segmentOpen ? "In a conversation" : "Listening"
        case .paused: return model.watchCapturing ? "Watch is listening" : "Paused"
        case .interrupted: return "Interrupted"
        case .off: return "Not listening"
        }
    }

    private var detail: String {
        let status = model.status
        switch status.mode {
        case .listening:
            if status.segmentOpen, let start = status.segmentStart {
                return "Recording since \(start.formatted(date: .omitted, time: .shortened)) · \(DayPack.duration(status.segmentSpeech)) of speech"
            }
            return "Waiting for someone to speak. Nothing is recorded during silence."
        case .paused:
            if model.watchCapturing { return "Your Apple Watch is recording, so the iPhone is standing down." }
            if let until = model.pausedUntil { return "Nothing is being recorded. Resumes at \(until.formatted(date: .omitted, time: .shortened))." }
            return "Nothing is being recorded."
        case .interrupted:
            return "A call or another app is using the microphone. Listening resumes when it's free."
        case .off:
            return "Tap Start in the morning. It keeps going with the phone locked and in your pocket."
        }
    }
}

struct LevelBar: View {
    var level: Float
    var hearing: Bool

    var body: some View {
        GeometryReader { geometry in
            let fraction = CGFloat(min(max((level + 70) / 60, 0.02), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule().fill(hearing ? Color.green : Color.accent.opacity(0.6))
                    .frame(width: geometry.size.width * fraction)
                    .animation(.easeOut(duration: 0.4), value: fraction)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// Shown until the two things the pipeline needs are in place.
struct SetupSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let needsKey = Keychain.claudeKey == nil && !model.demo
        let needsMail = !Mailer.isSetUp(model.settings) && !model.demo
        if needsKey || needsMail {
            Section("Finish setting up") {
                if needsKey {
                    Button { model.selectedTab = 3 } label: {
                        Label("Add a Claude API key so conversations become notes", systemImage: "key")
                    }
                }
                if needsMail {
                    Button { model.selectedTab = 3 } label: {
                        Label("Set up email so the day pack is sent to you", systemImage: "envelope.badge")
                    }
                }
            }
        }
    }
}

struct EngagementRow: View {
    var engagement: Engagement

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(engagement.start.formatted(date: .omitted, time: .shortened)).font(.subheadline.monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: engagement.source == "watch" ? "applewatch" : "iphone")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .frame(width: 68, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(engagement.status == .done ? .semibold : .regular))
                    .foregroundStyle(engagement.status == .skipped ? .secondary : .primary)
                Text(subtitle).font(.footnote).foregroundStyle(engagement.error == nil ? Color.secondary : Color.orange).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private var title: String {
        switch engagement.status {
        case .done: return engagement.title.isEmpty ? "Conversation" : engagement.title
        case .skipped: return "Nothing worth keeping"
        case .recorded: return "Waiting to be transcribed"
        case .transcribed: return "Waiting for notes"
        }
    }

    private var subtitle: String {
        if let error = engagement.error { return error }
        let length = DayPack.duration(engagement.speechSeconds)
        switch engagement.status {
        case .done:
            let count = engagement.items.count
            let people = engagement.people.prefix(3).joined(separator: ", ")
            return "\(count) note\(count == 1 ? "" : "s") · \(length)" + (people.isEmpty ? "" : " · \(people)")
        case .skipped: return "\(length) · \(engagement.words) words"
        default: return "\(length) of speech"
        }
    }
}
