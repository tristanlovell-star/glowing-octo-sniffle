import CryptoKit
import Foundation

enum ChartID {
    /// A short fingerprint of a chart file's text, so the phone and the TV can
    /// tell which charts the TV already has without sending them all.
    static func of(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
