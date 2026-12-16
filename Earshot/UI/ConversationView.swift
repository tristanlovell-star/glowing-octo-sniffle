import SwiftUI

/// One conversation: its summary, the notes pulled from it, and the transcript behind them.
struct ConversationView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var lines: [TranscriptLine] = []
    @State private var showTranscript = false
    @State private var confirmDelete = false

    var body: some View {
        List {
            if let engagement = model.engagement(id) {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(when(engagement)).font(.subheadline).foregroundStyle(.secondary)
                        if !engagement.summary.isEmpty { Text(engagement.summary) }
                        if !engagement.people.isEmpty {
                            Label(engagement.people.joined(separator: ", "), systemImage: "person.2")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        if !engagement.calendarEvent.isEmpty {
                            Label(engagement.calendarEvent, systemImage: "calendar")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let error = engagement.error {
                            Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
                        }
                    }
                }

                NoteSections(items: engagement.items)

                if engagement.words > 0 {
                    Section {
                        DisclosureGroup("Transcript (\(engagement.words) words)", isExpanded: $showTranscript) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(line.at.formatted(date: .omitted, time: .standard) + (line.voice == "near" ? " · probably you" : ""))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    Text(line.text).font(.subheadline)
                                }
                            }
                        }
                    } footer: {
                        Text("Made on this iPhone. " + (engagement.audioFile == nil ? "The audio has been deleted." : "The audio is still stored on this iPhone."))
                    }
                }

                Section {
                    if engagement.words > 0 || engagement.status == .recorded {
                        Button { model.retry(engagement) } label: {
                            Label(engagement.status == .done || engagement.status == .skipped ? "Write the notes again" : "Try again now", systemImage: "arrow.clockwise")
                        }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete this conversation", systemImage: "trash") }
                } footer: {
                    Text("Writing the notes again uses your context book as it is now, so it's worth doing after you correct a name or add a project.")
                }
            }
        }
        .navigationTitle(model.engagement(id)?.title.isEmpty == false ? model.engagement(id)!.title : "Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            lines = model.transcript(for: id)
            if model.demoScreen == "conversation" { showTranscript = false }
        }
        .confirmationDialog("Delete this conversation and its notes?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let engagement = model.engagement(id) { model.delete(engagement) }
                dismiss()
            }
        }
    }

    private func when(_ engagement: Engagement) -> String {
        let start = engagement.start.formatted(date: .abbreviated, time: .shortened)
        let end = engagement.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end) · \(DayPack.duration(engagement.speechSeconds)) of speech · heard by \(engagement.source == "watch" ? "Apple Watch" : "iPhone")"
    }
}

/// Notes grouped under their kind (commitments, actions, ...).
struct NoteSections: View {
    var items: [NoteItem]
    /// Where each note came from, when showing a whole day.
    var origins: [UUID: String] = [:]

    var body: some View {
        ForEach(NoteKind.allCases) { kind in
            let group = items.filter { $0.kind == kind }
            if !group.isEmpty {
                Section {
                    ForEach(group) { item in NoteRow(item: item, origin: origins[item.id]) }
                } header: {
                    Label(kind.title, systemImage: kind.symbol)
                }
            }
        }
    }
}

struct NoteRow: View {
    var item: NoteItem
    var origin: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.text)
            let facts = self.facts
            if !facts.isEmpty {
                Text(facts).font(.footnote).foregroundStyle(.secondary)
            }
            if item.confidence != "high" {
                Label(item.confidence == "low" ? "Unsure. Check before relying on this." : "Fairly sure", systemImage: "questionmark.circle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if !item.quote.isEmpty {
                Text("“\(item.quote)”").font(.footnote).italic().foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .textSelection(.enabled)
    }

    private var facts: String {
        var parts: [String] = []
        if !item.owner.isEmpty, item.owner.lowercased() != "me" { parts.append(item.owner) }
        if !item.counterparty.isEmpty { parts.append("with \(item.counterparty)") }
        if !item.due.isEmpty { parts.append("due \(item.due)") }
        if let origin { parts.append(origin) }
        return parts.joined(separator: " · ")
    }
}
