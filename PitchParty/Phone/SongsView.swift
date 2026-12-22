import SwiftUI
import UniformTypeIdentifiers

struct SongsView: View {
    @EnvironmentObject var model: PhoneModel
    @State private var importing = false
    @State private var search = ""

    private var shown: [StoredChart] {
        let words = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return model.charts }
        return model.charts.filter { $0.title.lowercased().contains(words) || $0.artist.lowercased().contains(words) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        importing = true
                    } label: {
                        Label("Add charts or a whole folder", systemImage: "plus.circle.fill")
                    }
                    if let message = model.importMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Songs are chosen on the Apple TV, straight from Apple Music. A note chart gives a song bars to aim for, so every note is scored instead of just singing in time. Charts are small text files (UltraStar format, .txt): pick single files, or pick a folder to add every chart inside it, however many there are. Tunes you keep on the Apple TV after a sing-along are saved here too.")
                }

                Section(model.charts.isEmpty ? "Your note charts" : "Your note charts (\(model.charts.count))") {
                    if model.charts.isEmpty {
                        Text("No charts yet. You don't need any to play.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(shown) { chart in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(chart.title).font(.headline)
                            Text(chart.taughtBy.map { "\(chart.artist) · tune sung by \($0)" } ?? chart.artist)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for key in offsets.map({ shown[$0].key }) { model.delete(key: key) }
                    }
                }
            }
            .navigationTitle("Note charts")
            .searchable(text: $search, prompt: "Find a chart")
            .toolbar {
                if !model.charts.isEmpty { EditButton() }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text, .folder], allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { model.importCharts(from: urls) }
            }
        }
    }
}
