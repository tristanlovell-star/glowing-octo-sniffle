import SwiftUI

struct SingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var server: PhoneServer
    @ObservedObject var session: GameSession
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            switch session.phase {
            case .loading:
                VStack(spacing: 24) {
                    ProgressView()
                    Text(loadingText)
                        .font(.title3)
                }
                .focusable()
            case let .failed(message):
                FailedView(session: session, message: message)
            case .playing, .paused, .finished:
                stage
            }
        }
        .onExitCommand { quit() }
    }

    private var loadingText: String {
        switch session.source {
        case .appleMusic: return "Finding “\(session.chart.title)” on Apple Music…"
        case .track: return "Starting “\(session.chart.title)”…"
        case .synth, .demo: return "Warming up the band…"
        }
    }

    private func quit() {
        // Leaving part-way still shows the scores, if anyone had started singing.
        if session.phase == .playing || session.phase == .paused, session.now > session.chart.firstNoteTime + 5 {
            session.finish()
        } else {
            model.backToLobby()
        }
    }

    private var stage: some View {
        TimelineView(.animation(paused: session.phase != .playing)) { _ in
            let now = session.now
            let lineIndex = session.chart.lineIndex(at: now)
            VStack(spacing: 0) {
                header(now: now)
                Canvas { context, size in
                    Highway(session: session, players: server.players, now: now, lineIndex: lineIndex)
                        .draw(in: &context, size: size)
                }
                // A dark panel keeps the bars clear of the moving background.
                .background(.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 28))
                .padding(.vertical, 20)
                LyricsView(chart: session.chart, now: now, lineIndex: lineIndex,
                           turn: turnPlayer(forLine: lineIndex),
                           nextTurn: turnPlayer(forLine: lineIndex.map { $0 + 1 }))
                    .frame(height: 290)
                    .shadow(color: .black.opacity(0.9), radius: 6)
                ScoreBar(session: session, players: server.players, now: now, lineIndex: lineIndex)
            }
        }
        .overlay {
            if session.phase == .paused {
                Label("Paused", systemImage: "pause.fill")
                    .font(.system(size: 60, weight: .heavy, design: .rounded))
                    .padding(40)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 30))
            }
        }
        .focusable()
        .focused($focused)
        .onAppear { focused = true }
        .onPlayPauseCommand { session.togglePause() }
        .onMoveCommand { direction in
            switch direction {
            case .left: session.nudge(by: -0.05)
            case .right: session.nudge(by: 0.05)
            case .down: session.nudge(by: -0.5)
            case .up: session.nudge(by: 0.5)
            default: break
            }
        }
    }

    /// The singer whose line it is, when they're taking turns.
    private func turnPlayer(forLine line: Int?) -> Player? {
        guard let line, session.chart.lines.indices.contains(line),
              let id = session.turnPlayerID(forLine: line) else { return nil }
        return server.players.first { $0.id == id }
    }

    private func header(now: TimeInterval) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.chart.title)
                    .font(.title3.bold())
                    .lineLimit(1)
                Text(session.nowPlaying ?? session.chart.artist)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                ProgressView(value: min(1, max(0, now / max(1, session.endTime))))
                    .frame(width: 300)
                Text(syncText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var syncText: String {
        if session.offset == 0 {
            if session.chart.headers["TIMING"] == "LOOSE" {
                return "These lyrics were timed for another version, so may drift  ◀ ▶ ▲ ▼"
            }
            if session.chart.isSingAlong { return "Sing-along: points for singing in time with the words  ◀ ▶" }
            if session.takingTurns { return "Versus: sing when your name is up  ◀ ▶" }
        }
        if session.autoAligned { return "Lined up with this recording automatically  ◀ ▶ fine tune" }
        let ms = Int((session.offset * 1000).rounded())
        if ms == 0 { return "◀ ▶ move the lyrics if they're out of time" }
        let amount = abs(ms) >= 1000 ? String(format: "%.2f s", Double(abs(ms)) / 1000) : "\(abs(ms)) ms"
        return "Lyrics \(amount) \(ms > 0 ? "later" : "earlier")  ◀ ▶ fine  ▲ ▼ half a second"
    }
}

private struct FailedView: View {
    @EnvironmentObject var model: AppModel
    let session: GameSession
    let message: String

    var body: some View {
        VStack(spacing: 30) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 70))
                .foregroundStyle(PlayerStyle.gold)
            Text(message)
                .font(.title3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 1100)
            HStack(spacing: 40) {
                if session.source != .synth, !session.chart.isSingAlong {
                    Button("Use the guide melody instead") { model.sing(session.chart, source: .synth) }
                }
                Button("Back to songs") { model.backToLobby() }
            }
        }
    }
}

