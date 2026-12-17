import XCTest
@testable import Earshot

/// Checks the parts that can be checked without a microphone: deciding what counts as speech,
/// grouping it into conversations, the context book, and the day pack layout.
final class EarshotTests: XCTestCase {

    // MARK: - Voice gate

    /// Feeds the gate `seconds` of audio at one level, in 0.1 s slices. Returns how long it was open.
    @discardableResult
    private func run(_ gate: inout VoiceGate, level: Float, seconds: Double) -> Double {
        var open = 0.0
        for _ in 0..<Int(seconds * 10) where gate.feed(level: level, duration: 0.1) { open += 0.1 }
        return open
    }

    func testGateStaysShutInAQuietRoom() {
        var gate = VoiceGate()
        XCTAssertEqual(run(&gate, level: -58, seconds: 60), 0)
    }

    func testGateOpensForSpeechAndClosesAfterIt() {
        var gate = VoiceGate()
        run(&gate, level: -58, seconds: 5)
        let open = run(&gate, level: -30, seconds: 3)
        XCTAssertGreaterThan(open, 2.5, "speech well above the room should open the gate almost at once")
        run(&gate, level: -58, seconds: 3)
        XCTAssertFalse(gate.isOpen, "the gate should close shortly after speech stops")
    }

    func testGateIgnoresABriefBump() {
        var gate = VoiceGate()
        run(&gate, level: -58, seconds: 5)
        XCTAssertFalse(gate.feed(level: -20, duration: 0.05))
        XCTAssertEqual(run(&gate, level: -58, seconds: 2), 0)
    }

    func testGateAdaptsToSteadyNoise() {
        var gate = VoiceGate()
        run(&gate, level: -58, seconds: 5)
        // An air conditioner comes on: loud at first compared with the room, but constant.
        run(&gate, level: -40, seconds: 90)
        XCTAssertFalse(gate.isOpen, "constant noise should become the new background")
        XCTAssertGreaterThan(run(&gate, level: -24, seconds: 2), 1.5, "speech over the noise should still open it")
    }

    func testGateBridgesPausesBetweenWords() {
        var gate = VoiceGate()
        run(&gate, level: -58, seconds: 5)
        run(&gate, level: -30, seconds: 2)
        run(&gate, level: -58, seconds: 0.6)
        XCTAssertTrue(gate.isOpen, "a short pause shouldn't close the gate")
    }

    // MARK: - Conversations

    private func feed(_ logic: inout SegmentLogic, speaking: Bool, seconds: Double) -> [SegmentLogic.Event] {
        (0..<Int(seconds)).map { _ in logic.feed(speaking: speaking, duration: 1) }.filter { $0 != .none }
    }

    func testAConversationOpensAndClosesAfterSilence() {
        var logic = SegmentLogic()
        XCTAssertEqual(feed(&logic, speaking: true, seconds: 30), [.open])
        XCTAssertEqual(feed(&logic, speaking: false, seconds: 60), [], "a minute's lull is still the same conversation")
        XCTAssertEqual(feed(&logic, speaking: true, seconds: 30), [])
        XCTAssertEqual(feed(&logic, speaking: false, seconds: 121), [.close(keep: true)])
        XCTAssertFalse(logic.isActive)
    }

    func testAPassingRemarkIsDiscarded() {
        var logic = SegmentLogic()
        XCTAssertEqual(feed(&logic, speaking: true, seconds: 3), [.open])
        XCTAssertEqual(feed(&logic, speaking: false, seconds: 121), [.close(keep: false)])
    }

    func testALongMeetingIsSplit() {
        var logic = SegmentLogic()
        logic.config.maxSpeech = 600
        let events = feed(&logic, speaking: true, seconds: 1300)
        XCTAssertEqual(events, [.open, .close(keep: true), .open, .close(keep: true), .open])
    }

    func testClosingNowKeepsWhatWasSaid() {
        var logic = SegmentLogic()
        _ = feed(&logic, speaking: true, seconds: 20)
        XCTAssertEqual(logic.close(), .close(keep: true))
        XCTAssertEqual(logic.close(), .none)
    }

    // MARK: - Recorded segments

