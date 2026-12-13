import Foundation
import Testing
@testable import VitrilyrCore

@Suite struct LRCTests {
    @Test func timestampsAreExactAndBounded() {
        #expect(LRC.timestamp("01:02.34") == 62_340)
        #expect(LRC.timestamp("01:02.345") == 62_345)
        #expect(LRC.timestamp("00:02") == 2000)
        for bad in ["-1:02", "1:60", "1:2", "NaN", "1:02.1234", "99999999999999999999:02"] {
            #expect(LRC.timestamp(Substring(bad)) == nil, "\(bad)")
        }
    }

    @Test func repeatedTagsSimultaneousLinesEmptySectionsAndOffset() {
        let lines = LRC.parse(
            "[ar:Someone]\n[offset:-500]\n[00:02.00][00:05.000]First\n[00:05.000]Harmony\n[00:08.00]\n[bad]broken\n[00:12.00")
        #expect(lines.count == 3)
        #expect(lines[0].timestamp == 1500)
        #expect(lines[1].text == "First / Harmony")
        #expect(lines[2].text == "")
    }

    @Test func crlfAndByteOrderMark() {
        let lines = LRC.parse("\u{feff}[00:01.00]One\r\n[00:02.00]Two\r\n")
        #expect(lines.map(\.text) == ["One", "Two"])
    }

    @Test func selectionHandlesIntroBoundariesSeeksAndOutro() {
        let lines = LRC.parse("[00:10.00]One\n[00:20.00]Two")
        for (seconds, expected) in [(0, nil), (10, 0), (19, 0), (20, 1), (80, 1), (11, 0), (1, nil)] as [(Int, Int?)] {
            #expect(LRC.active(lines, at: seconds * 1000) == expected)
        }
        #expect(LRC.active([], at: 0) == nil)
    }
}

@Suite struct MatchingTests {
    func track(_ title: String, _ artists: [String], _ seconds: Int) -> Track {
        Track(title: title, artists: artists, lengthMs: seconds * 1000)
    }

    @Test func cleanTitleRemovesReleaseDecorationsOnly() {
        for (raw, clean) in [
            ("Here Comes the Sun - Remastered 2009", "Here Comes the Sun"),
            ("Hey Jude - 2015 Remaster", "Hey Jude"),
            ("Despacito (feat. Daddy Yankee)", "Despacito"),
            ("Despacito - Remix", "Despacito"),
            ("Song [Live]", "Song"),
            ("Bad Guy (with Justin Bieber)", "Bad Guy"),
            ("Titi Me Preguntó - En Vivo", "Titi Me Preguntó"),
            ("Song feat. Somebody", "Song"),
            ("(Don't Fear) The Reaper", "(Don't Fear) The Reaper"),
            ("Hold On - Single Version", "Hold On"),
            ("Mr. Brightside", "Mr. Brightside"),
            ("Stayin' Alive", "Stayin' Alive"),
            ("Song (Alive)", "Song (Alive)"),
            ("Part 1 - Intro", "Part 1 - Intro"),
        ] {
            #expect(Matching.cleanTitle(raw) == clean, "\(raw)")
        }
    }

    @Test func primaryArtistKeepsTheFirstCredit() {
        #expect(Matching.primaryArtist("Bad Bunny, Jhay Cortez") == "Bad Bunny")
        #expect(Matching.primaryArtist("Simon & Garfunkel") == "Simon")
        #expect(Matching.primaryArtist("AC/DC") == "AC/DC")
        #expect(Matching.primaryArtist("Queen") == "Queen")
    }

    @Test func foldIgnoresCaseAccentsAndPunctuation() {
        #expect(Matching.fold("Tití Me Preguntó!") == "titi me pregunto")
        #expect(Matching.fold("Don’t  Stop") == "don t stop")
        #expect(Matching.fold("夜に駆ける") == "夜に駆ける")
    }

