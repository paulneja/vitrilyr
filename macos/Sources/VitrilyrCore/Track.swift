import Foundation

public struct Track: Equatable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var artists: [String]
    public var album: String
    public var lengthMs: Int
    public var artURL: String

    public init(id: String = "", title: String = "", artists: [String] = [], album: String = "",
                lengthMs: Int = 0, artURL: String = "") {
        self.id = id
        self.title = title
        self.artists = artists
        self.album = album
        self.lengthMs = lengthMs
        self.artURL = artURL
    }

    public var artist: String { artists.joined(separator: ", ") }
    public var durationSeconds: Double { Double(lengthMs) / 1000 }
    public var isEmpty: Bool { title.isEmpty && artists.isEmpty }

    public var key: String {
        struct Signature: Encodable {
            let title: String, artists: [String], album: String, seconds: Int
            func encode(to encoder: Encoder) throws {
                var c = encoder.unkeyedContainer()
                try c.encode(title)
                try c.encode(artists)
                try c.encode(album)
                try c.encode(seconds)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = (try? encoder.encode(Signature(title: title, artists: artists, album: album,
                                                  seconds: lengthMs / 1000))) ?? Data()
        return DiskCache.key(data)
    }
}

public enum Playback: String, Codable, Sendable {
    case playing, paused, stopped
}

public struct Snapshot: Equatable, Sendable {
    public var track: Track
    public var playback: Playback
    public var position: Double
    public var sampledAt: TimeInterval
    public var volume: Double?
    public var shuffling: Bool
    public var repeating: Bool

    public init(track: Track = Track(), playback: Playback = .stopped, position: Double = 0,
                sampledAt: TimeInterval = ProcessInfo.processInfo.systemUptime,
                volume: Double? = nil, shuffling: Bool = false, repeating: Bool = false) {
        self.track = track
        self.playback = playback
        self.position = position
        self.sampledAt = sampledAt
        self.volume = volume
        self.shuffling = shuffling
        self.repeating = repeating
    }

    public func position(at now: TimeInterval) -> Double {
        let elapsed = playback == .playing ? max(0, now - sampledAt) : 0
        let position = max(0, self.position + elapsed)
        return track.lengthMs > 0 ? min(position, track.durationSeconds) : position
    }
}
