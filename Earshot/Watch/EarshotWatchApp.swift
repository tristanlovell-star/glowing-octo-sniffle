import SwiftUI

@main
struct EarshotWatchApp: App {
    @StateObject private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            WatchHome().environmentObject(model)
        }
    }
}

struct WatchHome: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.title3).foregroundStyle(colour)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.headline)
                        Text("\(model.phone.engagements) conversations · \(model.phone.items) notes")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                Button { model.mark() } label: { Label("Mark moment", systemImage: "flag.fill").frame(maxWidth: .infinity) }
                    .tint(.teal)

                if model.recording {
                    Button(role: .destructive) { model.stopRecording() } label: {
                        Label("Stop Watch recording", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                } else {
                    if model.phone.mode == "listening" {
                        Button { model.send(.pause) } label: { Label("Pause iPhone", systemImage: "pause.fill").frame(maxWidth: .infinity) }
                    } else if model.phone.mode == "paused" || model.phone.mode == "interrupted" {
                        Button { model.send(.resume) } label: { Label("Resume iPhone", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    }
                    Button { model.startRecording() } label: { Label("Record on Watch", systemImage: "applewatch.radiowaves.left.and.right").frame(maxWidth: .infinity) }
                }

                if let notice = model.notice {
                    Text(notice).font(.caption2).foregroundStyle(.orange)
                } else if model.queued > 0 {
                    Text("\(model.queued) recording\(model.queued == 1 ? "" : "s") waiting to reach your iPhone")
                        .font(.caption2).foregroundStyle(.secondary)
                } else if model.phone.mode == "off" && !model.recording {
                    Text("Open Earshot on your iPhone to start listening there.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Earshot")
    }

    private var title: String {
        if model.recording { return model.capture.segmentOpen ? "Watch recording" : "Watch listening" }
        switch model.phone.mode {
        case "listening": return model.phone.hearing ? "iPhone hearing" : "iPhone listening"
        case "paused": return "iPhone paused"
        case "interrupted": return "iPhone interrupted"
        default: return "iPhone off"
        }
    }

    private var symbol: String {
        if model.recording { return "waveform" }
        switch model.phone.mode {
        case "listening": return model.phone.hearing ? "waveform" : "ear"
        case "paused", "interrupted": return "pause.circle"
        default: return "ear.trianglebadge.exclamationmark"
        }
    }

    private var colour: Color {
        if model.recording { return .green }
        switch model.phone.mode {
        case "listening": return model.phone.hearing ? .green : .teal
        case "paused", "interrupted": return .orange
        default: return .secondary
        }
    }
}
