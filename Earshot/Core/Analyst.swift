import Foundation

/// Turns transcripts into notes using the Claude API, with the owner's own API key.
/// Only text is sent (never audio): the transcript, the context book and nearby calendar entries.
struct Analyst {
    enum AnalystError: LocalizedError {
        case noKey
        case http(Int, String)
        case declined
        case truncated
        case badResponse

        var errorDescription: String? {
            switch self {
            case .noKey: return "Add your Claude API key in Settings to turn conversations into notes."
            case .http(401, _): return "Your Claude API key was rejected. Check it in Settings."
            case .http(429, _): return "Claude is rate-limited right now. Notes will be retried."
            case .http(let code, let message) where code >= 500: return "Claude is temporarily unavailable (\(code)). \(message)"
            case .http(_, let message): return message
            case .declined: return "Claude declined to process this conversation."
            case .truncated: return "Claude's answer was cut off."
            case .badResponse: return "Couldn't read Claude's answer."
            }
        }

        /// Worth trying again later without the owner doing anything.
        var isTemporary: Bool {
            switch self {
            case .http(let code, _): return code == 429 || code >= 500
            case .truncated, .badResponse: return true
            default: return false
            }
        }
    }

    static let model = "claude-opus-5-5"
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    static let situation = """
    You work inside Earshot, an app that listens to one person's day through their iPhone or Apple Watch \
    and turns what was said into notes they can act on. That person is "the owner". You are given \
    transcripts made by on-device speech recognition, and you write the notes.

    What to know about the transcripts:
    - They capture everything the device heard while people were talking: meetings, phone calls (the \
    owner's side only), corridor chats, and also things that don't matter, such as a TV, a podcast, \
    strangers nearby or small talk.
    - There are no speaker labels. Some lines carry a hint: [near] means the voice was loud, so probably \
    the owner; [far] means it was quieter, so probably someone else. It is a rough guess from volume. \
    Trust what is actually said (who is addressed by name, who says "I'll do it") over the hint.
    - Speech recognition makes mistakes, especially with names and jargon. The context book lists the \
    people, projects and terms in the owner's world: use it to work out what was really said, and write \
    names the way the book spells them.

    What the owner wants from you: an accurate record of what they are now on the hook for, what others \
    owe them, what was decided, and what they need to remember. They will act on your notes without \
    listening back, so a wrong note is worse than a missing one. When it is unclear who took something \
    on, or whether it was actually agreed, say so in the note and mark its confidence low rather than \
    guessing. Do not invent detail that is not in the transcript.
    """

    // MARK: - One engagement

    struct EngagementNotes: Decodable {
        struct Item: Decodable {
            var kind: String
            var text: String
            var owner: String
            var counterparty: String
            var due: String
            var quote: String
            var confidence: String
        }
        var relevant: Bool
        var title: String
        var summary: String
        var people: [String]
        var items: [Item]
        var contextUpdates: [ContextUpdate]
    }

