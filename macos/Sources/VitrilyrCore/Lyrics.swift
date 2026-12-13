import Foundation

public enum Lyrics: Equatable, Sendable {
    case synced([LyricLine])
    case plain(String)
    case instrumental
    case missing

    public var isSynced: Bool { if case .synced = self { true } else { false } }
}

public struct Record: Codable, Equatable, Sendable {
    public var instrumental: Bool
    public var plainLyrics: String?
    public var syncedLyrics: String?

    public init(instrumental: Bool = false, plainLyrics: String? = nil, syncedLyrics: String? = nil) {
        self.instrumental = instrumental
        self.plainLyrics = plainLyrics
        self.syncedLyrics = syncedLyrics
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        instrumental = try c.decodeIfPresent(Bool.self, forKey: .instrumental) ?? false
        plainLyrics = try c.decodeIfPresent(String.self, forKey: .plainLyrics)
        syncedLyrics = try c.decodeIfPresent(String.self, forKey: .syncedLyrics)
    }

    public var lyrics: Lyrics {
        if instrumental { return .instrumental }
        if let raw = syncedLyrics {
            let lines = LRC.parse(raw)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let raw = plainLyrics, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .plain(raw)
        }
        return .missing
    }

    var hasSynced: Bool {
        !(syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct Found: Equatable, Sendable {
    public var lyrics: Lyrics
    public var source: String
}

public struct Sources: Sendable {
    public var netease: Bool
    public var kugou: Bool
    public var lyricsOvh: Bool
    public init(netease: Bool = true, kugou: Bool = true, lyricsOvh: Bool = true) {
        self.netease = netease
        self.kugou = kugou
        self.lyricsOvh = lyricsOvh
    }
}

public enum LyricsError: LocalizedError, Equatable {
    case rateLimited(seconds: Int)
    case limitingRequests
    case tooLarge
    case http(Int)
    case unsupportedArtwork

    public var errorDescription: String? {
        switch self {
        case .rateLimited(let seconds): "LRCLIB: wait \(seconds) seconds before retrying"
        case .limitingRequests: "LRCLIB is limiting requests. Try again later."
        case .tooLarge: "Response too large"
        case .http(let code): "HTTP \(code)"
        case .unsupportedArtwork: "Unsupported artwork URI"
        }
    }
}

struct Cached: Codable {
    var version: Int
    var fetched: Int
    var source: String?
    var record: Record?
    var consulted: [String]?

    var found: Found {
        Found(lyrics: record?.lyrics ?? .missing, source: source ?? LyricsProvider.lrclib)
    }
}

struct Search {
    var best: (Record, String)?
    var answered = false
    var failure: Error?

    mutating func consider(_ result: Result<Record?, Error>, source: String) -> Bool {
        do {
            guard let record = try result.get() else {
                answered = true
                return false
            }
            answered = true
            switch record.lyrics {
            case .synced, .instrumental:
                best = (record, source)
                return true
            case .plain where best == nil:
                best = (record, source)
            default: break
            }
        } catch {
            if failure == nil { failure = error }
        }
        return false
    }
}

public actor LyricsProvider {
    public static let lrclib = "LRCLIB"
    public static let netease = "NetEase"
    public static let kugou = "Kugou"
    public static let lyricsOvh = "lyrics.ovh"
    static let cacheVersion = 2
    static let lyricsCacheBytes = 20 * 1024 * 1024
    static let artworkCacheBytes = 64 * 1024 * 1024

    let session: URLSession
    let root: URL
    private var nextRequest: TimeInterval = 0

    public init(root: URL = DiskCache.root, session: URLSession? = nil) {
        self.root = root
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 12
            config.timeoutIntervalForResource = 20
            config.waitsForConnectivity = false
            config.httpAdditionalHeaders = ["User-Agent": "Vitrilyr/1.1.0 (+https://github.com/paulneja/vitrilyr)"]
            self.session = URLSession(configuration: config)
        }
    }

    private var now: Int { Int(Date().timeIntervalSince1970) }

    public func lyrics(for track: Track, force: Bool = false, sources: Sources = Sources()) async throws -> Found {
        if track.title.isEmpty || track.artists.isEmpty {
            return Found(lyrics: .missing, source: Self.lrclib)
        }
        let url = root.appendingPathComponent("lyrics").appendingPathComponent("\(track.key).json")
        let now = self.now
        let cached = DiskCache.read(url, max: 2_000_000)
            .flatMap { try? JSONDecoder().decode(Cached.self, from: $0) }
            .flatMap { $0.version == 1 || $0.version == Self.cacheVersion ? $0 : nil }
        if !force, let cached {
            let unasked = cached.record == nil && !Set(Self.names(sources)).isSubset(of: Set(cached.consulted ?? []))
            let lifetime = switch (cached.record != nil, cached.version) {
            case (true, _): 30 * 86400
            case (false, 1): 0
            default: 3 * 3600
            }
            let ttl = unasked ? 0 : lifetime
            if now - cached.fetched < ttl { return cached.found }
        }
        do {
            let best = try await search(track, sources: sources)
            let entry = Cached(version: Self.cacheVersion, fetched: now, source: best?.1, record: best?.0,
                               consulted: Self.names(sources))
            try? DiskCache.write(url, JSONEncoder().encode(entry))
            DiskCache.evictLater(root.appendingPathComponent("lyrics"), max: Self.lyricsCacheBytes)
            return entry.found
        } catch {
            if let cached, cached.record != nil { return cached.found }
            throw error
        }
    }

    func search(_ track: Track, sources: Sources) async throws -> (Record, String)? {
        var search = Search()
        let artist = track.artists[0]
        let album = track.album.isEmpty ? nil : track.album
        if search.consider(await attempt { try await self.lrclibGet(track, title: track.title, artist: artist, album: album) },
                           source: Self.lrclib) {
            return search.best
        }
        for (index, query) in Matching.queries(track).enumerated() {
            let (title, name) = query
            if index == 0 || title != track.title {
                if search.consider(await attempt { try await self.lrclibGet(track, title: title, artist: name, album: nil) },
                                   source: Self.lrclib) { return search.best }
            }
            if search.consider(await attempt { try await self.lrclibSearch(track, title: title, artist: name) },
                               source: Self.lrclib) { return search.best }
            if sources.netease,
               search.consider(await attempt { try await self.netease(track, title: title, artist: name) },
                               source: Self.netease) { return search.best }
            if sources.kugou,
               search.consider(await attempt { try await self.kugou(track, title: title, artist: name) },
                               source: Self.kugou) { return search.best }
        }
        if track.lengthMs > 0, let query = Matching.queries(track).first {
            let (title, name) = query
            let relaxed = Matching.relaxed
            if search.consider(await attempt { try await self.lrclibSearch(track, title: title, artist: name,
                                                                           tolerance: relaxed) },
                               source: Self.lrclib) { return search.best }
            if sources.netease,
               search.consider(await attempt { try await self.netease(track, title: title, artist: name,
                                                                      tolerance: relaxed) },
                               source: Self.netease) { return search.best }
            if sources.kugou,
               search.consider(await attempt { try await self.kugou(track, title: title, artist: name,
                                                                    tolerance: relaxed) },
                               source: Self.kugou) { return search.best }
        }
        if search.best == nil, sources.lyricsOvh, let query = Matching.queries(track).first {
            _ = search.consider(await attempt { try await self.lyricsOvh(title: query.title, artist: query.artist) },
                                source: Self.lyricsOvh)
        }
        if let best = search.best { return best }
        if !search.answered, let failure = search.failure { throw failure }
        return nil
    }

    func lyricsOvh(title: String, artist: String) async throws -> Record? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        guard let a = artist.addingPercentEncoding(withAllowedCharacters: allowed),
              let t = title.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://api.lyrics.ovh/v1/\(a)/\(t)") else { return nil }
        let (data, status) = try await get(url, max: 500_000)
        if status == 404 { return nil }
        guard (200..<300).contains(status) else { throw LyricsError.http(status) }
        struct Response: Decodable { var lyrics: String? }
        let text = try JSONDecoder().decode(Response.self, from: data).lyrics?
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : Record(plainLyrics: text)
    }

    static func names(_ sources: Sources) -> [String] {
        [lrclib] + (sources.netease ? [netease] : []) + (sources.kugou ? [kugou] : [])
            + (sources.lyricsOvh ? [lyricsOvh] : [])
    }

    private func attempt(_ body: () async throws -> Record?) async -> Result<Record?, Error> {
        do { return .success(try await body()) } catch { return .failure(error) }
    }

    func get(_ url: URL, headers: [String: String] = [:], max: Int) async throws -> (Data, Int) {
        let (data, response) = try await fetch(url, headers: headers, max: max)
        return (data, response?.statusCode ?? 200)
    }

    func fetch(_ url: URL, headers: [String: String] = [:], max: Int) async throws -> (Data, HTTPURLResponse?) {
        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let transient: Set<URLError.Code> = [.timedOut, .networkConnectionLost, .cannotConnectToHost,
                                             .dnsLookupFailed, .cannotFindHost, .secureConnectionFailed]
        var attempt = 0
        while true {
            attempt += 1
            do {
                let (data, response) = try await session.data(for: request)
                guard data.count <= max else { throw LyricsError.tooLarge }
                let http = response as? HTTPURLResponse
                if let code = http?.statusCode, (500..<600).contains(code), attempt < 3 {
                    try await Task.sleep(for: .seconds(Double(attempt) * 0.8))
                    continue
                }
                return (data, http)
            } catch let error as URLError where transient.contains(error.code) && attempt < 3 {
                try await Task.sleep(for: .seconds(Double(attempt) * 0.8))
            }
        }
    }

    static func url(_ base: String, _ query: [(String, String)]) -> URL {
        var components = URLComponents(string: base)!
        components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    func lrclib(_ endpoint: String, _ query: [(String, String)]) async throws -> Data? {
        let uptime = ProcessInfo.processInfo.systemUptime
        if nextRequest > uptime + 12 { throw LyricsError.limitingRequests }
        let wait = nextRequest - uptime
        nextRequest = max(nextRequest, uptime) + 0.35
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
        let (data, response) = try await fetch(Self.url("https://lrclib.net/api/\(endpoint)", query), max: 2_000_000)
        nextRequest = max(nextRequest, ProcessInfo.processInfo.systemUptime + 0.35)
        switch response?.statusCode ?? 200 {
        case 429:
            let seconds = min(response?.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) } ?? 60, 86400)
            nextRequest = ProcessInfo.processInfo.systemUptime + Double(seconds)
            throw LyricsError.rateLimited(seconds: seconds)
        case 404: return nil
        case 200..<300: return data
        case let status: throw LyricsError.http(status)
        }
    }

