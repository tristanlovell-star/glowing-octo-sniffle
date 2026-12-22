import XCTest
@testable import PitchCore

final class ChartTests: XCTestCase {
    static let sample = """
    \u{FEFF}#TITLE:Test Song
    #ARTIST:Nobody
    #BPM:60,5
    #GAP:1500
    : 0 4 0 Hel
    : 4 4 2 lo
    - 10
    * 12 8 -3  world
    F 22 2 0  yeah
    P2
    : 30 4 0 other
    E
    : 99 4 0 ignored
    """

    func testParsesHeadersAndNotes() throws {
        let chart = try Chart.parse(Self.sample)
        XCTAssertEqual(chart.title, "Test Song")
        XCTAssertEqual(chart.artist, "Nobody")
        XCTAssertEqual(chart.bpm, 242, accuracy: 0.001)
        XCTAssertEqual(chart.gap, 1.5, accuracy: 0.001)
        XCTAssertEqual(chart.lines.count, 2)
        XCTAssertEqual(chart.lines[0].notes, [
            Note(startBeat: 0, length: 4, pitch: 60, text: "Hel"),
            Note(startBeat: 4, length: 4, pitch: 62, text: "lo"),
        ])
        XCTAssertEqual(chart.lines[1].notes[0], Note(kind: .golden, startBeat: 12, length: 8, pitch: 57, text: " world"))
        XCTAssertEqual(chart.lines[1].notes[1].kind, .freestyle)
        XCTAssertEqual(chart.lines[0].text, "Hello")
        XCTAssertFalse(chart.isBuiltIn)
    }

    func testWindowsLineEndings() throws {
        let chart = try Chart.parse(Self.sample.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(chart.lines.count, 2)
        XCTAssertEqual(chart.lines[0].notes[1].text, "lo")
    }

    func testTiming() throws {
        let chart = try Chart.parse(Self.sample)
        XCTAssertEqual(chart.time(ofBeat: 0), 1.5, accuracy: 1e-9)
        XCTAssertEqual(chart.beat(at: chart.time(ofBeat: 17)), 17, accuracy: 1e-9)
        XCTAssertEqual(chart.lineIndex(at: 0), 0)
        XCTAssertEqual(chart.lineIndex(at: chart.time(ofBeat: 9)), 1)
        XCTAssertNil(chart.lineIndex(at: 999))
    }

    func testRejectsEmptyAndTempoLess() {
        XCTAssertThrowsError(try Chart.parse("#TITLE:x\n#BPM:100\nE\n")) { XCTAssertEqual($0 as? ChartError, .noNotes) }
        XCTAssertThrowsError(try Chart.parse("#TITLE:x\n: 0 4 0 la\nE\n")) { XCTAssertEqual($0 as? ChartError, .badTempo) }
    }

    func testRelativeCharts() throws {
        let chart = try Chart.parse("#BPM:100\n#RELATIVE:YES\n: 0 2 0 a\n- 4 8\n: 0 2 0 b\nE\n")
        XCTAssertEqual(chart.lines[1].notes[0].startBeat, 8)
    }

    func testLatinFallback() throws {
        let data = Data([0x23, 0x54, 0x49, 0x54, 0x4C, 0x45, 0x3A, 0xE9])  // "#TITLE:é" in Latin-1
        XCTAssertEqual(try Chart.text(from: data), "#TITLE:é")
    }
}

final class PitchTests: XCTestCase {
    func tone(_ f: Float, sampleRate: Float = 48_000, count: Int = 2048, amplitude: Float = 0.3, harmonics: Bool = true) -> [Float] {
        (0..<count).map { i in
            let t = Float(i) / sampleRate
            var s = sinf(2 * .pi * f * t)
            if harmonics { s += 0.5 * sinf(2 * .pi * 2 * f * t) + 0.3 * sinf(2 * .pi * 3 * f * t) }
            return amplitude * s
        }
    }

    func testFindsSungNotes() {
        let detector = PitchDetector(sampleRate: 48_000)
        for midi in stride(from: Float(40), through: 84, by: 1) {  // E2 to C6
            let f = PitchMath.frequency(fromMidi: midi)
            let result = detector.detect(tone(f))
            XCTAssertNotNil(result, "nothing found at MIDI \(midi)")
            XCTAssertEqual(result?.midi ?? 0, midi, accuracy: 0.1, "wrong note at MIDI \(midi)")
        }
    }