/// The note bars for the line being sung, with each singer's voice drawn over them.
private struct Highway {
    let session: GameSession
    let players: [Player]
    let now: TimeInterval
    let lineIndex: Int?

    func draw(in context: inout GraphicsContext, size: CGSize) {
        guard let lineIndex else { return }
        let chart = session.chart
        let line = chart.lines[lineIndex]
        let t0 = chart.time(ofBeat: Double(line.startBeat))
        let t1 = max(t0 + 0.5, chart.time(ofBeat: Double(line.endBeat)))
        let margin = size.width * 0.06
        func x(_ t: TimeInterval) -> CGFloat {
            margin + CGFloat((t - t0) / (t1 - t0)) * (size.width - 2 * margin)
        }

        // Fit the line's notes on screen with room to miss above and below.
        let pitches = line.notes.map(\.pitch)
        var low = Float(pitches.min() ?? 60) - 3
        var high = Float(pitches.max() ?? 60) + 3
        if high - low < 14 {
            let extra = (14 - (high - low)) / 2
            low -= extra
            high += extra
        }
        let row = size.height / CGFloat(high - low)
        func y(_ midi: Float) -> CGFloat {
            size.height - CGFloat(min(high, max(low, midi)) - low) * row
        }
        let barHeight = min(row * 0.95, 46)

        // Faint guide lines.
        var guides = Path()
        var p = low.rounded(.up)
        while p <= high {
            if Int(p) % 2 == 0 {
                guides.move(to: CGPoint(x: 0, y: y(p)))
                guides.addLine(to: CGPoint(x: size.width, y: y(p)))
            }
            p += 1
        }
        context.stroke(guides, with: .color(.white.opacity(0.05)), lineWidth: 1)

        // The notes to sing. A sing-along has no melody, so its words are just
        // marked along the bottom and the voices are free to roam above.
        if chart.isSingAlong {
            // A bar for the line's time on screen, filling as it goes.
            let track = CGRect(x: x(t0), y: size.height - 16, width: x(t1) - x(t0), height: 10)
            context.fill(Path(roundedRect: track, cornerRadius: 5), with: .color(.white.opacity(0.2)))
            let done = min(track.width, max(0, x(now) - x(t0)))
            if done > 0 {
                let filled = CGRect(x: track.minX, y: track.minY, width: max(10, done), height: 10)
                context.fill(Path(roundedRect: filled, cornerRadius: 5), with: .color(.white.opacity(0.7)))
            }
        }
        for note in line.notes where !chart.isSingAlong {
            let start = x(chart.time(ofBeat: Double(note.startBeat)))
            let end = x(chart.time(ofBeat: Double(note.endBeat)))
            let rect = CGRect(x: start, y: y(Float(note.pitch)) - barHeight / 2, width: max(6, end - start - 3), height: barHeight)
            let shape = Path(roundedRect: rect, cornerRadius: barHeight / 2)
            switch note.kind {
            case .golden:
                context.fill(shape, with: .color(PlayerStyle.gold.opacity(0.30)))
                context.stroke(shape, with: .color(PlayerStyle.gold), lineWidth: 3)
            case .freestyle, .rap:
                context.stroke(shape, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            case .normal:
                context.fill(shape, with: .color(.white.opacity(0.14)))
                context.stroke(shape, with: .color(.white.opacity(0.45)), lineWidth: 2)
            }
        }

        // What each singer sang. Singers share each bar's height so everyone stays visible.
        let turn = session.turnPlayerID(forLine: lineIndex)
        let singers = players.filter { session.keepers[$0.id] != nil && (turn == nil || $0.id == turn) }
        let firstNote = session.lineStarts[lineIndex]
        let band = barHeight / CGFloat(max(1, singers.count))
        for (index, player) in singers.enumerated() {
            guard let keeper = session.keepers[player.id] else { continue }
            let color = PlayerStyle.color(player.slot)
            for segment in keeper.segments.reversed() {
                if segment.noteIndex < firstNote { break }
                let start = x(segment.start)
                let width = max(6, x(segment.end) - start)
                let top = y(segment.midi) - barHeight / 2 + band * CGFloat(index)
                let rect = CGRect(x: start, y: top + 1, width: width, height: max(4, band - 2))
                let shape = Path(roundedRect: rect, cornerRadius: band / 2)
                context.fill(shape, with: .color(color.opacity(segment.hit ? 1 : 0.4)))
            }
        }

        // The playhead, sliding in from the left before the line starts.
        let head = max(margin * 0.3, min(size.width - margin * 0.3, x(now)))
        var playhead = Path()
        playhead.move(to: CGPoint(x: head, y: 0))
        playhead.addLine(to: CGPoint(x: head, y: size.height))
        context.stroke(playhead, with: .color(.white.opacity(0.8)), lineWidth: 3)

        // A dot on the playhead showing each singer's note right now.
        let host = hostNow()
        let aim = Float((line.notes.first { chart.time(ofBeat: Double($0.endBeat)) > now } ?? line.notes[line.notes.count - 1]).pitch)
        for player in singers {
            guard let live = session.live[player.id], host - live.at < 0.25 else { continue }
            let centre = CGPoint(x: head, y: y(PitchMath.fold(live.midi, toward: aim)))
            let dot = Path(ellipseIn: CGRect(x: centre.x - 13, y: centre.y - 13, width: 26, height: 26))
            context.fill(dot, with: .color(PlayerStyle.color(player.slot)))
            context.stroke(dot, with: .color(.white), lineWidth: 3)
        }
    }
}

/// The line being sung, lighting up syllable by syllable, with the next line underneath.
private struct LyricsView: View {
    let chart: Chart
    let now: TimeInterval
    let lineIndex: Int?
    /// Whose line this is, and whose is next, when singers take turns.
    var turn: Player?
    var nextTurn: Player?

