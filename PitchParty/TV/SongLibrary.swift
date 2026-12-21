import CryptoKit
import Foundation

struct SongEntry: Identifiable, Equatable {
    let chart: Chart
    var id: String { chart.key }
    var length: TimeInterval { chart.lastNoteTime }

    static func == (a: SongEntry, b: SongEntry) -> Bool { a.chart.key == b.chart.key }
}

/// The songs that ship with the app plus the charts sent over from phones.
final class SongLibrary: ObservableObject {
    @Published private(set) var builtIn: [SongEntry] = []
    @Published private(set) var imported: [SongEntry] = []

    /// Apple TV apps only get a cache folder, which the system may empty when
    /// space is short. The phones hold the real copies and send them again
    /// each time they connect.
    private let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Charts", isDirectory: true)
    }()

    init() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "txt", subdirectory: nil) ?? []
        builtIn = Self.load(urls).filter(\.chart.isBuiltIn)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        imported = Self.load(saved).filter { !$0.chart.isBuiltIn }
    }

    private static func load(_ urls: [URL]) -> [SongEntry] {
        var seen = Set<String>()
        return urls.compactMap { url -> SongEntry? in
            guard let data = try? Data(contentsOf: url), let text = try? Chart.text(from: data),
                  let chart = try? Chart.parse(text), seen.insert(chart.key).inserted else { return nil }
            return SongEntry(chart: chart)
        }
        .sorted { ($0.chart.title, $0.chart.artist) < ($1.chart.title, $1.chart.artist) }
    }

    private func file(for key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent("\(hash).txt")
    }

    func add(_ text: String) {
        guard var chart = try? Chart.parse(text) else { return }
        // A chart from a phone is never one of the synth-only built-ins.
        chart.headers["AUDIO"] = nil
        guard !builtIn.contains(where: { $0.chart.key == chart.key }) else { return }
        try? Data(text.utf8).write(to: file(for: chart.key), options: .atomic)
        imported.removeAll { $0.chart.key == chart.key }
        imported.append(SongEntry(chart: chart))
        imported.sort { ($0.chart.title, $0.chart.artist) < ($1.chart.title, $1.chart.artist) }
    }

    /// A note chart from a phone for this song, if there is one.
    func chart(title: String, artist: String) -> Chart? {
        imported.first { $0.chart.matches(title: title, artist: artist) }?.chart
    }

    func remove(key: String) {
        try? FileManager.default.removeItem(at: file(for: key))
        imported.removeAll { $0.chart.key == key }
    }
}
