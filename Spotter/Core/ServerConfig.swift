import Foundation

/// Where the family server lives. Empty in the repository; the TestFlight and Install workflows
/// write the address in at build time.
enum ServerConfig {
    static let address = ""

    static var url: URL? {
        return address.isEmpty ? nil : URL(string: address)
    }
}
