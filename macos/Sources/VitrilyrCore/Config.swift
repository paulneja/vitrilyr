import Foundation

public struct Config: Codable, Equatable, Sendable {
    public var autostart = true
    public var language = "auto"
    public var theme = "glass"
    public var fontFamily = "System"
    public var customAccent = "#91d5b2"
    public var lineSpacing = 9
    public var transitionMs = 320
    public var secondaryOpacity = 0.4
    public var lyricsOnly = false
    public var showContext = true
    public var hidePaused = false
    public var lockPosition = false
    public var startHidden = false
    public var width = 580
    public var opacity = 0.86
    public var fontSize = 21
    public var margin = 16
    public var bottom = false
    public var monitor = ""
    public var clickThrough = false
    public var compact = false
    public var square = false
    public var squareSize = 300
    public var showArtwork = true
    public var showControls = true
    public var showProgress = true
    public var cornerRadius = 14
    public var liquid = true
    public var liquidRadius = 30
    public var reflections = 0.65
    public var refraction = 6.0
    public var accent = "artwork"
    public var freePosition = false
    public var x = 100
    public var y = 100
    public var hideIdle = false
    public var animations = true
    public var lyricOffsetMs = 0
    public var sourceNetease = true
    public var sourceKugou = true
    public var sourceLyricsOvh = true
    public var shortcuts = Shortcuts()

    public var ambient = true
    public var ambientIntensity = 0.55
    public var ambientMotion = false
    public var hoverControls = true
    public var hideFromCapture = false
    public var allSpaces = true
    public var menuBarIcon = true

    public init() {}

    public struct Shortcuts: Codable, Equatable, Sendable {
        public var toggle = "Alt+Cmd+L"
        public var settings = "Alt+Cmd+Comma"
        public var game = "Alt+Cmd+G"
        public var playPause = "Alt+Cmd+P"
        public var previous = "Alt+Cmd+Left"
        public var next = "Alt+Cmd+Right"
        public var lyrics = "Alt+Cmd+K"
        public init() {}
    }

    public static let themes = ["glass", "dark", "light", "contrast", "minimal"]
    public static let accents = ["artwork", "mint", "blue", "rose", "gold", "custom"]
    public static let languages = ["auto", "en", "es", "zh"]

    public static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent("Vitrilyr", isDirectory: true)
    }

    public static var file: URL { directory.appendingPathComponent("config.json") }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public func encoded() throws -> Data { try Self.encoder().encode(self) }

    public static func decode(_ data: Data) throws -> Config {
        guard data.count <= 128 * 1024 else { throw ConfigError.tooLarge }
        guard var user = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ConfigError.invalid
        }
        guard var merged = try JSONSerialization.jsonObject(with: Config().encoded()) as? [String: Any] else {
            throw ConfigError.invalid
        }
        if let shortcuts = user.removeValue(forKey: "shortcuts") as? [String: Any],
           var base = merged["shortcuts"] as? [String: Any] {
            for (key, value) in shortcuts where base[key] != nil && value is String { base[key] = value }
            merged["shortcuts"] = base
        }
        for (key, value) in user {
            guard let current = merged[key] else { continue }
            switch (current, value) {
            case (is String, is String): merged[key] = value
            case (let a as NSNumber, let b as NSNumber) where Self.isBool(a) == Self.isBool(b): merged[key] = value
            default: continue
            }
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var config = try decoder.decode(Config.self, from: JSONSerialization.data(withJSONObject: merged))
        config.normalize()
        return config
    }

    private static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    public static func load() -> Config {
        guard let data = DiskCache.read(file, max: 128 * 1024) else { return Config() }
        return (try? decode(data)) ?? Config()
    }

    public func save() throws { try DiskCache.write(Self.file, encoded()) }

    public mutating func recoverOverlay() {
        clickThrough = false
        lockPosition = false
        lyricsOnly = false
        hideIdle = false
        hidePaused = false
        startHidden = false
        freePosition = false
        bottom = false
        monitor = ""
        margin = 16
        x = 0
        y = 0
    }

    public mutating func resetAppearance() {
        let d = Config()
        theme = d.theme; liquid = d.liquid; fontFamily = d.fontFamily; accent = d.accent
        customAccent = d.customAccent; lineSpacing = d.lineSpacing; transitionMs = d.transitionMs
        secondaryOpacity = d.secondaryOpacity; width = d.width; opacity = d.opacity
        fontSize = d.fontSize; cornerRadius = d.cornerRadius; liquidRadius = d.liquidRadius
        squareSize = d.squareSize; reflections = d.reflections; ambient = d.ambient; ambientMotion = d.ambientMotion; ambientIntensity = d.ambientIntensity
        showArtwork = d.showArtwork; showControls = d.showControls; showProgress = d.showProgress
        showContext = d.showContext; animations = d.animations
    }

    public mutating func normalize() {
        if !Self.themes.contains(theme) { theme = "glass" }
        if fontFamily.isEmpty || fontFamily.count > 120 || fontFamily.contains(where: \.isControl)
            || fontFamily == "Sans" {
            fontFamily = "System"
        }
        let hex = customAccent.dropFirst()
        if customAccent.count != 7 || !customAccent.hasPrefix("#") || !hex.allSatisfy(\.isHexDigit) {
            customAccent = "#91d5b2"
        }
        if !Self.accents.contains(accent) { accent = "artwork" }
        if !Self.languages.contains(language) { language = "auto" }
        lineSpacing = lineSpacing.clamped(4, 20)
        transitionMs = transitionMs.clamped(100, 600)
        secondaryOpacity = secondaryOpacity.finite(0.4).clamped(0.1, 0.75)
        width = width.clamped(360, 900)
        squareSize = squareSize.clamped(240, 440)
        cornerRadius = cornerRadius.clamped(0, 24)
        liquidRadius = liquidRadius.clamped(12, 48)
        reflections = reflections.finite(0.65).clamped(0, 1)
        refraction = refraction.finite(6).clamped(0, 16)
        ambientIntensity = ambientIntensity.finite(0.55).clamped(0, 1)
        x = max(x, 0)
        y = max(y, 0)
        if square { compact = false }
        opacity = opacity.finite(0.86).clamped(0.3, 1)
        fontSize = fontSize.clamped(14, 32)
        margin = margin.clamped(0, 240)
        lyricOffsetMs = lyricOffsetMs.clamped(-10_000, 10_000)
    }

    public var lyricSources: Sources {
        Sources(netease: sourceNetease, kugou: sourceKugou, lyricsOvh: sourceLyricsOvh)
    }

    public var layout: String {
        get { square ? "square" : compact ? "line" : "normal" }
        set {
            square = newValue == "square"
            compact = newValue == "line"
        }
    }
}

public enum ConfigError: LocalizedError {
    case tooLarge, invalid
    public var errorDescription: String? {
        switch self {
        case .tooLarge: "Settings file exceeds 128 KiB"
        case .invalid: "Invalid settings JSON"
        }
    }
}

public extension Comparable {
    func clamped(_ low: Self, _ high: Self) -> Self { min(max(self, low), high) }
}

extension Double {
    func finite(_ fallback: Double) -> Double { isFinite ? self : fallback }
}

extension Character {
    var isControl: Bool { unicodeScalars.contains { $0.properties.generalCategory == .control } }
}