    /// Notes for one conversation. `earlier` is a one-line reminder of the conversation just before, if it was recent.
    func notes(lines: [TranscriptLine], book: ContextBook, calendar: [String], markers: [Date],
               earlier: String, source: String) async throws -> EngagementNotes {
        guard let first = lines.first else { throw AnalystError.badResponse }
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm:ss"
        let day = DateFormatter()
        day.dateFormat = "EEEE d MMMM yyyy"

        // Flagged moments are woven into the transcript at the point they happened.
        var pendingMarkers = markers.sorted()
        var transcript = ""
        for line in lines {
            while let marker = pendingMarkers.first, marker <= line.at {
                transcript += "[\(clock.string(from: marker))] *** THE OWNER FLAGGED THIS MOMENT AS IMPORTANT ***\n"
                pendingMarkers.removeFirst()
            }
            transcript += "[\(clock.string(from: line.at))\(line.voice.isEmpty ? "" : " \(line.voice)")] \(line.text)\n"
        }
        for marker in pendingMarkers {
            transcript += "[\(clock.string(from: marker))] *** THE OWNER FLAGGED THIS MOMENT AS IMPORTANT ***\n"
        }

        let details = """
        WHEN: \(day.string(from: first.at)), starting \(clock.string(from: first.at))
        HEARD BY: the owner's \(source == "watch" ? "Apple Watch" : "iPhone")
        IN THE OWNER'S CALENDAR AROUND THIS TIME:
        \(calendar.isEmpty ? "(nothing, or calendar not shared)" : calendar.joined(separator: "\n"))
        \(earlier.isEmpty ? "" : "JUST BEFORE THIS: \(earlier)\n")
        TRANSCRIPT
        \(transcript)
        """

        let task = """
        Write the notes for this one conversation.

        First decide whether it is worth keeping. Set "relevant" to false when there is nothing the owner \
        would want in their notes: background media, other people's conversations, pleasantries, ordering \
        coffee. When it is false, leave the other fields empty. A moment the owner flagged is always relevant.

        Otherwise:
        - title: a few words naming the conversation, using the calendar entry if one clearly matches.
        - summary: two to four sentences on what it was about and where it landed.
        - people: who took part or was discussed in a way that matters, by name where known.
        - items: everything worth pulling out, each as one of these kinds:
        \(NoteKind.definitions)
        For each item: "text" is one self-contained sentence that will still make sense tomorrow, out of \
        context. "owner" is who is responsible ("me" for the owner, otherwise their name, or "" if nobody). \
        "counterparty" is who it is owed to or agreed with, or "". "due" is the deadline as it was said \
        (for example "Friday" or "end of month"), or "". "quote" is a few words from the transcript that \
        back the item up. "confidence" is high, medium or low.
        Give extra weight to whatever was being said around a flagged moment.
        - contextUpdates: durable things you learned that would help you understand this person's future \
        conversations and are not already in the context book: who someone is and how they relate to the \
        owner, what a project is, what an acronym means, a standing fact. Only what the transcript \
        actually supports, nothing that will be stale next week, and nothing sensitive about people's \
        private lives. To correct an entry that is not marked as confirmed by the owner, reuse its exact \
        name. Usually this list is short or empty.
        """

        let schema = Schema.object([
            "relevant": Schema.boolean,
            "title": Schema.string,
            "summary": Schema.string,
            "people": Schema.array(Schema.string),
            "items": Schema.array(Schema.object([
                "kind": Schema.oneOf(NoteKind.allCases.map(\.rawValue)),
                "text": Schema.string,
                "owner": Schema.string,
                "counterparty": Schema.string,
                "due": Schema.string,
                "quote": Schema.string,
                "confidence": Schema.oneOf(["high", "medium", "low"]),
            ])),
            "contextUpdates": Self.updatesSchema,
        ])

        let text = try await send(book: book, content: details + "\n" + task, schema: schema, effort: "medium")
        guard let data = text.data(using: .utf8),
              let notes = try? JSONDecoder().decode(EngagementNotes.self, from: data) else {
            throw AnalystError.badResponse
        }
        return notes
    }

    // MARK: - The whole day

    struct DayNotes: Decodable {
        var headline: String
        var summary: String
        var priorities: [String]
        var followUps: [String]
        var openQuestions: [String]
        var contextUpdates: [ContextUpdate]
    }

    /// The overview at the top of the day pack, written from the day's notes (not the transcripts).
    func overview(of day: DayLog, book: ContextBook) async throws -> DayNotes {
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        let dayName = DateFormatter()
        dayName.dateFormat = "EEEE d MMMM yyyy"
        var notes = "NOTES FROM \(dayName.string(from: day.date).uppercased())\n"
        for engagement in day.kept {
            notes += "\n\(clock.string(from: engagement.start))–\(clock.string(from: engagement.end)) \(engagement.title)"
            if !engagement.people.isEmpty { notes += " (with \(engagement.people.joined(separator: ", ")))" }
            notes += "\n\(engagement.summary)\n"
            for item in engagement.items {
                var line = "- [\(item.kind.rawValue)] \(item.text)"
                if !item.owner.isEmpty { line += " | owner: \(item.owner)" }
                if !item.counterparty.isEmpty { line += " | with: \(item.counterparty)" }
                if !item.due.isEmpty { line += " | due: \(item.due)" }
                if item.confidence != "high" { line += " | confidence: \(item.confidence)" }
                notes += line + "\n"
            }
        }

        let task = """
        These are the notes from all of the owner's conversations today. Write the overview that opens \
        their end-of-day email. The itemised notes are listed in full underneath it, so do not repeat \
        them: tell the owner what the day amounted to and what deserves their attention.

        - headline: one line capturing the day.
        - summary: a short paragraph on what happened and what changed.
        - priorities: the few things the owner should do first, most urgent first, each one sentence. \
        Draw on deadlines and on what other people are waiting for.
        - followUps: things other people owe the owner that are worth chasing, with who and by when.
        - openQuestions: things left unresolved, notes that contradict each other across conversations, \
        or low-confidence notes the owner should check.
        - contextUpdates: durable things about the owner's world that only become clear across the whole \
        day and are not already in the context book. Usually empty.
        Leave a list empty rather than padding it.
        """

        let schema = Schema.object([
            "headline": Schema.string,
            "summary": Schema.string,
            "priorities": Schema.array(Schema.string),
            "followUps": Schema.array(Schema.string),
            "openQuestions": Schema.array(Schema.string),
            "contextUpdates": Self.updatesSchema,
        ])
        let text = try await send(book: book, content: notes + "\n" + task, schema: schema, effort: "medium")
        guard let data = text.data(using: .utf8),
              let result = try? JSONDecoder().decode(DayNotes.self, from: data) else {
            throw AnalystError.badResponse
        }
        return result
    }

