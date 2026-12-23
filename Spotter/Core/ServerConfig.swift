import Foundation

/// Where the family server lives. Empty in the repository; the TestFlight and Install workflows
/// write the address in at build time.
enum ServerConfig {
    static let address = ""

    static var url: URL? {
        #if SCREEN_TIME_LAB
        // Lab builds come from Xcode, which doesn't know the address, so the lab screen asks for it.
        if address.isEmpty, let typed = UserDefaults.standard.string(forKey: "lab.serverAddress"), !typed.isEmpty {
            return URL(string: typed.trimmingCharacters(in: .whitespaces))
        }
        #endif
        return address.isEmpty ? nil : URL(string: address)
    }
}