    func lrclibGet(_ track: Track, title: String, artist: String, album: String?) async throws -> Record? {
        var query = [("track_name", title), ("artist_name", artist)]
        if let album { query.append(("album_name", album)) }
        if track.lengthMs > 0 { query.append(("duration", String(track.durationSeconds))) }
        guard let data = try await lrclib("get", query) else { return nil }
        return try JSONDecoder().decode(Record.self, from: data)
    }

    func lrclibSearch(_ track: Track, title: String, artist: String,
                      tolerance: Double = Matching.strict) async throws -> Record? {
        guard let data = try await lrclib("search", [("track_name", title), ("artist_name", artist)]) else {
            return nil
        }
        return Self.best(track, try JSONDecoder().decode([LRCLIBHit].self, from: data), tolerance: tolerance)
    }

    static func best(_ track: Track, _ hits: [LRCLIBHit], tolerance: Double = Matching.strict) -> Record? {
        hits.compactMap { hit -> (Double, Record)? in
            guard let score = Matching.score(track, title: hit.trackName, artist: hit.artistName,
                                             seconds: hit.duration, tolerance: tolerance) else { return nil }
            return (score + (hit.record.hasSynced ? 0.05 : 0), hit.record)
        }.max { $0.0 < $1.0 }?.1
    }