    private static let updatesSchema = Schema.array(Schema.object([
        "kind": Schema.oneOf(ContextEntry.Kind.allCases.map(\.rawValue)),
        "name": Schema.string,
        "detail": Schema.string,
    ]))

    // MARK: - Transport

    private func send(book: ContextBook, content: String, schema: [String: Any], effort: String) async throws -> String {
        guard let key = Keychain.claudeKey else { throw AnalystError.noKey }

        // The situation and context book are the same for every conversation in a day, so they go first
        // and are marked cacheable: repeat requests reuse them at a fraction of the price.
        let system: [[String: Any]] = [
            ["type": "text", "text": Self.situation],
            ["type": "text", "text": "THE OWNER'S CONTEXT BOOK\n\n" + book.prompt(), "cache_control": ["type": "ephemeral"]],
        ]
        let format: [String: Any] = ["type": "json_schema", "schema": schema]
        let message: [String: Any] = ["role": "user", "content": content]
        let outputConfig: [String: Any] = ["effort": effort, "format": format]
        let body: [String: Any] = [
            "model": Self.model,
            "max_tokens": 32000,
            "stream": true,
            "system": system,
            "messages": [message],
            "output_config": outputConfig,
            // If a safety classifier declines, let the API retry on its recommended fallback model.
            "fallbacks": "default",
        ]

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AnalystError.badResponse }
        if http.statusCode != 200 {
            var raw = Data()
            for try await byte in bytes { raw.append(byte) }
            throw AnalystError.http(http.statusCode, Self.errorMessage(from: raw))
        }

        var text = ""
        var stopReason: String?
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = event["type"] as? String else { continue }
            switch type {
            case "content_block_delta":
                if let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let piece = delta["text"] as? String {
                    text += piece
                }
            case "message_delta":
                if let delta = event["delta"] as? [String: Any], let reason = delta["stop_reason"] as? String {
                    stopReason = reason
                }
            case "error":
                let message = (event["error"] as? [String: Any])?["message"] as? String ?? "Unknown error"
                throw AnalystError.http(500, message)
            default:
                break
            }
        }

        if stopReason == "refusal" { throw AnalystError.declined }
        if stopReason == "max_tokens" { throw AnalystError.truncated }
        guard !text.isEmpty else { throw AnalystError.badResponse }
        return text
    }

    private static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = object["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        return String(data: data, encoding: .utf8) ?? "Request failed."
    }
}

/// Small builders for the JSON Schemas used with structured outputs.
private enum Schema {
    static let string: [String: Any] = ["type": "string"]
    static let boolean: [String: Any] = ["type": "boolean"]

    static func oneOf(_ values: [String]) -> [String: Any] {
        ["type": "string", "enum": values]
    }

    static func array(_ items: [String: Any]) -> [String: Any] {
        ["type": "array", "items": items]
    }

    /// An object where every property is required and nothing else is allowed.
    static func object(_ properties: [String: [String: Any]]) -> [String: Any] {
        [
            "type": "object",
            "properties": properties,
            "required": properties.keys.sorted(),
            "additionalProperties": false,
        ]
    }
}
