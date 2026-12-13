import Foundation

enum NetEase {
    struct SearchResponse: Decodable {
        var result: SearchResult?
    }

    struct SearchResult: Decodable {
        var songs: [Song]
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        }
        enum CodingKeys: String, CodingKey { case songs }
    }

    struct Song: Decodable {
        var id: Int
        var name: String
        var ar: [Named]
        var dt: Int

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(Int.self, forKey: .id)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            ar = try c.decodeIfPresent([Named].self, forKey: .ar) ?? []
            dt = try c.decodeIfPresent(Int.self, forKey: .dt) ?? 0
        }
        enum CodingKeys: String, CodingKey { case id, name, ar, dt }
    }

    struct Named: Decodable {
        var name: String?
    }

    struct LyricResponse: Decodable {
        var lrc: LRCBody?
        var pureMusic: Bool

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lrc = try c.decodeIfPresent(LRCBody.self, forKey: .lrc)
            pureMusic = try c.decodeIfPresent(Bool.self, forKey: .pureMusic) ?? false
        }
        enum CodingKeys: String, CodingKey { case lrc, pureMusic }
    }

    struct LRCBody: Decodable {
        var lyric: String?
    }

    static let credits: Set<String> = [
        "作词", "作曲", "编曲", "制作人", "监制", "混音", "母带", "录音", "和声", "吉他", "贝斯",
        "鼓", "弦乐", "出品", "发行", "制作", "词", "曲", "op", "sp", "lyrics", "lyricist",
        "composer", "composed by", "written by", "arranger", "arranged by", "producer",
        "produced by", "mixing", "mastering", "lyrics by", "music by", "words by", "mixed by",
        "mastered by", "recorded by", "vocals by", "guitar by", "bass by", "drums by",
    ]

    static func credit(_ text: String) -> Bool {
        guard let split = text.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return false }
        let label = text[..<split].trimmingCharacters(in: .whitespaces).lowercased()
        let value = text[text.index(after: split)...].trimmingCharacters(in: .whitespaces)
        return !value.isEmpty && credits.contains(label)
    }

    static func stripCredits(_ source: String) -> String {
        source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .filter { line in
                var text = Substring(line.trimmingCharacters(in: .whitespaces))
                while text.first == "[" {
                    if let close = text.firstIndex(of: "]") {
                        text = text[text.index(after: close)...]
                    } else {
                        text = ""
                    }
                }
                return !credit(text.trimmingCharacters(in: .whitespaces))
            }
            .joined(separator: "\n")
    }

    static func record(_ response: LyricResponse) -> Record? {
        if response.pureMusic { return Record(instrumental: true) }
        guard let lyric = response.lrc?.lyric else { return nil }
        let text = stripCredits(lyric)
        if !LRC.parse(text).isEmpty { return Record(syncedLyrics: text) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : Record(plainLyrics: text)
    }

    static func best(_ track: Track, _ songs: [Song], tolerance: Double = Matching.strict) -> Int? {
        songs.compactMap { song -> (Double, Int)? in
            let artists = song.ar.compactMap(\.name).joined(separator: ", ")
            let seconds = song.dt > 0 ? Double(song.dt) / 1000 : nil
            return Matching.score(track, title: song.name, artist: artists, seconds: seconds, tolerance: tolerance)
                .map { ($0, song.id) }
        }.max { $0.0 < $1.0 }?.1
    }
}

extension LyricsProvider {
    func neteaseJSON<T: Decodable>(_ path: String, _ query: [(String, String)]) async throws -> T {
        let (data, status) = try await get(Self.url("https://music.163.com/api/\(path)", query),
                                           headers: ["Referer": "https://music.163.com/"], max: 2_000_000)
        guard (200..<300).contains(status) else { throw LyricsError.http(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func netease(_ track: Track, title: String, artist: String,
                 tolerance: Double = Matching.strict) async throws -> Record? {
        let search: NetEase.SearchResponse = try await neteaseJSON(
            "cloudsearch/pc", [("s", "\(title) \(artist)"), ("type", "1"), ("limit", "10")])
        guard let id = NetEase.best(track, search.result?.songs ?? [], tolerance: tolerance) else { return nil }
        let lyric: NetEase.LyricResponse = try await neteaseJSON("song/lyric", [("id", String(id)), ("lv", "1")])
        return NetEase.record(lyric)
    }
}

