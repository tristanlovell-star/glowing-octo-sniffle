import SwiftUI

struct ResultsView: View {
    @EnvironmentObject var model: AppModel
    let results: Results
    @State private var choosingTune = false

    var body: some View {
        VStack(spacing: 36) {
            VStack(spacing: 6) {
                Text(results.chart.title)
                    .font(.system(size: 60, weight: .heavy, design: .rounded))
                Text(results.chart.artist)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            if results.players.isEmpty {
                Text("Nobody was singing. Open Pitch Party on an iPhone to join in.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 18) {
                    ForEach(Array(results.players.enumerated()), id: \.element.id) { index, result in
                        ResultRow(result: result, winner: index == 0 && results.players.count > 1)
                    }
                }
                .frame(width: 1100)
            }
            if let kept = results.kept {
                Label(kept == "everyone" ? "Tune saved. This song now has note bars."
                                         : "\(kept)'s tune is saved. This song now has note bars.",
                      systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(PlayerStyle.gold)
            }
            HStack(spacing: 40) {
                if !results.tunes.isEmpty {
                    Button {
                        if results.tunes.count == 1 { model.keep(results.tunes[0]) } else { choosingTune = true }
                    } label: {
                        Label("Keep this tune", systemImage: "music.quarternote.3")
                    }
                }
                Button {
                    model.sing(results.chart, source: results.source)
                } label: {
                    Label("Sing it again", systemImage: "arrow.counterclockwise")
                }
                if wrongSongPossible {
                    Button {
                        model.chooseVersion(for: results.chart)
                    } label: {
                        Label("Wrong song?", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                Button {
                    model.backToLobby()
                } label: {
                    Label("Pick another song", systemImage: "music.note.list")
                }
            }
            .padding(.top, 10)
        }
        .onExitCommand { model.backToLobby() }
        .confirmationDialog("Whose singing should be the tune?", isPresented: $choosingTune, titleVisibility: .visible) {
            ForEach(results.tunes) { tune in
                Button(tune.name) { model.keep(tune) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their notes become the bars to aim for whenever this song is sung. Pick whoever sang it best.")
        }
    }
}

extension ResultsView {
    /// A note chart sung with Apple Music can end up paired with the wrong recording.
    var wrongSongPossible: Bool {
        guard !results.chart.isBuiltIn, !results.chart.isSingAlong else { return false }
        switch results.source {
        case .appleMusic, .track: return true
        case .synth, .demo: return false
        }
    }
}

private struct ResultRow: View {
    let result: PlayerResult
    let winner: Bool

    var body: some View {
        let color = PlayerStyle.color(result.player.slot)
        HStack(spacing: 24) {
            Image(systemName: winner ? "crown.fill" : "mic.fill")
                .font(.title2)
                .foregroundStyle(winner ? PlayerStyle.gold : .white)
                .frame(width: 70, height: 70)
                .background(color, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(result.player.name)
                        .font(.title3.bold())
                    Text(ScoreKeeper.title(forScore: result.score))
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(color)
                            .frame(width: max(14, geo.size.width * CGFloat(result.score) / CGFloat(ScoreKeeper.maxScore)))
                    }
                }
                .frame(height: 14)
            }
            Text("\(result.score)")
                .font(.system(size: 54, weight: .heavy, design: .rounded).monospacedDigit())
                .frame(width: 220, alignment: .trailing)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
    }
}