    func testWorksAt44k() {
        let detector = PitchDetector(sampleRate: 44_100)
        let result = detector.detect(tone(261.63, sampleRate: 44_100))
        XCTAssertEqual(result?.midi ?? 0, 60, accuracy: 0.1)
    }

    func testIgnoresSilenceAndNoise() {
        let detector = PitchDetector(sampleRate: 48_000)
        XCTAssertNil(detector.detect([Float](repeating: 0, count: 2048)))
        XCTAssertNil(detector.detect(tone(220, amplitude: 0.001)))
        var seed: UInt32 = 12345
        let noise = (0..<2048).map { _ -> Float in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(seed >> 8) / Float(1 << 24) - 0.5
        }
        XCTAssertNil(detector.detect(noise))
    }

    func testFold() {
        XCTAssertEqual(PitchMath.fold(48, toward: 60), 60)
        XCTAssertEqual(PitchMath.fold(73.5, toward: 60), 61.5)
        XCTAssertEqual(PitchMath.fold(59, toward: 60), 59)
        XCTAssertEqual(PitchMath.fold(35, toward: 60), 59)
        XCTAssertEqual(PitchMath.noteName(60), "C4")
        XCTAssertEqual(PitchMath.noteName(69), "A4")
    }

    func testSlicerHandlesOddChunks() {
        var slicer = WindowSlicer(windowSize: 2048, hop: 1024)
        var centres: [Double] = []
        var time = 100.0
        let sr = 48_000.0
        for size in [4800, 100, 4800, 3000, 1] {
            let chunk = [Float](repeating: 0, count: size)
            chunk.withUnsafeBufferPointer { buf in
                slicer.append(buf, time: time, sampleRate: sr) { window, centre in
                    XCTAssertEqual(window.count, 2048)
                    centres.append(centre)
                }
            }
            time += Double(size) / sr
        }
        XCTAssertEqual(centres.count, (4800 + 100 + 4800 + 3000 + 1 - 2048) / 1024 + 1)
        for (i, c) in centres.enumerated() {
            XCTAssertEqual(c, 100 + (Double(i) * 1024 + 1024) / sr, accuracy: 1e-6)
        }
    }
}

final class ScoringTests: XCTestCase {
    func chart() throws -> Chart {
        try Chart.parse("#BPM:60\n#GAP:1000\n: 0 4 0 one\n: 4 4 4 two\n- 8\n* 8 4 7 three\nF 12 4 0 free\nE\n")
    }

    /// Feeds readings every 20 ms across the song; `sing` gives the pitch at each chart beat.
    func play(_ keeper: inout ScoreKeeper, sing: (Double) -> Float?) {
        var t = 0.0
        while t < keeper.chart.lastNoteTime + 1 {
            keeper.add(time: t, midi: sing(keeper.chart.beat(at: t)))
            t += 0.02
        }
    }

    func melody(_ beat: Double) -> Float? {
        switch beat {
        case 0..<4: return 60
        case 4..<8: return 64
        case 8..<12: return 67
        default: return nil
        }
    }

    func testPerfectSinging() throws {
        var keeper = ScoreKeeper(chart: try chart())
        play(&keeper) { self.melody($0) }
        XCTAssertEqual(keeper.score, 10_000)
        XCTAssertEqual(keeper.accuracy(ofLine: 0), 1)
        XCTAssertTrue(keeper.segments.allSatisfy(\.hit))
        XCTAssertEqual(keeper.segments.count, 3)
    }

    func testAnyOctaveCounts() throws {
        var keeper = ScoreKeeper(chart: try chart(), difficulty: .hard)
        play(&keeper) { self.melody($0).map { $0 - 12 } }
        XCTAssertEqual(keeper.score, 10_000)
    }

    func testSilenceScoresNothing() throws {
        var keeper = ScoreKeeper(chart: try chart())
        play(&keeper) { _ in nil }
        XCTAssertEqual(keeper.score, 0)
        XCTAssertTrue(keeper.segments.isEmpty)
    }

