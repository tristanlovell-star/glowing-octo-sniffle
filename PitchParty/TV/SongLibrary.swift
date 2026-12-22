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
    /// space is short. The phones hold the real copies and send any that are
    /// missing each time they connect.
    private let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Charts", isDirectory: true)
    }()

    /// Imported charts by song key, and each one's fingerprint.
    private var charts: [String: Chart] = [:]
    private var ids: [String: String] = [:]
    /// Imported charts by simplified "title|artist", for matching Apple Music songs.
    private var byName: [String: Chart] = [:]
    private var loaded = false
    private var waiting: [() -> Void] = []
    private var refreshQueued = false

    init() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "txt", subdirectory: nil) ?? []
        builtIn = urls.compactMap { url -> SongEntry? in
            guard let data = try? Data(contentsOf: url), let text = try? Chart.text(from: data),
                  let chart = try? Chart.parse(text), chart.isBuiltIn else { return nil }
            return SongEntry(chart: chart)
        }
        .sorted { ($0.chart.title, $0.chart.artist) < ($1.chart.title, $1.chart.artist) }

        // There can be thousands of saved charts: read them off the main queue.
        let folder = folder
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let saved = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            var found: [(Chart, String)] = []
            for url in saved {
                guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8),
                      let chart = SongLibrary.usable(text) else { continue }
                found.append((chart, ChartID.of(text)))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                for (chart, id) in found where self.charts[chart.key] == nil {
                    self.charts[chart.key] = chart
                    self.ids[chart.key] = id
                }
                self.loaded = true
                self.refresh()
                self.waiting.forEach { $0() }
                self.waiting = []
            }
        }
    }

    private static func usable(_ text: String) -> Chart? {
        guard var chart = try? Chart.parse(text) else { return nil }
        // A chart from a phone is never one of the synth-only built-ins.
        chart.headers["AUDIO"] = nil
        return chart
    }

    static func nameKey(title: String, artist: String) -> String {
        "\(Chart.matchKey(title))|\(Chart.matchKey(artist))"
    }

    private func refresh() {
        refreshQueued = false
        imported = charts.values.map(SongEntry.init)
            .sorted { ($0.chart.title, $0.chart.artist) < ($1.chart.title, $1.chart.artist) }
        byName = [:]
        for chart in charts.values { byName[Self.nameKey(title: chart.title, artist: chart.artist)] = chart }
    }

    /// Many charts can arrive in a burst: update the lists once for the lot.
    private func refreshSoon() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
    }

    private func file(for key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent("\(hash).txt")
    }

    func add(_ text: String) {
        guard let chart = Self.usable(text) else { return }
        guard !builtIn.contains(where: { $0.chart.key == chart.key }) else { return }
        let target = file(for: chart.key)
        DispatchQueue.global(qos: .utility).async { try? Data(text.utf8).write(to: target, options: .atomic) }
        charts[chart.key] = chart
        ids[chart.key] = ChartID.of(text)
        byName[Self.nameKey(title: chart.title, artist: chart.artist)] = chart
        refreshSoon()
    }

    /// Which of a phone's charts (by fingerprint) aren't here yet.
    func wanted(of offered: [String], reply: @escaping ([String]) -> Void) {
        let answer = { [weak self] in
            guard let self else { return }
            let have = Set(self.ids.values)
            reply(offered.filter { !have.contains($0) })
        }
        if loaded { answer() } else { waiting.append(answer) }
    }

    /// A note chart from a phone for this song, if there is one.
    func chart(title: String, artist: String) -> Chart? {
        byName[Self.nameKey(title: title, artist: artist)]
    }

    /// The chart for a simplified "title|artist" name, as made by `nameKey`.
    func entry(named name: String) -> SongEntry? {
        byName[name].map(SongEntry.init)
    }

    func remove(key: String) {
        try? FileManager.default.removeItem(at: file(for: key))
        if let chart = charts.removeValue(forKey: key) {
            byName[Self.nameKey(title: chart.title, artist: chart.artist)] = nil
        }
        ids[key] = nil
        refreshSoon()
    }
}
