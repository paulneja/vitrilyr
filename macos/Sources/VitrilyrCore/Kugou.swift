import Foundation

enum Kugou {
    struct SearchResponse: Decodable {
        var candidates: [Candidate]?
    }

    struct Candidate: Decodable {
        var id: String
        var accessKey: String
        var song: String
        var singer: String
        var duration: Int

        enum CodingKeys: String, CodingKey { case id, accesskey, song, singer, duration }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try? c.decode(String.self, forKey: .id) {
                id = text
            } else {
                id = String(try c.decode(Int.self, forKey: .id))
            }
            accessKey = try c.decode(String.self, forKey: .accesskey)
            song = try c.decodeIfPresent(String.self, forKey: .song) ?? ""
            singer = try c.decodeIfPresent(String.self, forKey: .singer) ?? ""
            duration = (try? c.decodeIfPresent(Int.self, forKey: .duration)) ?? 0
        }
    }

    struct Download: Decodable {
        var content: String?
    }

    static func best(_ track: Track, _ candidates: [Candidate], tolerance: Double = Matching.strict) -> Candidate? {
        candidates.compactMap { candidate -> (Double, Candidate)? in
            let seconds = candidate.duration > 0 ? Double(candidate.duration) / 1000 : nil
            return Matching.score(track, title: candidate.song, artist: candidate.singer, seconds: seconds,
                                  tolerance: tolerance)
                .map { ($0, candidate) }
        }.max { $0.0 < $1.0 }?.1
    }

    static func clean(_ lrc: String, track: Track) -> String {
        let title = Matching.fold(Matching.cleanTitle(track.title))
        let artist = Matching.fold(Matching.primaryArtist(track.artists.first ?? ""))
        var lyricSeen = false
        let lines = lrc.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).filter { line in
            var text = Substring(line.trimmingCharacters(in: .whitespaces))
            var timed = false
            while text.first == "[", let close = text.firstIndex(of: "]") {
                if LRC.timestamp(text[text.index(after: text.startIndex)..<close]) != nil { timed = true }
                text = text[text.index(after: close)...]
            }
            guard timed else { return true }
            let body = text.trimmingCharacters(in: .whitespaces)
            if NetEase.credit(body) { return false }
            if !lyricSeen {
                let folded = Matching.fold(body)
                let header = body.contains(" - ") && !title.isEmpty && folded.contains(title)
                    && (artist.isEmpty || folded.contains(artist))
                if header { return false }
                if !body.isEmpty { lyricSeen = true }
            }
            return true
        }
        return lines.joined(separator: "\n")
    }
}

extension LyricsProvider {
    private func kugouJSON<T: Decodable>(_ path: String, _ query: [(String, String)]) async throws -> T {
        let (data, status) = try await get(Self.url("https://lyrics.kugou.com/\(path)", query), max: 2_000_000)
        guard (200..<300).contains(status) else { throw LyricsError.http(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func kugou(_ track: Track, title: String, artist: String,
               tolerance: Double = Matching.strict) async throws -> Record? {
        var query = [("ver", "1"), ("man", "yes"), ("client", "pc"), ("keyword", "\(artist) - \(title)")]
        if track.lengthMs > 0 { query.append(("duration", String(track.lengthMs))) }
        let search: Kugou.SearchResponse = try await kugouJSON("search", query)
        guard let candidate = Kugou.best(track, search.candidates ?? [], tolerance: tolerance) else { return nil }
        let download: Kugou.Download = try await kugouJSON("download", [
            ("ver", "1"), ("client", "pc"), ("id", candidate.id), ("accesskey", candidate.accessKey),
            ("fmt", "lrc"), ("charset", "utf8"),
        ])
        guard let encoded = download.content, let data = Data(base64Encoded: encoded),
              let raw = String(data: data, encoding: .utf8) else { return nil }
        let text = Kugou.clean(raw, track: track)
        if !LRC.parse(text).isEmpty { return Record(syncedLyrics: text) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : Record(plainLyrics: text)
    }
}