    func testWrongNotesScoreNothing() throws {
        var keeper = ScoreKeeper(chart: try chart(), difficulty: .medium)
        play(&keeper) { self.melody($0).map { $0 + 5 } }
        XCTAssertEqual(keeper.score, 0)
        XCTAssertTrue(keeper.segments.allSatisfy { !$0.hit })
    }

    func testGoldenNotesCountDouble() throws {
        // Only the golden note (4 of 12 beats, worth 8 of 16 points) is sung.
        var keeper = ScoreKeeper(chart: try chart())
        play(&keeper) { $0 >= 8 && $0 < 12 ? 67 : nil }
        XCTAssertEqual(keeper.score, 5_000)
        XCTAssertEqual(keeper.accuracy(ofLine: 0), 0)
        XCTAssertEqual(keeper.accuracy(ofLine: 1), 1)
    }

    func testDifficultyTolerance() throws {
        var easy = ScoreKeeper(chart: try chart(), difficulty: .easy)
        var hard = ScoreKeeper(chart: try chart(), difficulty: .hard)
        play(&easy) { self.melody($0).map { $0 + 1.5 } }
        play(&hard) { self.melody($0).map { $0 + 1.5 } }
        XCTAssertEqual(easy.score, 10_000)
        XCTAssertEqual(hard.score, 0)
    }

    func testBuiltInSongsAreValid() throws {
        let songs = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Songs")
        let files = try FileManager.default.contentsOfDirectory(at: songs, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "txt" }
        XCTAssertGreaterThanOrEqual(files.count, 5)
        for file in files {
            let chart = try Chart.parse(try Chart.text(from: Data(contentsOf: file)))
            XCTAssertTrue(chart.isBuiltIn, file.lastPathComponent)
            XCTAssertGreaterThan(chart.lines.count, 3, file.lastPathComponent)
            XCTAssertGreaterThan(chart.firstNoteTime, 1.5, file.lastPathComponent)
            var last = Int.min
            for note in chart.allNotes {
                XCTAssertGreaterThanOrEqual(note.startBeat, last, "\(file.lastPathComponent): notes overlap")
                last = note.endBeat
                XCTAssertTrue((48...84).contains(note.pitch), file.lastPathComponent)
            }
            // A singer hitting every note of the synth's tune gets full marks.
            var keeper = ScoreKeeper(chart: chart, difficulty: .hard)
            var t = 0.0
            while t < chart.lastNoteTime + 1 {
                keeper.add(time: t, midi: keeper.noteIndex(at: t).map { Float(chart.allNotes[$0].pitch) })
                t += 0.02
            }
            XCTAssertEqual(keeper.score, 10_000, file.lastPathComponent)
        }
    }

    func testSynthPlaysTheTune() throws {
        let chart = try chart()
        let audio = GuideSynth.render(chart: chart, sampleRate: 44_100)
        XCTAssertEqual(audio.count, Int((chart.lastNoteTime + 2) * 44_100))
        XCTAssertLessThanOrEqual(audio.map(abs).max() ?? 9, 1)
        // The detector should hear each note the synth plays, mid-note.
        let detector = PitchDetector(sampleRate: 44_100)
        for note in chart.allNotes where note.kind != .freestyle {
            let mid = chart.time(ofBeat: Double(note.startBeat) + Double(note.length) / 2)
            let start = Int(mid * 44_100)
            let heard = detector.detect(Array(audio[start..<start + 2048]))
            XCTAssertEqual(heard?.midi ?? 0, Float(note.pitch), accuracy: 0.3)
        }
    }
}

final class MessageTests: XCTestCase {
    func testRoundTripThroughFramer() {
        let messages: [PhoneMessage] = [
            .hello(id: "abc", name: "Sam's \"phone\"\n"),
            .pitch(time: 12.5, midi: 60.25, level: 0.1),
            .pitch(time: 12.6, midi: nil, level: 0),
            .pong(id: 3, phoneTime: 99),
            .chart(text: "#TITLE:x\n: 0 4 0 la\nE\n"),
        ]
        var stream = Data()
        for m in messages { stream.append(Wire.encode(m)) }
        var framer = LineFramer()
        var decoded: [PhoneMessage] = []
        // Deliver in awkward 7-byte pieces.
        var i = 0
        while i < stream.count {
            let piece = stream.subdata(in: i..<min(i + 7, stream.count))
            for line in framer.append(piece) {
                if let m = Wire.decode(PhoneMessage.self, from: line) { decoded.append(m) }
            }
            i += 7
        }
        XCTAssertEqual(decoded, messages)
    }

