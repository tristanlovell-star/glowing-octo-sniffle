import Foundation

/// The kinds of thing worth pulling out of a conversation, from the owner's point of view.
enum NoteKind: String, Codable, CaseIterable, Identifiable {
    case commitment, action, delegation, agreement, keyPoint, context

    var id: String { rawValue }

    var title: String {
        switch self {
        case .commitment: return "Commitments I made"
        case .action: return "Actions for me"
        case .delegation: return "Delegated and owed to me"
        case .agreement: return "Agreements and decisions"
        case .keyPoint: return "Key points"
        case .context: return "Critical context"
        }
    }

    var symbol: String {
        switch self {
        case .commitment: return "hand.raised"
        case .action: return "checklist"
        case .delegation: return "arrowshape.turn.up.right"
        case .agreement: return "checkmark.seal"
        case .keyPoint: return "lightbulb"
        case .context: return "exclamationmark.bubble"
        }
    }

    /// What each kind means, as given to the AI.
    static let definitions = """
    - commitment: something the owner promised or agreed to do for someone else.
    - action: something the owner needs to do that came out of the conversation but wasn't promised to anyone.
    - delegation: something the owner asked someone else to do, or that someone else said they would do \
    and the owner will want to follow up.
    - agreement: a decision or agreement reached between the people present.
    - keyPoint: an important fact, number, date, opinion or piece of news worth remembering.
    - context: background that changes how the owner should act or interpret things later \
    (a risk, a constraint, someone's concern or mood, a change of plan).
    """
}

struct NoteItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: NoteKind
    var text: String
    /// Who is responsible: "me" for the owner, otherwise a name, or empty.
    var owner: String = ""
    /// Who it's owed to or agreed with, if anyone.
    var counterparty: String = ""
    /// When it's due, as said ("Friday"), or empty.
    var due: String = ""
    /// A few words from the transcript that back it up.
    var quote: String = ""
    /// "high", "medium" or "low".
    var confidence: String = "high"
}

struct TranscriptLine: Codable, Equatable {
    var at: Date
    var text: String
    /// "near" (probably the owner), "far" (probably someone else) or "".
    var voice: String = ""
}

struct Engagement: Codable, Identifiable, Equatable {
    enum Status: String, Codable {
        /// Audio saved, not yet transcribed.
        case recorded
        /// Transcript saved, not yet turned into notes.
        case transcribed
        case done
        /// Nothing worth keeping (too few words, TV, small talk).
        case skipped
    }

    var id: UUID
    var start: Date
    var end: Date
    var speechSeconds: Double
    var source: String
    var status: Status = .recorded
    /// File name of the audio in the capture folder, while it's still kept.
    var audioFile: String?
    var segment: CapturedSegment?
    var words = 0
    var title = ""
    var summary = ""
    var people: [String] = []
    var calendarEvent = ""
    var items: [NoteItem] = []
    var error: String?
    var attempts = 0
}

