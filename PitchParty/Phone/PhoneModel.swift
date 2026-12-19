import Foundation
import SwiftUI
import UIKit

struct StoredChart: Identifiable, Equatable {
    let key: String
    let title: String
    let artist: String
    let text: String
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
        tv = TVLink(id: id, name: savedName)
        mic.silenceLevel = Self.silenceLevel(forGate: gate)

        tv.onState = { [weak self] state in self?.link = state }
        tv.onStatus = { [weak self] status in self?.status = status }
        tv.onWelcome = { [weak self] in
            guard let self else { return }
            for chart in self.charts { self.tv.send(.chart(text: chart.text)) }
        }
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

    private func loadCharts() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        charts = urls.compactMap { url in
            guard let data = try? Data(contentsOf: url), let text = try? Chart.text(from: data) else { return nil }
            return Self.stored(text)
        }
        .sorted { ($0.title, $0.artist) < ($1.title, $1.artist) }
    }

    private static func stored(_ text: String) -> StoredChart? {
        guard let chart = try? Chart.parse(text) else { return nil }
        return StoredChart(key: chart.key, title: chart.title, artist: chart.artist, text: text)
    }

    func importCharts(from urls: [URL]) {
        var added = 0, failed = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let text = try? Chart.text(from: data),
                  let chart = Self.stored(text) else {
                failed += 1
                continue
            }
            delete(key: chart.key, tellTV: false)
            let target = folder.appendingPathComponent(UUID().uuidString + ".txt")
            guard (try? Data(text.utf8).write(to: target, options: .atomic)) != nil else {
                failed += 1
                continue
            }
            charts.append(chart)
            added += 1
            if tv.isConnected { tv.send(.chart(text: text)) }
        }
        charts.sort { ($0.title, $0.artist) < ($1.title, $1.artist) }
        if failed > 0 {
            importMessage = "\(failed) file\(failed == 1 ? " wasn't a song chart" : "s weren't song charts") and \(failed == 1 ? "was" : "were") skipped."
        } else if added > 0 {
            importMessage = nil
        }
    }

    func delete(key: String, tellTV: Bool = true) {
        guard charts.contains(where: { $0.key == key }) else { return }
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in urls {
            if let data = try? Data(contentsOf: url), let text = try? Chart.text(from: data),
               let chart = try? Chart.parse(text), chart.key == key {
                try? FileManager.default.removeItem(at: url)
            }
        }
        charts.removeAll { $0.key == key }
        if tellTV, tv.isConnected { tv.send(.removeChart(key: key)) }
    }
}
