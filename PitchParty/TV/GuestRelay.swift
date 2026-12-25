import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI

/// Lets guests sing from a web page, with no app to install.
///
/// A web page can't reach the Apple TV directly, so both connect to a small
/// relay on the internet (the same server as the family install page), which
/// passes the game's messages between them. A room code pairs a guest's page
/// with this Apple TV. Everything here runs on the main queue.
final class GuestRelay: ObservableObject {
    static let host = "pitchparty-family-tristanlovell-star.fly.dev"

    /// This Apple TV's code, made once and kept.
    let room: String
    @Published private(set) var connected = false

    /// (guest, one message from their page)
    var onMessage: ((String, Data) -> Void)?
    var onGone: ((String) -> Void)?
    var onDisconnected: (() -> Void)?

    private let session = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private var started = false

    private struct Envelope: Codable {
        var from: String?
        var to: String?
        var data: String?
        var gone: Bool?
    }

    init() {
        let key = "PitchParty.room"
        if let saved = UserDefaults.standard.string(forKey: key), saved.count == 6 {
            room = saved
        } else {
            // No letters or digits that are easy to mix up when read off the TV.
            let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
            room = String((0..<6).map { _ in letters[Int.random(in: 0..<letters.count)] })
            UserDefaults.standard.set(room, forKey: key)
        }
    }

    /// The page a guest opens. The QR code on the TV holds this.
    var joinAddress: String { "https://\(Self.host)/join?room=\(room)" }

    func start() {
        guard !started else { return }
        started = true
        connect()
    }

    private func connect() {
        guard let url = URL(string: "wss://\(Self.host)/relay/host?room=\(room)") else { return }
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        receive(on: task)
        task.sendPing { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.task === task, error == nil else { return }
                self.connected = true
            }
        }
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.task === task else { return }
                switch result {
                case let .success(message):
                    if case let .string(text) = message { self.handle(text) }
                    self.receive(on: task)
                case .failure:
                    // The relay sleeps when unused and the network can drop: keep trying, gently.
                    self.task = nil
                    task.cancel(with: .goingAway, reason: nil)
                    if self.connected {
                        self.connected = false
                        self.onDisconnected?()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                        guard let self, self.task == nil else { return }
                        self.connect()
                    }
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: Data(text.utf8)), let from = envelope.from else { return }
        connected = true
        if envelope.gone == true {
            onGone?(from)
        } else if let data = envelope.data {
            onMessage?(from, Data(data.utf8))
        }
    }

    func send(_ message: Data, to guest: String) {
        guard let task, let text = String(data: message, encoding: .utf8),
              let wrapped = try? JSONEncoder().encode(Envelope(to: guest, data: text)),
              let line = String(data: wrapped, encoding: .utf8) else { return }
        task.send(.string(line)) { _ in }
    }
}

/// The square code a guest scans with their phone's camera.
struct QRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(for: text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
                .padding(10)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
