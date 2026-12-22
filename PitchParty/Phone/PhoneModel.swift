import Foundation
import SwiftUI
import UIKit

struct StoredChart: Identifiable, Equatable {
    let key: String
    let title: String
    let artist: String
    /// Who sang the tune in, for charts made on the Apple TV.
    let taughtBy: String?
    /// Fingerprint of the file's text.
    let fingerprint: String
    let url: URL
    var id: String { key }
}

final class PhoneModel: ObservableObject {
    @Published var link: TVLink.State = .searching
    @Published var status = GameStatus(phase: .lobby)
    @Published var micAllowed: Bool?
    @Published var micError: String?
    @Published var note: Float?
    @Published var level: Float = 0
    @Published var charts: [StoredChart] = []
    @Published var importMessage: String?

    @Published var name: String {
        didSet {
            UserDefaults.standard.set(name, forKey: "PitchParty.name")
            tv.rename(name)
        }
    }

    /// 0 (picks up everything) to 1 (only loud, close singing).
    @Published var gate: Double {
        didSet {
            UserDefaults.standard.set(gate, forKey: "PitchParty.gate")
            mic.silenceLevel = Self.silenceLevel(forGate: gate)
        }
    }

    /// How loud this singer's voice is through the TV: 0 (off) to 1.
    @Published var voice: Double {
        didSet {
            UserDefaults.standard.set(voice, forKey: "PitchParty.voice")
            mic.voiceGain = Self.voiceGain(for: voice)
        }
    }

    static func voiceGain(for voice: Double) -> Float {
        // The microphone's raw signal is quiet, so the top of the slider is a big boost.
        voice <= 0.01 ? 0 : Float(0.5 * pow(40, voice))
    }

    private let mic = MicEngine()
    private let tv: TVLink
    private var latest: (note: Float?, level: Float) = (nil, 0)
    private var meter: Timer?

