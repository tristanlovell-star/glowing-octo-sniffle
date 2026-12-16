import SwiftUI
import WebKit

/// Every day the app has notes for.
struct HistoryView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if model.days.isEmpty {
                    Text("Days appear here once Earshot has heard something.").foregroundStyle(.secondary)
                }
                ForEach(model.days) { day in
                    NavigationLink(value: day.key) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.body.weight(.semibold))
                            if let headline = day.overview?.headline, !headline.isEmpty {
                                Text(headline).font(.subheadline).lineLimit(2)
                            }
                            Text("\(day.kept.count) conversations · \(day.items.count) notes" + (day.emailed ? " · emailed" : ""))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .onDelete { offsets in
                    offsets.map { model.days[$0].key }.forEach { model.deleteDay($0) }
                }
            }
            .navigationTitle("Days")
            .navigationDestination(for: String.self) { DayView(key: $0) }
            .navigationDestination(for: UUID.self) { ConversationView(id: $0) }
        }
    }
}

/// A whole day: the overview, every note by kind, and the conversations they came from.
struct DayView: View {
    @EnvironmentObject private var model: AppModel
    let key: String
    @State private var showPack = false

    var body: some View {
        List {
            if let day = model.day(key) {
                if let overview = day.overview {
                    Section {
                        if !overview.headline.isEmpty { Text(overview.headline).font(.headline) }
                        if !overview.summary.isEmpty { Text(overview.summary) }
                    }
                    BulletSection(title: "Do first", symbol: "1.circle", lines: overview.priorities)
                    BulletSection(title: "Chase", symbol: "arrow.uturn.left.circle", lines: overview.followUps)
                    BulletSection(title: "Open questions", symbol: "questionmark.circle", lines: overview.openQuestions)
                }

                NoteSections(items: day.items, origins: origins(day))

                Section("Conversations") {
                    ForEach(day.engagements.sorted { $0.start < $1.start }) { engagement in
                        NavigationLink(value: engagement.id) { EngagementRow(engagement: engagement) }
                    }
                }

                if !day.learned.isEmpty {
                    Section("Added to the context book") {
                        ForEach(day.learned) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name).font(.subheadline.weight(.semibold))
                                Text(entry.detail).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Button { showPack = true } label: { Label("View the day pack", systemImage: "doc.text.magnifyingglass") }
                    Button { Task { await model.pack(key, manual: true) } } label: {
                        Label(day.packedAt == nil ? "Send the day pack now" : "Send the day pack again", systemImage: "envelope")
                    }
                }
            }
        }
        .navigationTitle(model.day(key)?.date.formatted(.dateTime.weekday(.abbreviated).day().month()) ?? "Day")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPack) {
            if let day = model.day(key) { PackPreview(day: day) }
        }
    }

    private func origins(_ day: DayLog) -> [UUID: String] {
        var result: [UUID: String] = [:]
        for engagement in day.engagements {
            for item in engagement.items {
                result[item.id] = "\(engagement.start.formatted(date: .omitted, time: .shortened)) \(engagement.title)"
            }
        }
        return result
    }
}

struct BulletSection: View {
    var title: String
    var symbol: String
    var lines: [String]

    var body: some View {
        if !lines.isEmpty {
            Section {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in Text(line) }
            } header: {
                Label(title, systemImage: symbol)
            }
        }
    }
}

/// The day pack exactly as it's emailed, with a way to share it by hand.
struct PackPreview: View {
    @Environment(\.dismiss) private var dismiss
    let day: DayLog

    var body: some View {
        let rendered = DayPack.render(day)
        NavigationStack {
            HTMLView(html: rendered.html)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Day pack")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: rendered.text, subject: Text(rendered.subject)) { Image(systemName: "square.and.arrow.up") }
                    }
                }
        }
    }
}

private struct HTMLView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.isOpaque = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        view.loadHTMLString(html, baseURL: nil)
    }
}