    func testSegmentMapsFileTimeToClockTime() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var segment = CapturedSegment(start: start, end: start.addingTimeInterval(600), fileName: "a.caf", source: "phone")
        // 20 s of speech, a 5-minute silence that wasn't recorded, then more speech.
        segment.spans = [.init(offset: 0, at: start), .init(offset: 20, at: start.addingTimeInterval(320))]
        XCTAssertEqual(segment.date(atOffset: 10), start.addingTimeInterval(10))
        XCTAssertEqual(segment.date(atOffset: 25), start.addingTimeInterval(325))
    }

    func testVoiceHintsFollowLoudness() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var segment = CapturedSegment(start: start, end: start, fileName: "a.caf", source: "phone")
        // Alternating 2-second turns: the wearer (loud) and someone across the table (quiet).
        segment.levels = (0..<40).map { ($0 / 4) % 2 == 0 ? -22 : -38 }
        let pieces = (0..<10).map { Transcriber.Piece(start: Double($0) * 2, end: Double($0) * 2 + 1.9, text: "words \($0)") }
        let lines = Transcriber.lines(from: pieces, segment: segment, fallbackStart: start)
        XCTAssertEqual(lines.map(\.voice), ["near", "far", "near", "far", "near", "far", "near", "far", "near", "far"])
    }

    func testNoVoiceHintsWhenEveryoneIsEquallyLoud() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var segment = CapturedSegment(start: start, end: start, fileName: "a.caf", source: "phone")
        segment.levels = Array(repeating: -30, count: 40)
        let pieces = (0..<10).map { Transcriber.Piece(start: Double($0) * 2, end: Double($0) * 2 + 1.9, text: "words") }
        XCTAssertTrue(Transcriber.lines(from: pieces, segment: segment, fallbackStart: start).allSatisfy { $0.voice.isEmpty })
    }

    func testWordsAreJoinedIntoPassages() {
        let words = [
            Transcriber.Word(start: 0.0, duration: 0.3, text: "I'll"),
            Transcriber.Word(start: 0.4, duration: 0.3, text: "send"),
            Transcriber.Word(start: 0.8, duration: 0.3, text: "it."),
            Transcriber.Word(start: 1.2, duration: 0.3, text: "Thanks"),   // new sentence
            Transcriber.Word(start: 5.0, duration: 0.4, text: "Anyway"),   // after a pause
            Transcriber.Word(start: 5.5, duration: 0.4, text: "moving on"),
        ]
        let passages = Transcriber.passages(from: words)
        XCTAssertEqual(passages.map(\.text), ["I'll send it.", "Thanks", "Anyway moving on"])
        XCTAssertEqual(passages[0].start, 0)
        XCTAssertEqual(passages[0].end, 1.1, accuracy: 0.001)
        XCTAssertEqual(passages[2].start, 5)
    }

    // MARK: - Context book

    func testLearningAddsAndUpdatesButNeverOverwritesTheOwner() {
        var book = ContextBook()
        book.entries = [ContextEntry(kind: .person, name: "Marcus Webb", detail: "Delivery lead, reports to me.")]

        let changed = book.apply([
            ContextUpdate(kind: "person", name: "marcus webb", detail: "Some other description"),
            ContextUpdate(kind: "project", name: "Harbour", detail: "Port customer migration"),
            ContextUpdate(kind: "nonsense", name: "X", detail: "Y"),
        ])
        XCTAssertEqual(changed.map(\.name), ["Harbour"])
        XCTAssertEqual(book.entries.first?.detail, "Delivery lead, reports to me.")
        XCTAssertNotNil(book.entries.first?.lastSeen)

        // A learned entry can be refined by later conversations.
        book.apply([ContextUpdate(kind: "project", name: "Harbour", detail: "Port customer migration, go-live in February")])
        XCTAssertEqual(book.entries.count, 2)
        XCTAssertEqual(book.entries.last?.detail, "Port customer migration, go-live in February")
    }

    func testARemovedLearnedEntryIsNotLearnedAgain() {
        var book = ContextBook()
        book.apply([ContextUpdate(kind: "person", name: "Dana", detail: "Wrong guess")])
        book.remove(book.entries[0])
        book.apply([ContextUpdate(kind: "person", name: "dana", detail: "Wrong guess again")])
        XCTAssertTrue(book.entries.isEmpty)
        XCTAssertTrue(book.prompt().contains("DO NOT ADD"))
    }

    func testPromptMarksWhatTheOwnerConfirmed() {
        var book = DemoData.book
        book.about = "I run operations."
        let prompt = book.prompt()
        XCTAssertTrue(prompt.contains("I run operations."))
        XCTAssertTrue(prompt.contains("- Marcus Webb: Delivery lead, reports to me. [confirmed by owner]"))
        XCTAssertTrue(prompt.contains("- Dana Okafor: Account manager at Northline Freight; main contact for the renewal.\n"))
        XCTAssertTrue(book.vocabulary.contains("Harbour rollout"))
    }

    // MARK: - Day pack

    func testDayPackListsEveryNoteUnderItsKind() {
        var day = DemoData.days[0]
        day.overview = DayOverview(headline: "Two decisions owed by Friday", summary: "A busy day.",
                                   priorities: ["Decide on Harbour <go-live>"], followUps: [], openQuestions: [])
        let pack = DayPack.render(day)
        print("EARSHOT|\n" + pack.text.split(separator: "\n").map { "EARSHOT| \($0)" }.joined(separator: "\n"))

        XCTAssertTrue(pack.subject.contains("Two decisions owed by Friday"))
        for item in day.items { XCTAssertTrue(pack.text.contains(item.text), "missing: \(item.text)") }
        XCTAssertTrue(pack.text.contains("COMMITMENTS I MADE"))
        XCTAssertTrue(pack.text.contains("(fairly sure)"))
        XCTAssertTrue(pack.html.contains("Decide on Harbour &lt;go-live&gt;"), "text must be escaped in the HTML")
        XCTAssertTrue(pack.text.contains("1 conversation has not been turned into notes yet"))
        XCTAssertFalse(pack.text.contains("CHASE"), "empty lists are left out")
    }

    func testDayKeyRoundTrips() {
        let key = DayLog.key(for: Date(timeIntervalSince1970: 1_797_400_000))
        XCTAssertEqual(DayLog.key(for: DayLog(key: key).date), key)
    }

    func testSettingsMapToTheGate() {
        var settings = Settings()
        settings.sensitivity = 2
        settings.silenceToClose = 180
        XCTAssertLessThan(settings.gate.openMargin, VoiceGate.Config().openMargin)
        XCTAssertEqual(settings.segments.closeAfterSilence, 180)
    }
}