    private let folder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Charts", isDirectory: true)
    }()

    static func silenceLevel(forGate gate: Double) -> Float {
        // 0.003 (very sensitive) to 0.08 (needs a loud voice), on a curve that feels even.
        Float(0.003 * pow(0.08 / 0.003, gate))
    }

    init() {
        let defaults = UserDefaults.standard
        var id = defaults.string(forKey: "PitchParty.id") ?? ""
        if id.isEmpty {
            id = UUID().uuidString
            defaults.set(id, forKey: "PitchParty.id")
        }
        let savedName = defaults.string(forKey: "PitchParty.name") ?? ""
        name = savedName
        gate = defaults.object(forKey: "PitchParty.gate") as? Double ?? 0.5
        voice = defaults.double(forKey: "PitchParty.voice")
        tv = TVLink(id: id, name: savedName)
        mic.silenceLevel = Self.silenceLevel(forGate: gate)
        mic.voiceGain = Self.voiceGain(for: voice)
        mic.onVoice = { [weak self] rate, pcm in
            DispatchQueue.main.async {
                guard let self, self.tv.isConnected else { return }
                self.tv.send(.voice(rate: rate, pcm: pcm))
            }
        }

        tv.onState = { [weak self] state in self?.link = state }
        tv.onStatus = { [weak self] status in self?.status = status }
        tv.onWelcome = { [weak self] in self?.offerCharts() }
        tv.onWanted = { [weak self] ids in self?.sendCharts(ids) }
        tv.onChart = { [weak self] text in self?.keep(taught: text) }
        mic.onReading = { [weak self] time, midi, level in
            // Audio thread: hop to the main queue to send and to update the meter.
            DispatchQueue.main.async {
                guard let self else { return }
                self.latest = (midi, level)
                if self.tv.isConnected { self.tv.send(.pitch(time: time, midi: midi, level: level)) }
            }
        }
        loadCharts()
    }

    /// Called when the app comes to the front.
    func resume() {
        UIApplication.shared.isIdleTimerDisabled = true
        tv.start()
        MicEngine.requestPermission { [weak self] granted in
            guard let self else { return }
            self.micAllowed = granted
            guard granted else { return }
            do {
                try self.mic.start()
                self.micError = nil
            } catch {
                self.micError = error.localizedDescription
            }
        }
        meter?.invalidate()
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.note != self.latest.note { self.note = self.latest.note }
            if abs(self.level - self.latest.level) > 0.0005 { self.level = self.latest.level }
        }
        RunLoop.main.add(timer, forMode: .common)
        meter = timer
    }

    /// Called when the app leaves the screen.
    func suspend() {
        UIApplication.shared.isIdleTimerDisabled = false
        meter?.invalidate()
        meter = nil
        mic.stop()
        tv.stop()
        latest = (nil, 0)
        note = nil
        level = 0
    }

    // MARK: - Song charts

    private static let work = DispatchQueue(label: "PitchParty.charts", qos: .userInitiated)
    private var chartsLoaded = false

    private static func stored(_ text: String, at url: URL) -> StoredChart? {
        guard let chart = try? Chart.parse(text) else { return nil }
        return StoredChart(key: chart.key, title: chart.title, artist: chart.artist, taughtBy: chart.taughtBy,
                           fingerprint: ChartID.of(text), url: url)
    }

    private static func sorted(_ charts: [StoredChart]) -> [StoredChart] {
        charts.sorted { ($0.title.lowercased(), $0.artist.lowercased()) < ($1.title.lowercased(), $1.artist.lowercased()) }
    }

    private func loadCharts() {
        let folder = folder
        Self.work.async { [weak self] in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            var seen = Set<String>()
            var found: [StoredChart] = []
            for url in urls {
                guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8),
                      let chart = PhoneModel.stored(text, at: url), seen.insert(chart.key).inserted else { continue }
                found.append(chart)
            }
            let charts = PhoneModel.sorted(found)
            DispatchQueue.main.async {
                guard let self else { return }
                self.charts = charts
                self.chartsLoaded = true
                self.offerCharts()
            }
        }
    }

    /// Tells the TV which charts are here. It asks for the ones it's missing.
    private func offerCharts() {
        guard chartsLoaded, tv.isConnected, !charts.isEmpty else { return }
        tv.send(.library(ids: charts.map(\.fingerprint)))
    }

    private func sendCharts(_ fingerprints: [String]) {
        let wanted = Set(fingerprints)
        let urls = charts.filter { wanted.contains($0.fingerprint) }.map(\.url)
        Self.work.async { [weak self] in
            // A few at a time, so a big library doesn't flood the connection.
            for batch in stride(from: 0, to: urls.count, by: 25) {
                let texts = urls[batch..<min(batch + 25, urls.count)].compactMap { url in
                    (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
                }
                DispatchQueue.main.sync {
                    guard let self, self.tv.isConnected else { return }
                    for text in texts { self.tv.send(.chart(text: text)) }
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }

    /// Every chart file in what was picked: single files, or whole folders searched all the way down.
    private static func chartFiles(in urls: [URL]) -> [URL] {
        var files: [URL] = []
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                let all = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
                while let file = all?.nextObject() as? URL {
                    if file.pathExtension.lowercased() == "txt" { files.append(file) }
                }
            } else {
                files.append(url)
            }
        }
        return files
    }

    func importCharts(from urls: [URL]) {
        importMessage = "Adding charts…"
        let folder = folder
        let existing = Dictionary(charts.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        Self.work.async { [weak self] in
            let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
            var all = existing
            var added = 0, failed = 0
            for url in PhoneModel.chartFiles(in: urls) {
                let target = folder.appendingPathComponent(UUID().uuidString + ".txt")
                guard let data = try? Data(contentsOf: url), let text = try? Chart.text(from: data),
                      let chart = PhoneModel.stored(text, at: target) else {
                    failed += 1
                    continue
                }
                if let old = all[chart.key] {
                    if old.fingerprint == chart.fingerprint { continue }
                    try? FileManager.default.removeItem(at: old.url)
                }
                guard (try? Data(text.utf8).write(to: target, options: .atomic)) != nil else {
                    failed += 1
                    continue
                }
                all[chart.key] = chart
                added += 1
            }
            let charts = PhoneModel.sorted(Array(all.values))
            let (wereAdded, didFail) = (added, failed)
            DispatchQueue.main.async {
                guard let self else { return }
                self.charts = charts
                var parts: [String] = []
                if wereAdded > 0 { parts.append("Added \(wereAdded) chart\(wereAdded == 1 ? "" : "s").") }
                if didFail > 0 { parts.append("\(didFail) file\(didFail == 1 ? " wasn't a song chart" : "s weren't song charts") and \(didFail == 1 ? "was" : "were") skipped.") }
                if parts.isEmpty { parts.append("Those charts were already here.") }
                self.importMessage = parts.joined(separator: " ")
                self.offerCharts()
            }
        }
    }

    /// A tune someone sang in on the Apple TV, sent here for safe keeping.
    private func keep(taught text: String) {
        let target = folder.appendingPathComponent(UUID().uuidString + ".txt")
        guard let chart = Self.stored(text, at: target) else { return }
        if let old = charts.first(where: { $0.key == chart.key }) {
            if old.fingerprint == chart.fingerprint { return }
            try? FileManager.default.removeItem(at: old.url)
            charts.removeAll { $0.key == chart.key }
        }
        guard (try? Data(text.utf8).write(to: target, options: .atomic)) != nil else { return }
        charts = Self.sorted(charts + [chart])
    }

    func delete(key: String) {
        guard let chart = charts.first(where: { $0.key == key }) else { return }
        try? FileManager.default.removeItem(at: chart.url)
        charts.removeAll { $0.key == key }
        if tv.isConnected { tv.send(.removeChart(key: key)) }
    }
}