    @Test func similarityIsBoundedAndOrdered() {
        #expect(Matching.similarity("queen", "queen") == 1)
        #expect(Matching.similarity("", "abc") == 0)
        #expect(Matching.similarity("martha", "marhta") > 0.95)
        #expect(Matching.similarity("bohemian rhapsody", "bohemian rapsody")
            > Matching.similarity("bohemian rhapsody", "radio gaga"))
    }

    @Test func scoreAcceptsVariantsAndRejectsOtherSongs() throws {
        let wanted = track("Bohemian Rhapsody - Remastered 2011", ["Queen"], 355)
        #expect(Matching.score(wanted, title: "Bohemian Rhapsody", artist: "Queen", seconds: 354) != nil)
        #expect(Matching.score(wanted, title: "Bohemian rhapsody", artist: "Queen", seconds: nil) != nil)
        #expect(Matching.score(wanted, title: "Bohemian Rhapsody", artist: "Queen", seconds: 317) == nil)
        #expect(Matching.score(wanted, title: "NOKIA", artist: "Drake", seconds: 355) == nil)
        #expect(Matching.score(wanted, title: "Bohemian Rhapsody", artist: "Panic! at the Disco", seconds: 355) == nil)
        let collaboration = track("Dákiti", ["Bad Bunny", "Jhay Cortez"], 205)
        #expect(Matching.score(collaboration, title: "DAKITI", artist: "Bad Bunny & Jhay Cortez", seconds: 205) != nil)
        #expect(Matching.score(wanted, title: "Bohemian Rhapsody", artist: "Queen", seconds: 365,
                               tolerance: Matching.relaxed) != nil)
        #expect(Matching.score(wanted, title: "Bohemian Rhapsody", artist: "Queen", seconds: 390,
                               tolerance: Matching.relaxed) == nil)
        #expect(Matching.score(wanted, title: "Bohemian Rhapsody (Live)", artist: "Queen", seconds: 365,
                               tolerance: Matching.relaxed) == nil)
        let exact = try #require(Matching.score(wanted, title: "Bohemian Rhapsody", artist: "Queen", seconds: 355))
        let near = try #require(Matching.score(wanted, title: "Bohemian Rhapsody", artist: "Queen", seconds: 358))
        #expect(exact > near)
    }

    @Test func queriesCoverTitleAndArtistVariants() {
        let track = Track(title: "Canción Triste (feat. Otro) - En Vivo", artists: ["Bichobisred, Gondwana"])
        let queries = Matching.queries(track)
        #expect(queries.first?.title == "Canción Triste")
        #expect(queries.first?.artist == "Bichobisred")
        #expect(queries.contains { $0.artist == "Gondwana" })
        #expect(queries.contains { $0.title == "Cancion Triste" })
        #expect(queries.count <= 4)
        #expect(Matching.bareTitle("Hayloft II (SMASHUP)") == "Hayloft II")
        #expect(Matching.artists(["A & B feat. C"]) == ["A", "B", "C"])
    }

    @Test func lrclibSearchPicksMatchingSyncedHit() throws {
        let wanted = track("Bohemian Rhapsody - Remastered 2011", ["Queen"], 355)
        let hits = try JSONDecoder().decode([LRCLIBHit].self, from: Data("""
        [
          {"trackName":"Bohemian Rhapsody (Live)","artistName":"Queen","duration":317,
           "instrumental":false,"plainLyrics":"live","syncedLyrics":"[00:01.00]live"},
          {"trackName":"Bohemian Rhapsody","artistName":"Queen","duration":354,
           "instrumental":false,"plainLyrics":"plain only","syncedLyrics":null},
          {"trackName":"Bohemian rhapsody","artistName":"Queen","duration":355,
           "instrumental":false,"plainLyrics":"studio","syncedLyrics":"[00:01.00]studio"},
          {"trackName":"NOKIA","artistName":"Drake","duration":355,
           "instrumental":false,"plainLyrics":"x","syncedLyrics":"[00:01.00]x"}
        ]
        """.utf8))
        #expect(LyricsProvider.best(wanted, hits)?.syncedLyrics == "[00:01.00]studio")
        #expect(LyricsProvider.best(wanted, []) == nil)
    }
}

