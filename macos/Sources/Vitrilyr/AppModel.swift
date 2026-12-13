import AppKit
import Observation
import ServiceManagement
import VitrilyrCore

enum LyricStatus: Equatable {
    case waiting, notRunning, idle, searching, synced, plain, instrumental, missing
    case failed(String)
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private var storedConfig: Config

    var config: Config {
        get { storedConfig }
        set {
            var normalized = newValue
            normalized.normalize()
            guard normalized != storedConfig else { return }
            let old = storedConfig
            storedConfig = normalized
            configChanged(from: old)
        }
    }

    private(set) var snapshot = Snapshot()
    private(set) var spotifyRunning = false
    private(set) var automationDenied = false
    private(set) var lyrics: Lyrics?
    private(set) var lyricSource = ""
    private(set) var status: LyricStatus = .waiting
    private(set) var activeIndex: Int?
    private(set) var artwork: NSImage?
    private(set) var palette = Palette.fallback
    private(set) var lastError: String?
    private(set) var shortcutFailures: [String] = []
    private(set) var loginItemStatus: SMAppService.Status = .notRegistered

    var overlayShown = true
    var expanded = false
    var hovering = false
    var recordingShortcut = false { didSet { registerShortcuts() } }

    private(set) var translator: Translator
    private let spotify = SpotifyBridge()
    private let provider = LyricsProvider()
    private var lyricsTask: Task<Void, Never>?
    private var retryWork: DispatchWorkItem?
    private var artworkTask: Task<Void, Never>?
    private var lineTimer: Timer?
    private var saveWork: DispatchWorkItem?
    private var errorWork: DispatchWorkItem?

    private init() {
        storedConfig = Config.load()
        translator = Translator(catalogs: Self.catalogs())
        overlayShown = !config.startHidden
    }

    static func catalogs() -> [Data] {
        let names = ["translations", "translations-macos"]
        return names.compactMap { name in
            if let url = Bundle.main.url(forResource: name, withExtension: "json"),
               let data = try? Data(contentsOf: url) { return data }
            let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../..").standardized
            let path = name == "translations" ? "data/translations.json" : "macos/Resources/translations-macos.json"
            return try? Data(contentsOf: repo.appendingPathComponent(path))
        }
    }

    var language: Translator.Language { Translator.language(config.language) }

    func t(_ text: String) -> String { translator.translate(text, language) }

    private(set) var demo = false

    func startDemo() {
        demo = true
        spotifyRunning = true
        let text = """
        [00:00.50]A little room for music
        [00:04.00]One line at a time
        [00:07.50]Wherever the evening goes
        [00:11.00]
        [00:14.00]Let the music stay with you
        [00:17.50]Glass catches every light
        [00:21.00]Words arrive just in time
        [00:24.50]And fade into the night
        """
        lyrics = .synced(LRC.parse(text))
        lyricSource = "LRCLIB"
        status = .synced
        snapshot = Snapshot(track: Track(id: "demo", title: "A little room for music", artists: ["Vitrilyr"],
                                         album: "Preview", lengthMs: 28_000),
                            playback: .playing, position: 5)
        Timer.scheduledTimer(withTimeInterval: 28, repeats: true) { _ in
            MainActor.assumeIsolated {
                AppModel.shared.snapshot.position = 0
                AppModel.shared.snapshot.sampledAt = ProcessInfo.processInfo.systemUptime
                AppModel.shared.scheduleLine()
            }
        }
        scheduleLine()
    }

    func start() {
        guard !demo else {
            registerShortcuts()
            return
        }
        spotify.onSnapshot = { [weak self] in self?.receive($0) }
        spotify.onRunning = { [weak self] running in
            self?.spotifyRunning = running
            self?.updateStatusForIdle()
        }
        spotify.onError = { [weak self] in self?.flash($0) }
        spotify.onAutomationDenied = { [weak self] denied in
            self?.automationDenied = denied
            if denied, let self, self.snapshot.track.artURL.isEmpty { self.loadArtwork(for: self.snapshot.track) }
        }
        spotify.start()
        watchPower()
        registerShortcuts()
        refreshLoginItem()
        if config.autostart && loginItemStatus == .notRegistered && Self.isInstalledApp { setLoginItem(true) }
    }

    private func receive(_ new: Snapshot) {
        let old = snapshot
        snapshot = new
        if new.track.key != old.track.key || (new.track.isEmpty != old.track.isEmpty) {
            loadLyrics(force: false)
        }
        if new.track.artURL != old.track.artURL || new.track.id != old.track.id {
            loadArtwork(for: new.track)
        }
        updateStatusForIdle()
        scheduleLine()
    }

