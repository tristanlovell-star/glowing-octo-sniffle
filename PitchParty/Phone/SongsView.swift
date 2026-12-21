import SwiftUI
import UniformTypeIdentifiers

struct SongsView: View {
    @EnvironmentObject var model: PhoneModel
    @State private var importing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        importing = true
                    } label: {
                        Label("Add note charts", systemImage: "plus.circle.fill")
                    }
                    if let message = model.importMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Songs are chosen on the Apple TV, straight from Apple Music. Charts are an optional extra: a chart is a small text file (UltraStar format, .txt) with a song's melody, and with one the TV can score every note instead of just singing in time. Add them from the Files app and they're sent to the Apple TV.")
                }

                Section("Your note charts") {
                    if model.charts.isEmpty {
                        Text("No charts yet. You don't need any to play.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.charts) { chart in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(chart.title).font(.headline)
                            Text(chart.artist).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for key in offsets.map({ model.charts[$0].key }) { model.delete(key: key) }
                    }
                }
            }
            .navigationTitle("Note charts")
            .toolbar {
                if !model.charts.isEmpty { EditButton() }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text], allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { model.importCharts(from: urls) }
            }
        }
    }
}