    func testTVMessages() {
        let m = TVMessage.status(GameStatus(phase: .singing, song: "Song", score: 1234))
        var framer = LineFramer()
        let lines = framer.append(Wire.encode(m) + Wire.encode(TVMessage.ping(id: 1)))
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(Wire.decode(TVMessage.self, from: lines[0]), m)
        XCTAssertEqual(Wire.decode(TVMessage.self, from: lines[1]), .ping(id: 1))
    }

    func testClockSyncPrefersQuickRoundTrips() {
        var sync = ClockSync()
        XCTAssertFalse(sync.isReady)
        // Phone clock runs 1000 s ahead. A slow, lopsided round trip gives a poor estimate...
        sync.add(sent: 10, received: 10.4, phoneTime: 1010.35)
        // ...a quick one gives a good one.
        sync.add(sent: 11, received: 11.004, phoneTime: 1011.002)
        XCTAssertEqual(sync.offset, 1000, accuracy: 0.001)
        XCTAssertEqual(sync.tvTime(forPhoneTime: 1020), 20, accuracy: 0.001)
    }
}

final class LyricsTests: XCTestCase {
    static let lrc = """
    [ar:Somebody]
    [length:03:10]
    [00:10.00] First line of words
    [00:14.50]
    [00:20.00][01:00.00] Chorus
    [00:22,5] A supercalifragilistic one two three four five six seven eight nine ten eleven twelve
    [00:23.00] Next
    """

    func testParsesTimesAndSkipsTags() {
        let entries = SyncedLyrics.parse(Self.lrc)
        XCTAssertEqual(entries.map(\.time), [10, 14.5, 20, 22.5, 23, 60])
        XCTAssertEqual(entries[0].text, "First line of words")
        XCTAssertEqual(entries[1].text, "")
        XCTAssertEqual(entries[5].text, "Chorus")
    }

    func testBuildsASingAlongChart() throws {
        let chart = try XCTUnwrap(SyncedLyrics.chart(title: "T", artist: "A", lrc: Self.lrc))
        XCTAssertTrue(chart.isSingAlong)
        XCTAssertEqual(chart.lines.count, 5)
        XCTAssertEqual(chart.lines[0].text, "First line of words")
        // The first line stays up from its time stamp until the pause marked at 14.5 s...
        XCTAssertEqual(chart.time(ofBeat: Double(chart.lines[0].startBeat)), 10, accuracy: 0.001)
        XCTAssertEqual(chart.time(ofBeat: Double(chart.lines[0].endBeat)), 14.5, accuracy: 0.001)
        // ...and 1.7 s of singing (four words' worth) earns it full marks.
        XCTAssertEqual(chart.lines[0].quota, 17)
        // A line runs up to the next line's time stamp.
        XCTAssertEqual(chart.time(ofBeat: Double(chart.lines[1].endBeat)), 22.5, accuracy: 0.001)
        // A crowded half-second line can't ask for more singing than it has room for.
        XCTAssertEqual(chart.lines[2].notes[0].length, 5)
        XCTAssertEqual(chart.lines[2].quota, 5)
        // Before a long break, and at the end, a line doesn't linger for ever.
        XCTAssertEqual(chart.time(ofBeat: Double(chart.lines[3].endBeat)), 31, accuracy: 0.001)
        XCTAssertEqual(chart.time(ofBeat: Double(chart.lines[4].endBeat)), 68, accuracy: 0.001)
        var last = Int.min
        for note in chart.allNotes {
            XCTAssertGreaterThanOrEqual(note.startBeat, last)
            XCTAssertGreaterThan(note.length, 0)
            XCTAssertEqual(note.kind, .rap)
            last = note.endBeat
        }
        XCTAssertNil(SyncedLyrics.chart(title: "T", artist: "A", lrc: "no time stamps here"))
    }

