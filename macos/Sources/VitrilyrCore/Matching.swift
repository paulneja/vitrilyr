import Foundation

public enum Matching {
    static let decorations: Set<String> = [
        "feat", "ft", "featuring", "with", "remaster", "remastered", "live", "vivo",
        "version", "edit", "mono", "stereo", "deluxe", "explicit", "clean", "bonus",
        "anniversary", "single", "radio", "demo", "acoustic", "from", "soundtrack",
        "mix", "remix",
    ]

    static func decorative(_ segment: some StringProtocol) -> Bool {
        fold(String(segment)).split(separator: " ").contains { decorations.contains(String($0)) }
    }

    public static func cleanTitle(_ title: String) -> String {
        var out = ""
        var rest = Substring(title)
        while let start = rest.firstIndex(where: { $0 == "(" || $0 == "[" }) {
            let close: Character = rest[start] == "(" ? ")" : "]"
            guard let end = rest[start...].firstIndex(of: close) else { break }
            let inner = rest[rest.index(after: start)..<end]
            out += rest[..<start]
            if !decorative(inner) { out += rest[start...end] }
            rest = rest[rest.index(after: end)...]
        }
        out += rest
        if let dash = out.range(of: " - ", options: .backwards) {
            let head = out[..<dash.lowerBound]
            let tail = out[dash.upperBound...]
            if decorative(tail) && !head.trimmingCharacters(in: .whitespaces).isEmpty {
                out = String(head)
            }
        }
        let cut = [" feat. ", " ft. ", " featuring "]
            .compactMap { out.range(of: $0, options: .caseInsensitive)?.lowerBound }
            .min()
        if let cut { out = String(out[..<cut]) }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func primaryArtist(_ artist: String) -> String {
        let end = [",", " & ", " x ", " feat", " ft.", " and ", ";"]
            .compactMap { artist.range(of: $0, options: .caseInsensitive)?.lowerBound }
            .filter { $0 > artist.startIndex }
            .min() ?? artist.endIndex
        return artist[..<end].trimmingCharacters(in: .whitespaces)
    }

    public static func artists(_ credits: [String]) -> [String] {
        var out: [String] = []
        for credit in credits {
            var parts = [credit]
            for separator in [",", " & ", " x ", " X ", " feat. ", " feat ", " ft. ", " and ", ";", " y "] {
                parts = parts.flatMap { $0.components(separatedBy: separator) }
            }
            for part in parts.map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty
                && !out.contains(where: { fold($0) == fold(part) }) {
                out.append(part)
            }
        }
        return out
    }

    public static func bareTitle(_ title: String) -> String {
        var end = title.endIndex
        for marker in [" - ", " (", " [", " feat", " ft.", " – "] {
            if let range = title.range(of: marker, options: .caseInsensitive), range.lowerBound < end,
               range.lowerBound > title.startIndex {
                end = range.lowerBound
            }
        }
        return title[..<end].trimmingCharacters(in: .whitespaces)
    }

    public static func queries(_ track: Track, limit: Int = 4) -> [(title: String, artist: String)] {
        let artists = artists(track.artists)
        guard let main = artists.first else { return [] }
        let clean = cleanTitle(track.title)
        var wanted = [(clean, main), (bareTitle(track.title), main)]
        wanted += artists.dropFirst().map { (clean, $0) }
        let plain = clean.folding(options: [.diacriticInsensitive], locale: nil)
        let plainArtist = main.folding(options: [.diacriticInsensitive], locale: nil)
        wanted.append((plain, plainArtist))
        var out: [(title: String, artist: String)] = []
        for (title, artist) in wanted where !title.isEmpty
            && !out.contains(where: { $0.title == title && fold($0.artist) == fold(artist) && $0.artist == artist }) {
            out.append((title, artist))
        }
        return Array(out.prefix(limit))
    }

    static func foldScalar(_ c: Unicode.Scalar) -> Unicode.Scalar {
        switch c {
        case "á", "à", "â", "ä", "ã", "å", "ā": "a"
        case "é", "è", "ê", "ë", "ē", "ę": "e"
        case "í", "ì", "î", "ï", "ī": "i"
        case "ó", "ò", "ô", "ö", "õ", "ø", "ō": "o"
        case "ú", "ù", "û", "ü", "ū": "u"
        case "ñ", "ń": "n"
        case "ç", "ć", "č": "c"
        case "ý", "ÿ": "y"
        case "š", "ś": "s"
        case "ž", "ź", "ż": "z"
        case "ł": "l"
        case "’", "‘", "`": "'"
        default: c
        }
    }

    public static func fold(_ value: String) -> String {
        var folded = String.UnicodeScalarView()
        for scalar in value.lowercased().precomposedStringWithCanonicalMapping.unicodeScalars {
            let c = foldScalar(scalar)
            let keep = c.properties.isAlphabetic || c.properties.numericType != nil
            folded.append(keep ? c : " ")
        }
        return String(folded).split(separator: " ").joined(separator: " ")
    }

    public static func similarity(_ a: String, _ b: String) -> Double {
        let a = Array(a.unicodeScalars), b = Array(b.unicodeScalars)
        if a.isEmpty && b.isEmpty { return 1 }
        if a.isEmpty || b.isEmpty { return 0 }
        let window = max(max(a.count, b.count) / 2 - 1, 0)
        var aMatched = [Bool](repeating: false, count: a.count)
        var bMatched = [Bool](repeating: false, count: b.count)
        var matches = 0.0
        for (i, ca) in a.enumerated() {
            let start = max(i - window, 0)
            let end = min(i + window + 1, b.count)
            guard start < end else { continue }
            for j in start..<end where !bMatched[j] && b[j] == ca {
                aMatched[i] = true
                bMatched[j] = true
                matches += 1
                break
            }
        }
        if matches == 0 { return 0 }
        let aOrder = zip(a, aMatched).filter(\.1).map(\.0)
        let bOrder = zip(b, bMatched).filter(\.1).map(\.0)
        let transpositions = Double(zip(aOrder, bOrder).filter { $0 != $1 }.count) / 2
        let jaro = (matches / Double(a.count) + matches / Double(b.count)
            + (matches - transpositions) / matches) / 3
        var prefix = 0.0
        for (x, y) in zip(a, b).prefix(4) {
            guard x == y else { break }
            prefix += 1
        }
        return jaro + prefix * 0.1 * (1 - jaro)
    }

    static func titleSimilarity(_ wanted: String, _ found: String) -> Double {
        max(similarity(fold(wanted), fold(found)),
            similarity(fold(cleanTitle(wanted)), fold(cleanTitle(found))))
    }

    static func artistSimilarity(_ wanted: [String], _ found: String) -> Double {
        let found = fold(found)
        return wanted.map { artist in
            let artist = fold(artist)
            if !artist.isEmpty && found.contains(artist) { return 1.0 }
            return max(similarity(artist, found), similarity(fold(primaryArtist(artist)), found))
        }.max() ?? 0
    }

    static let takes: Set<String> = [
        "live", "vivo", "remix", "mix", "acoustic", "acustico", "acustica", "demo", "edit", "instrumental",
        "karaoke", "cover", "sped", "slowed", "reverb", "nightcore", "unplugged", "session", "rehearsal",
    ]

    static func namesOtherTake(found: String, wanted: String) -> Bool {
        let foundWords = Set(fold(found).split(separator: " ").map(String.init))
        let wantedWords = Set(fold(wanted).split(separator: " ").map(String.init))
        return !foundWords.subtracting(wantedWords).isDisjoint(with: takes)
    }

    public static let strict = 4.0
    public static let relaxed = 20.0

    public static func score(_ track: Track, title: String, artist: String, seconds: Double?,
                             tolerance: Double = strict) -> Double? {
        let wanted = track.durationSeconds
        var delta: Double?
        if let found = seconds, track.lengthMs > 0, found > 0 {
            let d = abs(found - wanted)
            if d > tolerance { return nil }
            delta = d
        }
        let rawTitle = title
        let title = titleSimilarity(track.title, title)
        let artist = artistSimilarity(track.artists, artist)
        if title < 0.86 || artist < 0.75 { return nil }
        // Another length may be another recording.
        if let delta, delta > strict {
            guard title >= 0.95, artist >= 0.9, !namesOtherTake(found: rawTitle, wanted: track.title) else { return nil }
        }
        let timing = delta.map { 0.1 * max(0, 1 - $0 / tolerance) } ?? 0.05
        return title * 0.6 + artist * 0.3 + timing
    }
}
