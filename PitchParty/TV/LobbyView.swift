import MusicKit
import SwiftUI

struct LobbyView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var server: PhoneServer
    @EnvironmentObject var library: SongLibrary
    @State private var choosing: SongEntry?
    @StateObject private var popular = PopularSongs()
    @FocusState private var focus: String?

    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pitch Party")
                        .font(.system(size: 76, weight: .heavy, design: .rounded))
                    Text("Sing the notes. Score the points.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                PlayersPanel()
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        let all = GameMode.allCases
                        model.mode = all[(all.firstIndex(of: model.mode)! + 1) % all.count]
                    } label: {
                        Label("Mode: \(model.mode.label)", systemImage: model.mode == .versus ? "person.2.fill" : "person.3.fill")
                    }
                    Text(model.mode.blurb)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    let all = Difficulty.allCases
                    model.difficulty = all[(all.firstIndex(of: model.difficulty)! + 1) % all.count]
                } label: {
                    Label("Difficulty: \(model.difficulty.label)", systemImage: "dial.medium")
                }
                GuestCard(relay: server.relay)
                Spacer(minLength: 0)
            }
            .frame(width: 620, alignment: .leading)

            VStack(alignment: .leading, spacing: 16) {
                Text("Songs")
                    .font(.title2.bold())
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        Button {
                            model.chooseFromAppleMusic()
                        } label: {
                            HStack(spacing: 20) {
                                Image(systemName: "magnifyingglass")
                                    .font(.title3)
                                    .foregroundStyle(PlayerStyle.gold)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Choose from Apple Music")
                                        .font(.headline)
                                    Text("Search, top songs and your playlists")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .focused($focus, equals: "music")
                        let favourites = Self.favourites(in: library.imported)
                        if !favourites.isEmpty {
                            SectionTitle("Sung most here")
                            ForEach(favourites) { song in
                                SongRow(song: song, badge: "Apple Music") { choosing = song }
                            }
                        }
                        let trending = popular.names.compactMap { library.entry(named: $0) }.prefix(25)
                        if !trending.isEmpty {
                            SectionTitle("Popular on Apple Music now")
                            ForEach(Array(trending)) { song in
                                SongRow(song: song, badge: "Apple Music") { choosing = song }
                            }
                        }
                        SectionTitle("Built in")
                        ForEach(library.builtIn) { song in
                            SongRow(song: song, badge: nil) { model.sing(song.chart, source: .synth) }
                        }
                        if !library.imported.isEmpty {
                            SectionTitle("All note charts (\(library.imported.count))")
                            ForEach(library.imported) { song in
                                SongRow(song: song, badge: "Apple Music") { choosing = song }
                            }
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.vertical, 20)
                }
            }
        }
        .padding(.top, 20)
        // Start on the song list, not the difficulty button.
        .defaultFocus($focus, "music")
        .task { await popular.load() }
        .confirmationDialog(choosing?.chart.title ?? "", isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }), titleVisibility: .visible) {
            if let song = choosing {
                Button("Sing with Apple Music") { model.sing(song.chart, source: .appleMusic) }
                Button("Wrong song playing? Choose the recording") { model.chooseVersion(for: song.chart) }
                Button("Sing with the guide melody") { model.sing(song.chart, source: .synth) }
                Button("Cancel", role: .cancel) {}
            }
        } message: {
            Text("Apple Music plays the real song. The guide melody plays just the tune, and needs no subscription.")
        }
    }
}

extension LobbyView {
    /// The charts sung most often on this Apple TV, most sung first.
    static func favourites(in songs: [SongEntry]) -> [SongEntry] {
        let counts = PlayCount.all()
        guard !counts.isEmpty else { return [] }
        return Array(songs.filter { (counts[$0.chart.key] ?? 0) > 0 }
            .sorted { (counts[$0.chart.key] ?? 0) > (counts[$1.chart.key] ?? 0) }
            .prefix(10))
    }
}

/// The songs most played on Apple Music at the moment, as names to match charts against.
final class PopularSongs: ObservableObject {
    @Published private(set) var names: [String] = []
    private var loaded = false

    @MainActor
    func load() async {
        // Only if Apple Music is already allowed: the lobby shouldn't be what asks.
        guard !loaded, MusicAuthorization.currentStatus == .authorized else { return }
        loaded = true
        var request = MusicCatalogChartsRequest(kinds: [.mostPlayed], types: [Song.self])
        request.limit = 50
        guard var page = try? await request.response().songCharts.first?.items else {
            loaded = false
            return
        }
        var songs = Array(page)
        while songs.count < 200, page.hasNextBatch, let next = try? await page.nextBatch() {
            songs += next
            page = next
        }
        var seen = Set<String>()
        names = songs.map { SongLibrary.nameKey(title: $0.title, artist: $0.artistName) }.filter { seen.insert($0).inserted }
    }
}

/// How friends without the app join in: a code to scan that opens a microphone page in their browser.
private struct GuestCard: View {
    @ObservedObject var relay: GuestRelay

    var body: some View {
        HStack(spacing: 20) {
            QRCode(text: relay.joinAddress)
                .frame(width: 150, height: 150)
            VStack(alignment: .leading, spacing: 6) {
                Text("Guests: no app needed")
                    .font(.headline)
                Text("Scan this with a phone's camera to sing along from a web page.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(relay.connected ? "Code \(relay.room)" : "Connecting to the guest service…")
                    .font(.caption.bold())
                    .foregroundStyle(relay.connected ? PlayerStyle.gold : .secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            .padding(.top, 10)
    }
}

private struct SongRow: View {
    let song: SongEntry
    let badge: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 20) {
                Image(systemName: "music.mic")
                    .font(.title3)
                    .foregroundStyle(PlayerStyle.gold)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.chart.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(song.chart.artist)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(Self.format(song.length))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Who has joined, with a live meter so each singer can check their mic.
struct PlayersPanel: View {
    @EnvironmentObject var server: PhoneServer

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Singers")
                .font(.title2.bold())
            if server.players.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Open Pitch Party on an iPhone", systemImage: "iphone.radiowaves.left.and.right")
                        .font(.headline)
                    Text("Each phone on this Wi-Fi network becomes a microphone. Up to four can join.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
            } else {
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    VStack(spacing: 12) {
                        ForEach(server.players) { player in
                            PlayerChip(player: player, live: server.live[player.id])
                        }
                    }
                }
            }
        }
    }
}

private struct PlayerChip: View {
    let player: Player
    let live: PhoneServer.Live?

    var body: some View {
        let fresh = live.map { hostNow() - $0.at < 0.5 } ?? false
        let level = fresh ? CGFloat(min(1, (live?.level ?? 0) * 6)) : 0
        HStack(spacing: 16) {
            Image(systemName: "mic.fill")
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(PlayerStyle.color(player.slot), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(player.name)
                    .font(.headline)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(PlayerStyle.color(player.slot))
                            .frame(width: max(8, geo.size.width * level))
                    }
                }
                .frame(height: 8)
            }
            Text(fresh ? (live?.midi.map { PitchMath.noteName($0) } ?? "–") : "–")
                .font(.title3.monospaced().bold())
                .frame(width: 90)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
    }
}