/// Something the AI learned (or was told) that helps it understand later conversations.
struct ContextEntry: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case person, organisation, project, term, fact
        var id: String { rawValue }
        var title: String {
            switch self {
            case .person: return "People"
            case .organisation: return "Organisations"
            case .project: return "Projects"
            case .term: return "Terms and acronyms"
            case .fact: return "Standing facts"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    var name: String
    var detail: String
    /// True if the AI added it; false if the owner wrote or edited it.
    var learned = false
    var added = Date()
    var lastSeen: Date?
}

struct ContextUpdate: Codable, Equatable {
    var kind: String
    var name: String
    var detail: String
}

/// Everything the app knows about the owner's world. Sent with every conversation so names, projects
/// and jargon are understood, and added to automatically as new ones come up.
struct ContextBook: Codable, Equatable {
    /// Who the owner is, in their own words.
    var about = ""
    var entries: [ContextEntry] = []
    /// Names of learned entries the owner deleted, so they aren't learned again.
    var ignored: [String] = []

    /// Applies what the AI learned. The owner's own entries are never overwritten.
    /// Returns the entries that were added or changed.
    @discardableResult
    mutating func apply(_ updates: [ContextUpdate], at date: Date = Date()) -> [ContextEntry] {
        var changed: [ContextEntry] = []
        for update in updates {
            let name = update.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = update.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let kind = ContextEntry.Kind(rawValue: update.kind),
                  !ignored.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            if let index = entries.firstIndex(where: { $0.kind == kind && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                entries[index].lastSeen = date
                if entries[index].learned, !detail.isEmpty, entries[index].detail != detail {
                    entries[index].detail = detail
                    changed.append(entries[index])
                }
            } else {
                let entry = ContextEntry(kind: kind, name: name, detail: detail, learned: true, added: date, lastSeen: date)
                entries.append(entry)
                changed.append(entry)
            }
        }
        return changed
    }

    mutating func remove(_ entry: ContextEntry) {
        entries.removeAll { $0.id == entry.id }
        if entry.learned { ignored.append(entry.name) }
    }

    /// Names and terms the speech recogniser should expect to hear.
    var vocabulary: [String] {
        Array(Set(entries.filter { $0.kind != .fact }.map(\.name))).sorted().prefix(200).map { $0 }
    }

    /// The book as text for the AI. The owner's entries all go in; learned ones most recent first, up to a limit.
    func prompt(limit: Int = 200) -> String {
        var text = "ABOUT THE OWNER\n" + (about.isEmpty ? "(nothing written yet)" : about) + "\n"
        let mine = entries.filter { !$0.learned }
        let learned = entries.filter(\.learned).sorted { ($0.lastSeen ?? $0.added) > ($1.lastSeen ?? $1.added) }
        let chosen = mine + learned.prefix(max(0, limit - mine.count))
        for kind in ContextEntry.Kind.allCases {
            let group = chosen.filter { $0.kind == kind }.sorted { $0.name < $1.name }
            guard !group.isEmpty else { continue }
            text += "\n\(kind.title.uppercased())\n"
            for entry in group {
                text += "- \(entry.name)" + (entry.detail.isEmpty ? "" : ": \(entry.detail)") + (entry.learned ? "" : " [confirmed by owner]") + "\n"
            }
        }
        if !ignored.isEmpty {
            text += "\nDO NOT ADD THESE AGAIN (the owner removed them): " + ignored.suffix(50).joined(separator: ", ") + "\n"
        }
        return text
    }
}

/// The overview the AI writes at the end of the day, on top of the itemised notes.
struct DayOverview: Codable, Equatable {
    var headline = ""
    var summary = ""
    var priorities: [String] = []
    var followUps: [String] = []
    var openQuestions: [String] = []
}

struct DayLog: Codable, Identifiable, Equatable {
    /// "2026-12-16"
    var key: String
    var engagements: [Engagement] = []
    /// Moments the owner flagged as important (from the watch or phone).
    var markers: [Date] = []
    var overview: DayOverview?
    var learned: [ContextEntry] = []
    /// When the day pack was emailed (or made ready, if email isn't set up).
    var packedAt: Date?
    var emailed = false
    var lastPackAttempt: Date?

    var id: String { key }

    var items: [NoteItem] { engagements.flatMap(\.items) }
    var kept: [Engagement] { engagements.filter { $0.status == .done }.sorted { $0.start < $1.start } }
    var pending: [Engagement] { engagements.filter { $0.status == .recorded || $0.status == .transcribed } }
    var speechSeconds: Double { engagements.reduce(0) { $0 + $1.speechSeconds } }

    static let keyFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func key(for date: Date) -> String { keyFormat.string(from: date) }
    var date: Date { Self.keyFormat.date(from: key) ?? Date() }
}

struct Settings: Codable, Equatable {
    enum Processing: String, Codable, CaseIterable, Identifiable {
        case asIGo, charging, endOfDay
        var id: String { rawValue }
        var title: String {
            switch self {
            case .asIGo: return "After each conversation"
            case .charging: return "Only while charging"
            case .endOfDay: return "At the end of the day"
            }
        }
    }

    enum MailProvider: String, Codable, CaseIterable, Identifiable {
        case resend, agentMail
        var id: String { rawValue }
        var title: String { self == .resend ? "Resend" : "AgentMail" }
    }

    var onboarded = false
    var recipient = ""
    var mailProvider = MailProvider.resend
    /// Resend: the "from" address. AgentMail: the inbox to send from.
    var mailFrom = "Earshot <onboarding@resend.dev>"
    var packHour = 18
    var packMinute = 0
    var stopAfterPack = true
    /// 0 = only clear speech nearby, 1 = normal, 2 = pick up quiet speech.
    var sensitivity = 1
    /// Seconds of silence that end a conversation.
    var silenceToClose = 120.0
    var processing = Processing.asIGo
    var keepAudio = false
    var useCalendar = true
    /// Speech language, e.g. "en-AU". Empty = the phone's language.
    var language = ""
    var keepDays = 90

    var gate: VoiceGate.Config {
        var config = VoiceGate.Config()
        config.openMargin = [14, 10, 7][min(max(sensitivity, 0), 2)]
        config.closeMargin = [7, 5, 3.5][min(max(sensitivity, 0), 2)]
        return config
    }

    var segments: SegmentLogic.Config {
        var config = SegmentLogic.Config()
        config.closeAfterSilence = silenceToClose
        return config
    }
}