    func testSingAlongScoresAnySinging() throws {
        let chart = try XCTUnwrap(SyncedLyrics.chart(title: "T", artist: "A", lrc: Self.lrc))
        var singer = ScoreKeeper(chart: chart, difficulty: .hard)
        var brisk = ScoreKeeper(chart: chart, difficulty: .hard)
        var half = ScoreKeeper(chart: chart, difficulty: .hard)
        var quiet = ScoreKeeper(chart: chart, difficulty: .hard)
        var t = 0.0
        while t < chart.lastNoteTime + 1 {
            let line = chart.lines.first { chart.time(ofBeat: Double($0.startBeat)) <= t && t < chart.time(ofBeat: Double($0.endBeat)) }
            let into = line.map { t - chart.time(ofBeat: Double($0.startBeat)) } ?? 0
            singer.add(time: t, midi: 52 + Float(Int(t) % 9))
            // Sings each line's words at a natural pace, then stops until the next line.
            brisk.add(time: t, midi: line.map { into < Double($0.quota ?? 0) / 10 + 0.05 ? 60 : nil } ?? nil)
            half.add(time: t, midi: line.map { into < Double($0.quota ?? 0) / 20 ? 60 : nil } ?? nil)
            quiet.add(time: t, midi: nil)
            t += 0.02
        }
        XCTAssertEqual(singer.score, 10_000)
        XCTAssertEqual(brisk.score, 10_000)
        XCTAssertEqual(Double(half.score), 5_000, accuracy: 700)
        XCTAssertEqual(quiet.score, 0)
        XCTAssertEqual(brisk.accuracy(ofLine: 0), 1)
        // The trace follows the voice rather than sitting on one row.
        XCTAssertGreaterThan(Set(singer.segments.map(\.midi)).count, 3)
    }

    func testMatching() throws {
        XCTAssertEqual(Chart.matchKey("Don't Stop Me Now (Remastered 2011)"), "dontstopmenow")
        XCTAssertEqual(Chart.matchKey("Song Title - Single Version [Live]"), "songtitle")
        let chart = Chart(title: "Don't Stop Me Now", artist: "Queen", bpm: 100, gap: 0, lines: [])
        XCTAssertTrue(chart.matches(title: "Don’t Stop Me Now - Remastered", artist: "QUEEN"))
        XCTAssertFalse(chart.matches(title: "Don't Stop Me Now", artist: "Someone Else"))
    }
}

final class VersusTests: XCTestCase {
    func chart() throws -> Chart {
        try Chart.parse("#BPM:60\n: 0 4 0 a\n- 4\n: 4 4 2 b\n- 8\n: 8 4 4 c\n- 12\n* 12 4 5 d\nE\n")
    }

    func testTurns() {
        XCTAssertNil(GameMode.together.turn(forLine: 3, singers: 2))
        XCTAssertNil(GameMode.versus.turn(forLine: 3, singers: 1))
        XCTAssertEqual((0..<5).map { GameMode.versus.turn(forLine: $0, singers: 3) }, [0, 1, 2, 0, 1])
        XCTAssertEqual(GameMode.versus.lines(forSinger: 1, of: 2, lineCount: 5), [1, 3])
        XCTAssertNil(GameMode.together.lines(forSinger: 0, of: 2, lineCount: 5))
    }