    var body: some View {
        VStack(spacing: 14) {
            if let lineIndex {
                let line = chart.lines[lineIndex]
                let wait = chart.time(ofBeat: Double(line.startBeat)) - now
                if let turn {
                    Label(turn.name, systemImage: "mic.fill")
                        .font(.title3.bold())
                        .padding(.horizontal, 22)
                        .padding(.vertical, 6)
                        .background(PlayerStyle.color(turn.slot), in: Capsule())
                }
                if wait > 3 {
                    // A long gap in the singing: count down to the next line.
                    Text(String(repeating: "● ", count: min(5, Int(wait.rounded(.up)) - 2)))
                        .font(.title2)
                        .foregroundStyle(PlayerStyle.gold)
                }
                current(line)
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                if chart.lines.indices.contains(lineIndex + 1) {
                    Text((nextTurn.map { "\($0.name):  " } ?? "") + chart.lines[lineIndex + 1].text)
                        .font(.system(size: 38, weight: .medium, design: .rounded))
                        .foregroundStyle((nextTurn.map { PlayerStyle.color($0.slot) } ?? .white).opacity(nextTurn == nil ? 0.4 : 0.6))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func current(_ line: Line) -> Text {
        let beat = chart.beat(at: now)
        var text = AttributedString()
        for (i, note) in line.notes.enumerated() {
            var syllable = AttributedString(i == 0 ? String(note.text.drop(while: { $0 == " " })) : note.text)
            let sung = Double(note.startBeat) <= beat
            let lit: Color = note.kind == .golden ? PlayerStyle.gold : (turn.map { PlayerStyle.color($0.slot) } ?? .white)
            syllable.foregroundColor = sung ? lit : .white.opacity(0.55)
            text.append(syllable)
        }
        return Text(text)
    }
}

/// Everyone's running score, and how they did on the line just finished.
private struct ScoreBar: View {
    let session: GameSession
    let players: [Player]
    let now: TimeInterval
    let lineIndex: Int?

    var body: some View {
        HStack(spacing: 30) {
            ForEach(players) { player in
                let color = PlayerStyle.color(player.slot)
                HStack(spacing: 16) {
                    Image(systemName: player.connected ? "mic.fill" : "wifi.slash")
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(color, in: Circle())
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.name)
                            .font(.callout)
                            .lineLimit(1)
                        Text(rating(for: player) ?? " ")
                            .font(.caption.bold())
                            .foregroundStyle(color)
                    }
                    Spacer(minLength: 10)
                    Text("\(session.score(for: player.id))")
                        .font(.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit())
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .frame(maxWidth: 420)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 22))
                .overlay {
                    if session.turnPlayerID(forLine: lineIndex) == player.id {
                        RoundedRectangle(cornerRadius: 22).stroke(color, lineWidth: 4)
                    }
                }
                .opacity(session.takingTurns && session.turnPlayerID(forLine: lineIndex) != player.id ? 0.6 : 1)
            }
            if players.isEmpty {
                Label("Open Pitch Party on an iPhone to sing along", systemImage: "iphone.radiowaves.left.and.right")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 24)
            }
        }
    }

    /// "Perfect!", "Great"… for a couple of seconds after each line ends.
    private func rating(for player: Player) -> String? {
        let chart = session.chart
        let finished = (lineIndex ?? chart.lines.count) - 1
        guard finished >= 0 else { return nil }
        let ended = chart.time(ofBeat: Double(chart.lines[finished].endBeat))
        guard now >= ended, now - ended < 2.2,
              let accuracy = session.keepers[player.id]?.accuracy(ofLine: finished) else { return nil }
        return ScoreKeeper.rating(forAccuracy: accuracy)
    }
}
