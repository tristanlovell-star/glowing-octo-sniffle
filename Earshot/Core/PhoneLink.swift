import Foundation
import WatchConnectivity

/// The iPhone's end of the connection to the Apple Watch: sends the listening state to the watch,
/// takes commands from it, and receives conversations the watch recorded by itself.
final class PhoneLink: NSObject, WCSessionDelegate {
    static let shared = PhoneLink()
    private weak var model: AppModel?

    @MainActor
    func activate(model: AppModel) {
        self.model = model
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ state: LinkState) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              let data = state.encoded() else { return }
        try? WCSession.default.updateApplicationContext([LinkKey.state: data])
    }

    private func handle(_ message: [String: Any]) {
        guard let raw = message[LinkKey.command] as? String, let command = LinkCommand(rawValue: raw) else { return }
        Task { @MainActor in
            guard let model = self.model else { return }
            switch command {
            case .pause: model.pause()
            case .resume: model.resume()
            case .mark: model.mark()
            case .watchCaptureStarted:
                // Two microphones on one conversation would produce everything twice.
                model.watchCapturing = true
                if model.engine.mode == .listening { model.pause() }
            case .watchCaptureEnded:
                model.watchCapturing = false
                if model.engine.mode == .paused { model.resume() }
            }
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { handle(message) }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { handle(userInfo) }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file is deleted when this method returns, so it's moved before anything else.
        guard let data = file.metadata?[LinkKey.segment] as? Data,
              let segment = try? JSONDecoder().decode(CapturedSegment.self, from: data) else { return }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("Earshot/capture")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(segment.fileName)
        try? FileManager.default.removeItem(at: destination)
        guard (try? FileManager.default.moveItem(at: file.fileURL, to: destination)) != nil else { return }
        try? data.write(to: CaptureEngine.sidecar(for: destination))
        Task { @MainActor in self.model?.ingest(segment) }
    }
}