    func testOnlyYourOwnLinesScore() throws {
        let chart = try chart()
        let melody: [Float] = [60, 62, 64, 65]
        var first = ScoreKeeper(chart: chart, lines: GameMode.versus.lines(forSinger: 0, of: 2, lineCount: 4))
        var second = ScoreKeeper(chart: chart, lines: GameMode.versus.lines(forSinger: 1, of: 2, lineCount: 4))
        var lazy = ScoreKeeper(chart: chart, lines: [0, 2])
        var t = 0.0
        while t < chart.lastNoteTime {
            let line = min(3, Int(chart.beat(at: t)) / 4)
            // Both sing everything perfectly; the lazy one only sings the other singer's lines.
            first.add(time: t, midi: melody[line])
            second.add(time: t, midi: melody[line])
            lazy.add(time: t, midi: line % 2 == 1 ? melody[line] : nil)
            t += 0.02
        }
        XCTAssertEqual(first.score, 10_000)
        XCTAssertEqual(second.score, 10_000)
        XCTAssertEqual(lazy.score, 0)
        XCTAssertTrue(lazy.segments.isEmpty)
        XCTAssertEqual(Set(first.segments.map(\.noteIndex)), [0, 2])
        XCTAssertEqual(first.accuracy(ofLine: 0), 1)
        XCTAssertNil(first.accuracy(ofLine: 1))
        XCTAssertEqual(second.accuracy(ofLine: 3), 1)
    }

    func testOlderStatusMessagesStillDecode() {
        let old = Data(#"{"status":{"_0":{"phase":"singing","song":"S","score":5}}}"#.utf8)
        XCTAssertEqual(Wire.decode(TVMessage.self, from: old), .status(GameStatus(phase: .singing, song: "S", score: 5)))
    }
}

final class TeachTests: XCTestCase {
    static let lrc = """
    [00:05.00] One two three
    [00:09.00] Four five six
    [00:13.00] Seven eight
    [00:17.00] Nine ten
    """

    /// Two notes at the start of each of the given lines: 0.6 s of C, then 0.6 s of E.
    private func singing(_ chart: Chart, lines: [Int]) -> [(time: TimeInterval, midi: Float)] {
        var samples: [(time: TimeInterval, midi: Float)] = []
        for index in lines {
            let start = chart.time(ofBeat: Double(chart.lines[index].startBeat)) + 0.1
            for i in 0..<60 {
                samples.append((start + Double(i) * 0.02, i < 30 ? 60 : 64))
            }
        }
        return samples
    }

    func testTurnsSingingIntoNotes() throws {
        let lyrics = try XCTUnwrap(SyncedLyrics.chart(title: "T", artist: "A", lrc: Self.lrc))
        let samples = singing(lyrics, lines: [0, 1, 3])
        let chart = try XCTUnwrap(TuneTeacher.chart(from: lyrics, samples: samples, teacher: "Alex"))

        XCTAssertFalse(chart.isSingAlong)
        XCTAssertEqual(chart.taughtBy, "Alex")
        XCTAssertEqual(chart.key, lyrics.key)
        XCTAssertEqual(chart.lines.count, 4)
        XCTAssertEqual(chart.lines[0].notes.map(\.pitch), [60, 64])
        XCTAssertEqual(chart.lines[0].text, "One two three")
        XCTAssertEqual(chart.time(ofBeat: Double(chart.lines[0].startBeat)), 5.1, accuracy: 0.06)
        XCTAssertEqual(chart.time(ofBeat: Double(chart.lines[0].endBeat)), 6.3, accuracy: 0.06)
        // The line nobody sang keeps its words but isn't marked.
        XCTAssertEqual(chart.lines[2].notes.map(\.kind), [.freestyle])
        XCTAssertEqual(chart.lines[2].text, "Seven eight")

        // Singing it the same way again scores well; singing other notes doesn't.
        var same = ScoreKeeper(chart: chart, difficulty: .medium)
        var other = ScoreKeeper(chart: chart, difficulty: .medium)
        for sample in samples {
            same.add(time: sample.time, midi: sample.midi)
            other.add(time: sample.time, midi: sample.midi + 3)
        }
        XCTAssertGreaterThan(same.score, 8000)
        XCTAssertLessThan(other.score, 1000)
    }

    func testTaughtChartSurvivesBeingWrittenOut() throws {
        let lyrics = try XCTUnwrap(SyncedLyrics.chart(title: "My Song", artist: "Some Band", lrc: Self.lrc))
        let chart = try XCTUnwrap(TuneTeacher.chart(from: lyrics, samples: singing(lyrics, lines: [0, 1, 2, 3]), teacher: "Sam"))
        let read = try Chart.parse(chart.ultraStarText)
        XCTAssertEqual(read.title, "My Song")
        XCTAssertEqual(read.artist, "Some Band")
        XCTAssertEqual(read.bpm, chart.bpm)
        XCTAssertEqual(read.lines, chart.lines)
        XCTAssertEqual(read.taughtBy, "Sam")
        XCTAssertTrue(read.matches(title: "My Song (Remastered)", artist: "Some Band"))
    }

