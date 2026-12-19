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
                        Label("Add song charts", systemImage: "plus.circle.fill")
                    }
                    if let message = model.importMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("A chart is a small text file with a song's lyrics, timing and melody, in the UltraStar format (.txt). Add them from the Files app. Pitch Party sends them to the Apple TV, which plays the song itself from Apple Music.")
                }

                Section("Your songs") {
                    if model.charts.isEmpty {
                        Text("No charts yet. The Apple TV has a few built-in songs to start with.")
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
            .navigationTitle("Songs")
            .toolbar {
                if !model.charts.isEmpty { EditButton() }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text], allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { model.importCharts(from: urls) }
            }
        }
    }
}
