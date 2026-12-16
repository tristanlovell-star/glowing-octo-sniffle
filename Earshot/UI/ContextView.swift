import SwiftUI

/// The context book: what Earshot knows about the owner's world. The owner writes some of it;
/// Earshot adds people, projects and terms as they come up, and the owner corrects what it gets wrong.
struct ContextView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editing: ContextEntry?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Your role, your organisation, who you work with, what you're responsible for…",
                              text: $model.book.about, axis: .vertical)
                        .lineLimit(4...12)
                } header: {
                    Text("About you")
                } footer: {
                    Text("Everything here is given to the AI with each conversation, so it knows who people are, spells names properly and understands your jargon. Entries marked Learned were added automatically: tap one to correct it, or swipe to remove it and it won't be learned again.")
                }

                ForEach(ContextEntry.Kind.allCases) { kind in
                    let entries = model.book.entries.filter { $0.kind == kind }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    if !entries.isEmpty {
                        Section(kind.title) {
                            ForEach(entries) { entry in
                                Button { editing = entry } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(entry.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                            if entry.learned {
                                                Text("Learned").font(.caption2.weight(.semibold))
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Color.accent.opacity(0.15), in: Capsule())
                                                    .foregroundStyle(Color.accent)
                                            }
                                        }
                                        if !entry.detail.isEmpty {
                                            Text(entry.detail).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .onDelete { offsets in
                                offsets.map { entries[$0] }.forEach { model.book.remove($0) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Context")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { editing = ContextEntry(kind: .person, name: "", detail: "") } label: { Label("Add", systemImage: "plus") }
                }
            }
            .sheet(item: $editing) { entry in EntryEditor(entry: entry) }
        }
    }
}

private struct EntryEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var entry: ContextEntry

    var body: some View {
        NavigationStack {
            Form {
                Picker("Kind", selection: $entry.kind) {
                    Text("Person").tag(ContextEntry.Kind.person)
                    Text("Organisation").tag(ContextEntry.Kind.organisation)
                    Text("Project").tag(ContextEntry.Kind.project)
                    Text("Term or acronym").tag(ContextEntry.Kind.term)
                    Text("Standing fact").tag(ContextEntry.Kind.fact)
                }
                Section {
                    TextField(entry.kind == .fact ? "Short label" : "Name, spelled the way you want it written", text: $entry.name)
                    TextField("Who or what this is, and why it matters to you", text: $entry.detail, axis: .vertical)
                        .lineLimit(3...8)
                } footer: {
                    Text("For example: “Marcus Webb: delivery lead, reports to me” or “CAB: change advisory board, meets Thursdays”.")
                }
            }
            .navigationTitle(isNew ? "Add to context" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        // Anything the owner has written or corrected is theirs, and is never overwritten.
                        entry.learned = false
                        entry.name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let index = model.book.entries.firstIndex(where: { $0.id == entry.id }) {
                            model.book.entries[index] = entry
                        } else {
                            model.book.entries.append(entry)
                        }
                        dismiss()
                    }
                    .disabled(entry.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private var isNew: Bool { !model.book.entries.contains { $0.id == entry.id } }
}
