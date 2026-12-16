import Foundation

/// A made-up day, shown when the app is launched with `-demo` (used for the screenshots in the README).
enum DemoData {
    static func time(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    static let ids = [UUID(), UUID(), UUID(), UUID()]

    static var settings: Settings {
        var settings = Settings()
        settings.onboarded = true
        settings.recipient = "you@example.com"
        return settings
    }

    static var book: ContextBook {
        var book = ContextBook()
        book.about = "I'm head of operations at a 60-person logistics software company. I run the delivery, support and facilities teams and report to the CEO, Priya."
        book.entries = [
            ContextEntry(kind: .person, name: "Priya Nair", detail: "CEO, my manager. Weekly one-to-one on Wednesdays."),
            ContextEntry(kind: .person, name: "Marcus Webb", detail: "Delivery lead, reports to me."),
            ContextEntry(kind: .project, name: "Harbour rollout", detail: "Moving the Port of Brisbane customer onto the new platform. Go-live targeted for February."),
            ContextEntry(kind: .term, name: "CAB", detail: "Change advisory board, meets Thursdays, approves production changes."),
            ContextEntry(kind: .person, name: "Dana Okafor", detail: "Account manager at Northline Freight; main contact for the renewal.", learned: true, lastSeen: Date()),
            ContextEntry(kind: .organisation, name: "Northline Freight", detail: "Customer up for renewal in March; unhappy about support response times.", learned: true, lastSeen: Date()),
        ]
        return book
    }

    static var days: [DayLog] {
        var today = DayLog(key: DayLog.key(for: Date()))
        today.engagements = [
            Engagement(id: ids[0], start: time(9, 2), end: time(9, 41), speechSeconds: 1980, source: "phone", status: .done, words: 5100,
                       title: "Harbour rollout stand-up", summary: "The team walked through go-live readiness. Data migration is two days behind because of duplicate customer records, and Marcus wants a decision on whether to slip the date or cut the reporting module from the first release.",
                       people: ["Marcus Webb", "Aiko", "Tom"], calendarEvent: "09:00–09:30 Harbour stand-up",
                       items: [
                        NoteItem(kind: .commitment, text: "Give Marcus a decision by Thursday on whether Harbour go-live slips a week or ships without the reporting module.", owner: "me", counterparty: "Marcus Webb", due: "Thursday", quote: "I'll come back to you by Thursday with a call"),
                        NoteItem(kind: .delegation, text: "Aiko will produce a count of the duplicate customer records and an estimate to clean them.", owner: "Aiko", counterparty: "me", due: "tomorrow", quote: "I can have numbers by tomorrow"),
                        NoteItem(kind: .keyPoint, text: "Data migration for Harbour is two days behind plan because of duplicate customer records.", quote: "we're about two days behind"),
                       ]),
            Engagement(id: ids[1], start: time(11, 15), end: time(11, 52), speechSeconds: 1720, source: "watch", status: .done, words: 4300,
                       title: "Northline renewal call", summary: "Dana raised support response times as the main risk to the renewal. We agreed a 30-day improvement plan with a weekly check-in, and she will hold the renewal paperwork until the first check-in.",
                       people: ["Dana Okafor"],
                       items: [
                        NoteItem(kind: .agreement, text: "Northline will hold the renewal paperwork until after the first weekly check-in on support performance.", counterparty: "Dana Okafor", quote: "let's see the first week and then sign"),
                        NoteItem(kind: .commitment, text: "Send Dana a written 30-day support improvement plan.", owner: "me", counterparty: "Dana Okafor", due: "Friday", quote: "you'll have the plan in writing by Friday"),
                        NoteItem(kind: .context, text: "Dana said her director has already asked for quotes from two competitors, so the renewal is at real risk.", quote: "he's already asked for two other quotes", confidence: "medium"),
                       ]),
            Engagement(id: ids[2], start: time(14, 5), end: time(14, 31), speechSeconds: 1210, source: "phone", status: .done, words: 2900,
                       title: "One-to-one with Priya", summary: "Covered the Harbour decision and the Northline risk. Priya is comfortable with slipping Harbour by a week if the customer is told early, and wants the support plan to include weekend cover.",
                       people: ["Priya Nair"], calendarEvent: "14:00–14:30 Priya / 1:1",
                       items: [
                        NoteItem(kind: .action, text: "Work out the cost of weekend support cover before sending the Northline plan.", owner: "me", due: "Friday"),
                        NoteItem(kind: .keyPoint, text: "Priya would rather slip Harbour by a week than ship without reporting, provided the customer hears this week.", quote: "a week is fine if they hear it from us first"),
                       ]),
            Engagement(id: ids[3], start: time(15, 40), end: time(15, 46), speechSeconds: 312, source: "phone", status: .recorded),
        ]
        today.markers = [time(11, 34)]
        today.overview = DayOverview(
            headline: "Two things are owed by Friday, and the Northline renewal is at risk.",
            summary: "Harbour's data migration is two days behind and the go-live decision is yours to make by Thursday; Priya would rather slip a week than cut reporting. Northline will only renew if support improves, and has competitors' quotes in hand.",
            priorities: ["Tell Marcus that Harbour slips a week, and make sure the customer hears it this week.",
                         "Cost weekend support cover, then send Dana the 30-day plan by Friday."],
            followUps: ["Aiko: count of duplicate customer records and a clean-up estimate, due tomorrow."],
            openQuestions: ["Has Dana's director really asked for two competing quotes? It was said once, in passing."])
        today.learned = Array(book.entries.suffix(2))

        var yesterday = DayLog(key: DayLog.key(for: Date().addingTimeInterval(-86_400)))
        yesterday.engagements = [
            Engagement(id: UUID(), start: time(10, 0).addingTimeInterval(-86_400), end: time(10, 45).addingTimeInterval(-86_400), speechSeconds: 2400, source: "phone", status: .done, words: 6000,
                       title: "Quarterly planning", summary: "Set the three priorities for next quarter.", people: ["Priya Nair", "Marcus Webb"],
                       items: [NoteItem(kind: .agreement, text: "Next quarter's priorities are Harbour go-live, support response times and hiring two engineers.")]),
        ]
        yesterday.overview = DayOverview(headline: "Planning day: three priorities agreed for next quarter.")
        yesterday.packedAt = Date().addingTimeInterval(-50_000)
        yesterday.emailed = true
        return [today, yesterday]
    }

    static var transcripts: [(UUID, [TranscriptLine])] {
        [(ids[1], [
            TranscriptLine(at: time(11, 15), text: "Thanks for making the time, Dana. I wanted to talk through the renewal before the paperwork goes round.", voice: "near"),
            TranscriptLine(at: time(11, 16), text: "Sure. I'll be honest, the thing my director keeps coming back to is support. Tickets are sitting for two days.", voice: "far"),
            TranscriptLine(at: time(11, 34), text: "He's already asked for two other quotes, so I need something concrete to take back.", voice: "far"),
            TranscriptLine(at: time(11, 36), text: "Understood. You'll have the plan in writing by Friday, and we'll check in weekly for the first month.", voice: "near"),
            TranscriptLine(at: time(11, 37), text: "Okay. Let's see the first week and then sign.", voice: "far"),
        ])]
    }
}