    func position(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Double {
        snapshot.position(at: now)
    }

    private var lyricClock: Int {
        Int((position() * 1000).rounded()) + config.lyricOffsetMs
    }

    func scheduleLine() {
        lineTimer?.invalidate()
        lineTimer = nil
        guard case .synced(let lines)? = lyrics else {
            if activeIndex != nil { activeIndex = nil }
            return
        }
        let clock = lyricClock
        let active = LRC.active(lines, at: clock)
        if active != activeIndex { activeIndex = active }
        guard snapshot.playback == .playing else { return }
        let next = (active ?? -1) + 1
        guard next < lines.count else { return }
        let delay = max(Double(lines[next].timestamp - clock) / 1000, 0.005)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleLine() }
        }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        lineTimer = timer
    }

    func send(_ command: SpotifyBridge.Command) {
        guard demo else { return spotify.send(command) }
        let now = ProcessInfo.processInfo.systemUptime
        snapshot.position = snapshot.position(at: now)
        snapshot.sampledAt = now
        switch command {
        case .playPause: snapshot.playback = snapshot.playback == .playing ? .paused : .playing
        case .seek(let seconds): snapshot.position = seconds
        case .skip(let seconds): snapshot.position = max(0, snapshot.position + seconds)
        default: break
        }
        scheduleLine()
    }

    func seek(toLine index: Int) {
        guard case .synced(let lines)? = lyrics, lines.indices.contains(index) else { return }
        let target = Double(lines[index].timestamp - config.lyricOffsetMs) / 1000 + 0.05
        spotify.send(.seek(to: max(0, target)))
    }

    func loadLyrics(force: Bool, retryAttempt: Int = 0) {
        lyricsTask?.cancel()
        if retryAttempt == 0 { retryWork?.cancel() }
        let track = snapshot.track
        lyrics = nil
        lyricSource = ""
        activeIndex = nil
        guard !track.isEmpty else {
            updateStatusForIdle()
            return
        }
        status = .searching
        let sources = config.lyricSources
        lyricsTask = Task { [provider] in
            let result: Result<Found, Error>
            do {
                result = .success(try await provider.lyrics(for: track, force: force, sources: sources))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled, track == self.snapshot.track || track.key == self.snapshot.track.key else { return }
            switch result {
            case .success(let found):
                self.lyrics = found.lyrics
                self.lyricSource = found.source
                self.status = switch found.lyrics {
                case .synced: .synced
                case .plain: .plain
                case .instrumental: .instrumental
                case .missing: .missing
                }
            case .failure(let error):
                self.status = .failed(error.localizedDescription)
            }
            self.scheduleLine()
            self.retryIfMissing(track, attempt: retryAttempt)
        }
    }

    private func retryIfMissing(_ track: Track, attempt: Int) {
        retryWork?.cancel()
        guard status == .missing || status.isFailure, attempt < 2 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, track.key == self.snapshot.track.key,
                  self.status == .missing || self.status.isFailure else { return }
            self.loadLyrics(force: true, retryAttempt: attempt + 1)
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 20 : 90), execute: work)
    }

    private func loadArtwork(for track: Track) {
        artworkTask?.cancel()
        let id = track.id
        let url = track.artURL
        guard !track.isEmpty else {
            artwork = nil
            palette = .fallback
            return
        }
        artworkTask = Task { [provider, automationDenied] in
            var source = url
            if source.isEmpty && automationDenied {
                source = await provider.spotifyArtworkURL(trackID: id) ?? ""
            }
            guard !source.isEmpty, let data = try? await provider.artwork(source),
                  let image = NSImage(data: data),
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let palette = await Task.detached(priority: .utility) { Palette.from(cg) }.value
            guard !Task.isCancelled, id == self.snapshot.track.id else { return }
            self.artwork = image
            self.palette = palette
        }
    }

    private func updateStatusForIdle() {
        if !spotifyRunning {
            status = .notRunning
        } else if snapshot.track.isEmpty {
            status = .idle
        } else if lyrics == nil && (status == .notRunning || status == .idle || status == .waiting) {
            loadLyrics(force: false)
        }
    }

    var isIdle: Bool { !spotifyRunning || snapshot.track.isEmpty || snapshot.playback == .stopped }

    var overlayVisible: Bool {
        guard overlayShown else { return false }
        if config.hideIdle && isIdle { return false }
        if config.hidePaused && snapshot.playback == .paused { return false }
        return true
    }

    var accentColor: NSColor {
        switch config.accent {
        case "mint": NSColor(srgbRed: 0.57, green: 0.84, blue: 0.70, alpha: 1)
        case "blue": NSColor(srgbRed: 0.45, green: 0.66, blue: 1.0, alpha: 1)
        case "rose": NSColor(srgbRed: 1.0, green: 0.55, blue: 0.68, alpha: 1)
        case "gold": NSColor(srgbRed: 1.0, green: 0.80, blue: 0.40, alpha: 1)
        case "custom": NSColor(hex: config.customAccent) ?? Palette.fallback.accent
        default: palette.accent
        }
    }

    func message(for status: LyricStatus) -> String {
        switch status {
        case .waiting: t("Waiting for Spotify")
        case .notRunning: t("Spotify is not running")
        case .idle: t("Your music appears here")
        case .searching: t("Searching for lyrics")
        case .synced: ""
        case .plain: t("Unsynchronized lyrics available")
        case .instrumental: t("Instrumental")
        case .missing: t("No lyrics for this track")
        case .failed: t("Could not load lyrics")
        }
    }

    func flash(_ error: String) {
        lastError = t(error)
        errorWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.lastError = nil }
        errorWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func toggleOverlay() { overlayShown.toggle() }

    func toggleGameMode() {
        config.clickThrough.toggle()
        if config.clickThrough { expanded = false }
    }

    func toggleLyrics() {
        overlayShown = true
        withAnimationIfAllowed { expanded.toggle() }
    }

    func recover() {
        config.recoverOverlay()
        overlayShown = true
    }

    var openSettings: () -> Void = {}

    let power = PowerMonitor.shared

    private func watchPower() {
        withObservationTracking {
            _ = power.saving
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                self?.spotify.reschedule()
                self?.watchPower()
            }
        }
    }

    private func configChanged(from old: Config) {
        if config.shortcuts != old.shortcuts { registerShortcuts() }
        if config.lyricOffsetMs != old.lyricOffsetMs { scheduleLine() }
        if (config.sourceNetease != old.sourceNetease || config.sourceKugou != old.sourceKugou
            || config.sourceLyricsOvh != old.sourceLyricsOvh), status == .missing {
            loadLyrics(force: true)
        }
        saveWork?.cancel()
        guard !demo else { return }
        let work = DispatchWorkItem { [config] in try? config.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func flushSave() {
        saveWork?.cancel()
        guard !demo else { return }
        try? config.save()
    }

    func registerShortcuts() {
        guard !recordingShortcut else {
            HotkeyCenter.shared.unregisterAll()
            return
        }
        let s = config.shortcuts
        shortcutFailures = HotkeyCenter.shared.register([
            (s.toggle, { [weak self] in self?.toggleOverlay() }),
            (s.settings, { [weak self] in self?.openSettings() }),
            (s.game, { [weak self] in self?.toggleGameMode() }),
            (s.playPause, { [weak self] in self?.send(.playPause) }),
            (s.previous, { [weak self] in self?.send(.previous) }),
            (s.next, { [weak self] in self?.send(.next) }),
            (s.lyrics, { [weak self] in self?.toggleLyrics() }),
        ])
    }

    static var isInstalledApp: Bool {
        let path = Bundle.main.bundlePath
        return path.hasSuffix(".app") && (path.hasPrefix("/Applications/")
            || path.hasPrefix(NSHomeDirectory() + "/Applications/"))
    }

    func refreshLoginItem() { loginItemStatus = SMAppService.mainApp.status }

    func setLoginItem(_ enabled: Bool) {
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Vitrilyr: login item: \(error.localizedDescription)")
        }
        refreshLoginItem()
    }

    func importSettings(from url: URL) throws {
        guard let data = DiskCache.read(url, max: 128 * 1024) else { throw ConfigError.tooLarge }
        config = try Config.decode(data)
    }

    func exportSettings(to url: URL) throws {
        try DiskCache.write(url, config.encoded())
    }
}

func withAnimationIfAllowed(_ body: () -> Void) {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        body()
    } else {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86), body)
    }
}

import SwiftUI

extension NSColor {
    convenience init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02x%02x%02x", Int(c.redComponent * 255), Int(c.greenComponent * 255),
                      Int(c.blueComponent * 255))
    }
}