    func testNeedsEnoughSinging() throws {
        let lyrics = try XCTUnwrap(SyncedLyrics.chart(title: "T", artist: "A", lrc: Self.lrc))
        XCTAssertNil(TuneTeacher.chart(from: lyrics, samples: singing(lyrics, lines: [1]), teacher: "Alex"))
        XCTAssertNil(TuneTeacher.chart(from: lyrics, samples: [], teacher: "Alex"))
    }

    func testLibraryMessagesRoundTrip() {
        let asked = PhoneMessage.library(ids: ["a1", "b2"])
        XCTAssertEqual(Wire.decode(PhoneMessage.self, from: Wire.encode(asked).dropLast()), asked)
        let voice = PhoneMessage.voice(rate: 16_000, pcm: Data([1, 2, 3, 254]))
        XCTAssertEqual(Wire.decode(PhoneMessage.self, from: Wire.encode(voice).dropLast()), voice)
        let wanted = TVMessage.wanted(ids: ["b2"])
        XCTAssertEqual(Wire.decode(TVMessage.self, from: Wire.encode(wanted).dropLast()), wanted)
        let chart = TVMessage.chart(text: "#TITLE:T\n")
        XCTAssertEqual(Wire.decode(TVMessage.self, from: Wire.encode(chart).dropLast()), chart)
    }
}

final class AlignTests: XCTestCase {
    static let words = ["Do not cry snowman", "Not in front of me", "Who will catch your tears", "If you can not catch me",
                        "I want you to know", "That I am never leaving", "Do not cry snowman", "Do not leave me this way",
                        "A puddle of water", "Can not hold me close"]

    /// A chart with a line every four seconds from 10 s, each line two notes.
    private func chart() throws -> Chart {
        var text = "#TITLE:Song\n#ARTIST:Band\n#BPM:150\n#GAP:10000\n"
        for (i, line) in Self.words.enumerated() {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            if i > 0 { text += "- \(i * 40)\n" }
            text += ": \(i * 40) 8 0 \(parts[0])\n: \(i * 40 + 10) 8 2  \(parts[1])\n"
        }
        return try Chart.parse(text + "E\n")
    }

    private func lyrics(shift: Double, joined: Bool = false) -> [SyncedLyrics.Entry] {
        var entries: [SyncedLyrics.Entry] = []
        var i = 0
        while i < Self.words.count {
            // Lyrics often put two of the chart's lines on one line, and are a little loose.
            let wobble = Double(i % 3) * 0.1 - 0.1
            if joined, i % 4 == 0, i + 1 < Self.words.count {
                entries.append(.init(time: 10 + Double(i) * 4 + shift + wobble, text: Self.words[i] + ", " + Self.words[i + 1]))
                i += 2
            } else {
                entries.append(.init(time: 10 + Double(i) * 4 + shift + wobble, text: Self.words[i] + "!"))
                i += 1
            }
        }
        return entries
    }

    func testFindsHowFarOutAChartIs() throws {
        let chart = try chart()
        XCTAssertEqual(try XCTUnwrap(ChartAligner.offset(of: chart, against: lyrics(shift: 5.7))), 5.7, accuracy: 0.15)
        XCTAssertEqual(try XCTUnwrap(ChartAligner.offset(of: chart, against: lyrics(shift: -2.3, joined: true))), -2.3, accuracy: 0.15)
        XCTAssertEqual(try XCTUnwrap(ChartAligner.offset(of: chart, against: lyrics(shift: 0))), 0, accuracy: 0.15)
    }

    func testGivesNoAnswerForOtherWords() throws {
        let other = (0..<10).map { SyncedLyrics.Entry(time: 12 + Double($0) * 4, text: "Completely different words \($0)") }
        XCTAssertNil(ChartAligner.offset(of: try chart(), against: other))
        XCTAssertNil(ChartAligner.offset(of: try chart(), against: []))
    }
}