@Suite struct NetEaseTests {
    @Test func searchRespectsTitleArtistAndDuration() throws {
        let track = Track(title: "Bohemian Rhapsody", artists: ["Queen"], lengthMs: 355_000)
        let search = try JSONDecoder().decode(NetEase.SearchResponse.self, from: Data("""
        {"result":{"songs":[
            {"id":1,"name":"Bohemian Rhapsody (Live)","ar":[{"name":"Queen"}],"dt":317962},
            {"id":2,"name":"Bohemian Rhapsody","ar":[{"name":"Queen"}],"dt":355195},
            {"id":3,"name":"Bohemian Rhapsody","ar":[{"name":"Cover Band"}],"dt":355000}
        ]},"code":200}
        """.utf8))
        #expect(NetEase.best(track, search.result?.songs ?? []) == 2)
        let empty = try JSONDecoder().decode(NetEase.SearchResponse.self, from: Data(#"{"code":400}"#.utf8))
        #expect(empty.result == nil)
    }

    @Test func lyricsDropCreditsAndKeepTiming() throws {
        let response = try JSONDecoder().decode(NetEase.LyricResponse.self, from: Data(#"""
        {"lrc":{"lyric":"[00:00.000] 作词 : Freddie Mercury\n[00:00.025] 作曲 : Freddie Mercury\n[00:00.100]\n[00:00.136]Is this the real life\n[00:03.872]Is this just fantasy\n[00:07.438]Caught in a landslide: no escape"},"code":200}
        """#.utf8))
        guard case .synced(let lines) = NetEase.record(response)?.lyrics else {
            Issue.record("expected synced lyrics")
            return
        }
        #expect(lines.map(\.text) == ["", "Is this the real life", "Is this just fantasy",
                                      "Caught in a landslide: no escape"])
        let instrumental = try JSONDecoder().decode(NetEase.LyricResponse.self, from: Data(
            #"{"pureMusic":true,"lrc":{"lyric":"[00:00.00]纯音乐，请欣赏"}}"#.utf8))
        #expect(NetEase.record(instrumental)?.lyrics == .instrumental)
        let none = try JSONDecoder().decode(NetEase.LyricResponse.self, from: Data(#"{"nolyric":true,"code":200}"#.utf8))
        #expect(NetEase.record(none) == nil)
    }
}

@Suite struct KugouTests {
    let track = Track(title: "Bohemian Rhapsody - Remastered 2011", artists: ["Queen"], lengthMs: 355_000)

    @Test func searchPicksTheMatchingCandidate() throws {
        let response = try JSONDecoder().decode(Kugou.SearchResponse.self, from: Data("""
        {"status":200,"candidates":[
          {"id":"1","accesskey":"A","song":"Bohemian Rhapsody (Live)","singer":"Queen","duration":317000},
          {"id":864811834,"accesskey":"B","song":"Bohemian Rhapsody","singer":"Queen","duration":354351},
          {"id":"3","accesskey":"C","song":"Bohemian Rhapsody","singer":"Cover Band","duration":355000}
        ]}
        """.utf8))
        let best = try #require(Kugou.best(track, response.candidates ?? []))
        #expect(best.id == "864811834")
        #expect(best.accessKey == "B")
        let empty = try JSONDecoder().decode(Kugou.SearchResponse.self, from: Data(#"{"status":404}"#.utf8))
        #expect(Kugou.best(track, empty.candidates ?? []) == nil)
    }

    @Test func cleaningDropsHeaderAndCreditsButKeepsLyrics() {
        let raw = """
        [ti:Bohemian Rhapsody (Remastered 2011)]
        [ar:Queen]
        [offset:0]
        [00:00.00]Bohemian Rhapsody (Remastered 2011) - Queen (皇后乐队)
        [00:00.09]Lyrics by：Freddie Mercury
        [00:00.18]Composed by：Freddie Mercury
        [00:00.37]Is this the real life
        [00:04.03]Is this just fantasy
        """
        let lines = LRC.parse(Kugou.clean(raw, track: track))
        #expect(lines.map(\.text) == ["Is this the real life", "Is this just fantasy"])
        #expect(lines.first?.timestamp == 370)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] != nil)) struct LiveTests {
    @Test func kugouReturnsCleanSyncedLyrics() async throws {
        let provider = LyricsProvider(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let track = Track(title: "Bohemian Rhapsody - Remastered 2011", artists: ["Queen"], lengthMs: 355_000)
        let record = try #require(try await provider.kugou(track, title: "Bohemian Rhapsody", artist: "Queen"))
        guard case .synced(let lines) = record.lyrics else {
            Issue.record("expected synced lyrics")
            return
        }
        #expect(lines.first?.text == "Is this the real life")
        #expect(!(record.syncedLyrics ?? "").contains("Lyrics by"))
    }

    @Test func spanishSongThroughKugou() async throws {
        let provider = LyricsProvider(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let track = Track(title: "Dime", artists: ["Gondwana"], lengthMs: 256_000)
        let record = try #require(try await provider.kugou(track, title: "Dime", artist: "Gondwana"))
        #expect(record.lyrics.isSynced)
    }
}

final class OfflineProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

@Suite struct ProviderTests {
    func offline() -> (LyricsProvider, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineProtocol.self]
        return (LyricsProvider(root: root, session: URLSession(configuration: config)), root)
    }

    let track = Track(title: "Test", artists: ["Artist"])

    func path(_ root: URL) -> URL {
        root.appendingPathComponent("lyrics").appendingPathComponent("\(track.key).json")
    }

    var now: Int { Int(Date().timeIntervalSince1970) }

    @Test func offlineUsesStaleSuccessButNotCorruptCache() async throws {
        let (provider, root) = offline()
        let cached = Cached(version: 1, fetched: 0, source: nil,
                            record: Record(syncedLyrics: "[00:01.00]Original test line"), consulted: nil)
        try DiskCache.write(path(root), JSONEncoder().encode(cached))
        let found = try await provider.lyrics(for: track)
        #expect(found.lyrics.isSynced)
        #expect(found.source == LyricsProvider.lrclib)
        try DiskCache.write(path(root), Data("corrupt JSON".utf8))
        await #expect(throws: (any Error).self) { try await provider.lyrics(for: track) }
    }

    @Test func negativeCacheAvoidsNetwork() async throws {
        let (provider, root) = offline()
        try DiskCache.write(path(root), JSONEncoder().encode(Cached(version: 2, fetched: now, source: nil, record: nil,
                                                                   consulted: LyricsProvider.names(Sources()))))
        #expect(try await provider.lyrics(for: track).lyrics == .missing)
        #expect(try await provider.artwork("") == nil)
    }

    @Test func missesAreRetriedWhenANewServiceIsAvailable() async throws {
        let (provider, root) = offline()
        try DiskCache.write(path(root), JSONEncoder().encode(Cached(
            version: 2, fetched: now, source: nil, record: nil, consulted: ["LRCLIB", "NetEase", "lyrics.ovh"])))
        await #expect(throws: (any Error).self) { try await provider.lyrics(for: track) }
        #expect(try await provider.lyrics(for: track, sources: Sources(kugou: false)).lyrics == .missing)
    }

    @Test func versionOneMissesAreRetriedButHitsAreKept() async throws {
        let (provider, root) = offline()
        try DiskCache.write(path(root), Data(#"{"version":1,"fetched":\#(now),"record":null}"#.utf8))
        await #expect(throws: (any Error).self) { try await provider.lyrics(for: track) }
        let entry = Cached(version: 2, fetched: now, source: LyricsProvider.netease,
                           record: Record(syncedLyrics: "[00:01.00]Line"), consulted: nil)
        try DiskCache.write(path(root), JSONEncoder().encode(entry))
        #expect(try await provider.lyrics(for: track).source == LyricsProvider.netease)
    }

    @Test func honestFallbackModes() {
        let plain = Record(plainLyrics: "A static verse", syncedLyrics: "broken")
        #expect(plain.lyrics == .plain("A static verse"))
        #expect(Record().lyrics == .missing)
        #expect(Record(instrumental: true, plainLyrics: "x").lyrics == .instrumental)
    }
}

@Suite struct CacheAndStateTests {
    @Test func evictionRemovesOldestFilesFirst() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for (name, age) in [("old", 300.0), ("middle", 200.0), ("new", 100.0)] {
            let url = dir.appendingPathComponent(name)
            try DiskCache.write(url, Data(count: 10))
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)],
                                                  ofItemAtPath: url.path)
        }
        try DiskCache.evict(dir, max: 20)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("old").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("middle").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("new").path))
    }

    @Test func boundedReads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("nested/test.json")
        #expect(DiskCache.read(url, max: 50) == nil)
        try DiskCache.write(url, Data("hello".utf8))
        #expect(DiskCache.read(url, max: 50) == Data("hello".utf8))
        #expect(DiskCache.read(url, max: 4) == nil)
    }

    @Test func clockPausesClampsAndAcceptsSeekUpdates() {
        var s = Snapshot(track: Track(lengthMs: 60_000), playback: .playing, position: 10, sampledAt: 100)
        #expect(s.position(at: 103) == 13)
        s.playback = .paused
        #expect(s.position(at: 103) == 10)
        s.position = 2
        #expect(s.position(at: 100) == 2)
        s.playback = .playing
        #expect(s.position(at: 190) == 60)
    }
}

@Suite struct ConfigTests {
    @Test func linuxSettingsImportAndBadKeysFallBack() throws {
        let linux = Data("""
        {"theme":"light","font_family":"Sans","width":9999,"opacity":"loud",
         "language":"es","square":true,"compact":true,"unknown":1,
         "shortcuts":{"toggle":"F7","play_pause":42}}
        """.utf8)
        let config = try Config.decode(linux)
        #expect(config.theme == "light")
        #expect(config.fontFamily == "System")
        #expect(config.width == 900)
        #expect(config.opacity == Config().opacity)
        #expect(config.language == "es")
        #expect(config.layout == "square")
        #expect(config.shortcuts.toggle == "F7")
        #expect(config.shortcuts.playPause == Config.Shortcuts().playPause)
    }

    @Test func roundTripAndLimits() throws {
        var config = Config()
        config.layout = "line"
        config.lyricOffsetMs = 250
        #expect(try Config.decode(config.encoded()) == config)
        #expect(throws: (any Error).self) { try Config.decode(Data(count: 200 * 1024)) }
        #expect(throws: (any Error).self) { try Config.decode(Data("[]".utf8)) }
    }

    @Test func translationsFollowSettingAndSystem() {
        let t = Translator(catalogs: [Data(#"{"Play":["Reproducir","播放"]}"#.utf8)])
        #expect(t.translate("Play", .es) == "Reproducir")
        #expect(t.translate("Reproducir", .zh) == "播放")
        #expect(t.translate("Missing", .es) == "Missing")
        #expect(Translator.language("auto", preferred: ["es-AR"]) == .es)
        #expect(Translator.language("auto", preferred: ["zh-Hans-CN"]) == .zh)
        #expect(Translator.language("en", preferred: ["es"]) == .en)
    }
}
