import Foundation

/// A shared Claude API key that can be built into the app, so testers don't have to enter their own.
///
/// This file is empty in the repository. The TestFlight workflow rewrites it at build time from the
/// `SPOTTER_CLAUDE_KEY` repository secret (see .github/workflows/spotter-testflight.yml), storing the
/// key scrambled so it isn't sitting in the app as readable text. That only stops casual snooping:
/// anyone determined who has the app file can recover it, so use a dedicated key with a spend limit
/// and only share builds with people you trust.
enum BuiltInKey {
    static let scrambled: [UInt8] = []
    static let mask: [UInt8] = []
    /// Soft monthly cap, in US dollars, on what one phone may spend through the shared key.
    static let monthlyLimitUSD: Double = 20

    static var value: String? {
        guard !scrambled.isEmpty, scrambled.count == mask.count else { return nil }
        let bytes = zip(scrambled, mask).map { $0 ^ $1 }
        return String(bytes: bytes, encoding: .utf8)
    }

    static var isPresent: Bool { value != nil }
}