    public func artwork(_ uri: String) async throws -> Data? {
        guard !uri.isEmpty, let url = URL(string: uri) else { return nil }
        let path = root.appendingPathComponent("artwork").appendingPathComponent(DiskCache.key(Data(uri.utf8)))
        if let bytes = DiskCache.read(path, max: 10_000_000) { return bytes }
        let bytes: Data
        switch url.scheme {
        case "https", "http":
            let (data, status) = try await get(url, max: 10_000_000)
            guard (200..<300).contains(status) else { throw LyricsError.http(status) }
            bytes = data
        case "file":
            guard let data = DiskCache.read(url, max: 10_000_000) else { throw LyricsError.tooLarge }
            bytes = data
        default:
            throw LyricsError.unsupportedArtwork
        }
        try? DiskCache.write(path, bytes)
        DiskCache.evictLater(root.appendingPathComponent("artwork"), max: Self.artworkCacheBytes)
        return bytes
    }

    public func spotifyArtworkURL(trackID: String) async -> String? {
        guard trackID.hasPrefix("spotify:track:") else { return nil }
        let url = Self.url("https://open.spotify.com/oembed", [("url", trackID)])
        guard let (data, status) = try? await get(url, max: 200_000), status == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object["thumbnail_url"] as? String
    }
}

struct LRCLIBHit: Decodable {
    var record: Record
    var trackName: String
    var artistName: String
    var duration: Double?

    enum CodingKeys: String, CodingKey { case trackName, artistName, duration }

    init(from decoder: Decoder) throws {
        record = try Record(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackName = try c.decodeIfPresent(String.self, forKey: .trackName) ?? ""
        artistName = try c.decodeIfPresent(String.self, forKey: .artistName) ?? ""
        duration = try c.decodeIfPresent(Double.self, forKey: .duration)
    }
}
