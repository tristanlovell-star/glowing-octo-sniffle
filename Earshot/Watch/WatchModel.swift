import AVFoundation
import SwiftUI
import WatchConnectivity
import WatchKit

/// The watch's side: a remote control for the iPhone's listening, plus its own recorder for when
/// the watch is the better microphone (phone in a bag, or left on the desk).
@MainActor
final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published var phone = LinkState()
    @Published var capture = CaptureEngine.Status()
    @Published var queued = 0
    @Published var notice: String?

    let demo = ProcessInfo.processInfo.arguments.contains("-demo")
    private let engine: CaptureEngine
    private var lastHeard = Date()
    /// Recording on the watch stops by itself after this much silence, to protect its battery.
    private let idleLimit: TimeInterval = 10 * 60

    override init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        engine = CaptureEngine(directory: documents.appendingPathComponent("capture"), source: "watch")
        super.init()
        if demo {
            phone = LinkState(mode: "listening", hearing: true, engagements: 3, items: 8)
            return
        }
        engine.onStatus = { [weak self] status in self?.received(status) }
        engine.onSegment = { [weak self] segment, url in self?.transfer(segment, url) }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    var recording: Bool { capture.mode == .listening }

    // MARK: - Remote control

    func send(_ command: LinkCommand) {
        guard !demo, WCSession.default.activationState == .activated else { return }
        let message = [LinkKey.command: command.rawValue]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(message, replyHandler: nil) { _ in
                WCSession.default.transferUserInfo(message)
            }
        } else {
            // Delivered when the phone is next in range.
            WCSession.default.transferUserInfo(message)
        }
    }

    func mark() {
        send(.mark)
        WKInterfaceDevice.current().play(.success)
    }

    // MARK: - Recording on the watch

    func startRecording() {
        guard !demo else { return }
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                notice = "Allow the microphone for Earshot in the Watch app on your iPhone."
                return
            }
            do {
                try engine.start()
                lastHeard = Date()
                notice = nil
                send(.watchCaptureStarted)
                WKInterfaceDevice.current().play(.start)
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    func stopRecording() {
        engine.stop()
        send(.watchCaptureEnded)
        WKInterfaceDevice.current().play(.stop)
    }

    private func received(_ status: CaptureEngine.Status) {
        capture = status
        if status.hearing || status.segmentOpen { lastHeard = Date() }
        if status.mode == .listening, Date().timeIntervalSince(lastHeard) > idleLimit { stopRecording() }
    }

    private func transfer(_ segment: CapturedSegment, _ url: URL) {
        guard let data = try? JSONEncoder().encode(segment) else { return }
        WCSession.default.transferFile(url, metadata: [LinkKey.segment: data])
        queued = WCSession.default.outstandingFileTransfers.count
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let state = LinkState.decode(session.receivedApplicationContext[LinkKey.state] as? Data)
        Task { @MainActor in
            if let state { self.phone = state }
            // Send anything recorded earlier that never made it across.
            let sending = Set(session.outstandingFileTransfers.map { $0.file.fileURL.lastPathComponent })
            for (segment, url) in self.engine.orphans(excluding: sending) { self.transfer(segment, url) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let state = LinkState.decode(applicationContext[LinkKey.state] as? Data) else { return }
        Task { @MainActor in self.phone = state }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let url = fileTransfer.file.fileURL
        let remaining = session.outstandingFileTransfers.count
        Task { @MainActor in
            self.queued = remaining
            // Kept on the watch until the phone has it.
            guard error == nil else { return }
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: CaptureEngine.sidecar(for: url))
        }
    }
}
