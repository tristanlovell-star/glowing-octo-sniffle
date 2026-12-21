import MusicKit
import SwiftUI

/// Loads what the Apple Music screen shows: search results, the top songs and your playlists.
final class MusicBrowser: ObservableObject {
    enum Access { case unknown, allowed, denied }

    @Published var access: Access = .unknown
    @Published var heading = "Top songs"
    @Published var songs: [Song] = []
    @Published var playlists: [Playlist] = []
    @Published var loading = false
    @Published var problem: String?

    private var topSongs: [Song] = []
    private var request = 0

    @MainActor
    func start() async {
        guard access == .unknown else { return }
        access = await MusicAuthorization.request() == .authorized ? .allowed : .denied
        guard access == .allowed else { return }
        async let library: Void = loadPlaylists()
        await showTopSongs()
        await library
    }

    /// Runs one load, ignoring its result if another has started since.
    @MainActor
    private func load(_ heading: String, _ work: () async throws -> [Song]) async {
        request += 1
        let mine = request
        loading = true
        problem = nil
        do {
            let found = try await work()
            guard mine == request else { return }
            self.heading = heading
            songs = found
            if found.isEmpty { problem = "Nothing found." }
        } catch {
            guard mine == request else { return }
            problem = "Apple Music didn't answer: \(error.localizedDescription)"
        }
        loading = false
    }

    @MainActor
    func showTopSongs() async {
        if !topSongs.isEmpty {
            request += 1
            heading = "Top songs"
            songs = topSongs
            problem = nil
            loading = false
            return
        }
        await load("Top songs") {
            var charts = MusicCatalogChartsRequest(kinds: [.mostPlayed], types: [Song.self])
            charts.limit = 50
            let top = try await charts.response().songCharts.first.map { Array($0.items) } ?? []
            self.topSongs = top
            return top
        }
    }

    @MainActor
    func search(_ text: String) async {
        let term = text.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return await showTopSongs() }
        await load("Results for “\(term)”") {
            var search = MusicCatalogSearchRequest(term: term, types: [Song.self])
            search.limit = 25
            return Array(try await search.response().songs)
        }
    }

    @MainActor
    func open(_ playlist: Playlist) async {
        await load(playlist.name) {
            let full = try await playlist.with([.tracks])
            return (full.tracks.map { Array($0) } ?? []).compactMap { track -> Song? in
                if case let .song(song) = track { return song }
                return nil
            }
        }
    }

    @MainActor
    private func loadPlaylists() async {
        var library = MusicLibraryRequest<Playlist>()
        library.limit = 40
        playlists = Array((try? await library.response().items) ?? [])
    }
}

struct AppleMusicView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: SongLibrary
    @StateObject private var browser = MusicBrowser()
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 30) {
                Text("Apple Music")
                    .font(.system(size: 56, weight: .heavy, design: .rounded))
                TextField("Search for a song or artist", text: $query)
                    .onSubmit { Task { await browser.search(query) } }
            }
            switch browser.access {
            case .unknown:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .denied:
                Text("Pitch Party isn't allowed to use Apple Music. Turn it on in Settings → Apps → Pitch Party.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .allowed:
                shelves
                results
            }
        }
        .padding(.top, 10)
        .task { await browser.start() }
        .onExitCommand { model.backToLobby() }
    }

    private var shelves: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 24) {
                Button {
                    query = ""
                    Task { await browser.showTopSongs() }
                } label: {
                    Label("Top songs", systemImage: "chart.bar.fill")
                }
                ForEach(browser.playlists) { playlist in
                    Button {
                        Task { await browser.open(playlist) }
                    } label: {
                        Label(playlist.name, systemImage: "music.note.list")
                    }
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 20)
        }
        .padding(.horizontal, -30)
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Text(browser.heading)
                    .font(.title3.bold())
                    .lineLimit(1)
                if browser.loading { ProgressView() }
            }
            if let problem = browser.problem {
                Text(problem)
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(browser.songs) { song in
                        Button {
                            model.sing(song)
                        } label: {
                            TrackRow(song: song, hasChart: library.chart(title: song.title, artist: song.artistName) != nil)
                        }
                    }
                }
                .padding(.horizontal, 30)
                .padding(.vertical, 20)
            }
            .padding(.horizontal, -30)
        }
    }
}

private struct TrackRow: View {
    let song: Song
    let hasChart: Bool

    var body: some View {
        HStack(spacing: 20) {
            if let artwork = song.artwork {
                ArtworkImage(artwork, width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: "music.note")
                    .frame(width: 72, height: 72)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(song.artistName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if hasChart {
                Label("Note scoring", systemImage: "star.fill")
                    .font(.caption)
                    .foregroundStyle(PlayerStyle.gold)
            }
            if let duration = song.duration {
                Text(String(format: "%d:%02d", Int(duration) / 60, Int(duration) % 60))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
