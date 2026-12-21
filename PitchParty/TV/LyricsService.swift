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

    /// LRC text for the song, or nil if nobody has timed its lyrics.
    /// `duration` picks out the right recording, so the timing fits.
    static func synced(title: String, artist: String, album: String?, duration: TimeInterval?) async throws -> String? {
        // An exact match on this recording first.
        if let duration, let album {
            let query = ["track_name": title, "artist_name": artist, "album_name": album, "duration": String(Int(duration.rounded()))]
            if let data = try await fetch("get", query), let record = try? JSONDecoder().decode(Record.self, from: data),
               let lyrics = record.syncedLyrics, !lyrics.isEmpty {
                return lyrics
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
        guard let duration else { return usable.first?.syncedLyrics }
        let best = usable.min { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }
        guard let best, abs((best.duration ?? 0) - duration) <= 8 else { return nil }
        return best.syncedLyrics
    }
}
