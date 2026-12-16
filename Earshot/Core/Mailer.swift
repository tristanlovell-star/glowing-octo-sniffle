import Foundation

/// Sends the day pack by email through a transactional email service, using the owner's own API key.
/// (An iPhone app can't send mail by itself without the owner tapping Send, so a service is needed
/// for the pack to arrive unattended.)
enum Mailer {
    enum MailError: LocalizedError {
        case notSetUp
        case failed(Int, String)
        var errorDescription: String? {
            switch self {
            case .notSetUp: return "Email isn't set up yet (Settings › Day pack email)."
            case .failed(let code, let message): return "The email service refused the message (\(code)). \(message)"
            }
        }
    }

    static func isSetUp(_ settings: Settings) -> Bool {
        Keychain.mailKey != nil && settings.recipient.contains("@") && !settings.mailFrom.isEmpty
    }

    static func send(subject: String, html: String, text: String, settings: Settings) async throws {
        guard isSetUp(settings), let key = Keychain.mailKey else { throw MailError.notSetUp }
        let url: URL
        let body: [String: Any]
        switch settings.mailProvider {
        case .resend:
            url = URL(string: "https://api.resend.com/emails")!
            body = ["from": settings.mailFrom, "to": [settings.recipient], "subject": subject, "html": html, "text": text]
        case .agentMail:
            // Accepts either a bare address or the "Name <address>" form, and uses just the address.
            var address = settings.mailFrom
            if let open = address.lastIndex(of: "<"), let close = address.lastIndex(of: ">"), open < close {
                address = String(address[address.index(after: open)..<close])
            }
            address = address.trimmingCharacters(in: .whitespacesAndNewlines)
            let inbox = address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? address
            url = URL(string: "https://api.agentmail.to/v0/inboxes/\(inbox)/messages/send")!
            body = ["to": [settings.recipient], "subject": subject, "html": html, "text": text]
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = object?["message"] as? String ?? String(data: data, encoding: .utf8) ?? ""
            throw MailError.failed(code, String(message.prefix(300)))
        }
    }
}
