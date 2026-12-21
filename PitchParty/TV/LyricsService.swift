import Foundation

/// Looks up time-stamped lyrics on LRCLIB (lrclib.net), a free community
/// lyrics database. Apple Music's own lyrics aren't available to other apps.
enum LyricsService {
    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let syncedLyrics: String?
    }

    private static func fetch(_ path: String, _ query: [String: String]) async throws -> Data? {
        var components = URLComponents(string: "https://lrclib.net/api/\(path)")!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!, timeoutInterval: 12)
        request.setValue("PitchParty/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Title without "(Remastered 2011)", "[Live]" or " - Single Version".
    static func plainTitle(_ title: String) -> String {
        var depth = 0
        var kept = ""
        for ch in title {
            if ch == "(" || ch == "[" { depth += 1 } else if ch == ")" || ch == "]" { depth = max(0, depth - 1) } else if depth == 0 { kept.append(ch) }
        }
        if let dash = kept.range(of: " - ") { kept = String(kept[..<dash.lowerBound]) }
        let trimmed = kept.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? title : trimmed
    }

    struct Lyrics: Codable {
        /// Time-stamped lyrics in LRC form.
        var lrc: String
        /// False when the lyrics were timed against a recording of a different length,
        /// so they may drift against this one.
        var sameRecording: Bool
    }

    /// Lyrics already looked up are kept on the Apple TV, so a song is only fetched once.
    private static let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent("Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static func file(title: String, artist: String, duration: TimeInterval?) -> URL {
        let key = "\(Chart.matchKey(title))|\(Chart.matchKey(artist))|\(Int((duration ?? 0).rounded()))"
        let name = key.unicodeScalars.map { String($0.value, radix: 36) }.joined(separator: "").suffix(120)
        return folder.appendingPathComponent("\(name).json")
    }

    /// Time-stamped lyrics for the song, or nil if nobody has timed them.
    /// `duration` picks out the right recording, so the timing fits.
    static func synced(title: String, artist: String, album: String?, duration: TimeInterval?) async throws -> Lyrics? {
        let saved = file(title: title, artist: artist, duration: duration)
        if let data = try? Data(contentsOf: saved), let lyrics = try? JSONDecoder().decode(Lyrics.self, from: data) {
            return lyrics
        }
        guard let found = try await lookUp(title: title, artist: artist, album: album, duration: duration) else { return nil }
        try? JSONEncoder().encode(found).write(to: saved, options: .atomic)
        return found
    }

    private static func lookUp(title: String, artist: String, album: String?, duration: TimeInterval?) async throws -> Lyrics? {
        // An exact match on this recording first (the service allows a couple of seconds either way).
        if let duration {
            var queries: [[String: String]] = []
            let seconds = String(Int(duration.rounded()))
            if let album { queries.append(["track_name": title, "artist_name": artist, "album_name": album, "duration": seconds]) }
            queries.append(["track_name": title, "artist_name": artist, "duration": seconds])
            for query in queries {
                if let data = try await fetch("get", query), let record = try? JSONDecoder().decode(Record.self, from: data),
                   let lyrics = record.syncedLyrics, !lyrics.isEmpty, abs((record.duration ?? duration) - duration) <= 3 {
                    return Lyrics(lrc: lyrics, sameRecording: true)
                }
            }
        }
        // Otherwise the closest-length version of the same song.
        var candidates: [Record] = []
        for name in Set([title, plainTitle(title)]) {
            if let data = try await fetch("search", ["track_name": name, "artist_name": artist]),
               let records = try? JSONDecoder().decode([Record].self, from: data) {
                candidates += records
            }
        }
        let usable = candidates.filter { !($0.syncedLyrics ?? "").isEmpty }
        guard let duration else { return usable.first?.syncedLyrics.map { Lyrics(lrc: $0, sameRecording: false) } }
        func gap(_ record: Record) -> Double { abs((record.duration ?? 0) - duration) }
        guard let best = usable.min(by: { gap($0) < gap($1) }), let lyrics = best.syncedLyrics, gap(best) <= 12 else { return nil }
        return Lyrics(lrc: lyrics, sameRecording: gap(best) <= 3)
    }
}
