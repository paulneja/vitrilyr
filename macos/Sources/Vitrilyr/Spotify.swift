import AppKit
import Carbon.HIToolbox
import VitrilyrCore

@MainActor
// Notifications need no permission; Apple Events do.
final class SpotifyBridge {
    nonisolated static let bundleID = "com.spotify.client"

    enum Command {
        case playPause, next, previous
        case seek(to: Double)
        case skip(by: Double)
        case volume(Double)
        case shuffle(Bool)
        case repeating(Bool)
    }

    var onSnapshot: (Snapshot) -> Void = { _ in }
    var onRunning: (Bool) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    var onAutomationDenied: (Bool) -> Void = { _ in }

    private(set) var running = false
    private(set) var automationDenied = false
    private var last = Snapshot()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private let scripts = ScriptRunner()

    func start() {
        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"),
                                                 object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { self?.notified(info) }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.bundleID else { return }
                MainActor.assumeIsolated { self?.updateRunning() }
            })
        }
        updateRunning()
    }

    private static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func updateRunning() {
        let now = Self.isRunning
        guard now != running else { return }
        running = now
        onRunning(now)
        if now {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() }
        } else {
            last = Snapshot()
            onSnapshot(last)
        }
        schedule()
    }

    func reschedule() { schedule() }

    private func schedule() {
        timer?.invalidate()
        guard running else { return }
        let interval = last.playback == .playing ? (PowerMonitor.shared.saving ? 1.5 : 0.5) : 6
        let fullEvery = max(1, Int((6 / interval).rounded()))
        var tick = 0
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                tick += 1
                if tick % fullEvery == 0 || self?.last.playback != .playing {
                    self?.refresh()
                } else {
                    self?.refreshPosition()
                }
            }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func notified(_ info: [AnyHashable: Any]) {
        if !running { updateRunning() }
        var s = Snapshot()
        s.playback = switch info["Player State"] as? String {
        case "Playing": .playing
        case "Paused": .paused
        default: .stopped
        }
        let id = info["Track ID"] as? String ?? ""
        s.track = Track(id: id,
                        title: info["Name"] as? String ?? "",
                        artists: (info["Artist"] as? String).map { [$0] } ?? [],
                        album: info["Album"] as? String ?? "",
                        lengthMs: (info["Duration"] as? NSNumber)?.intValue ?? 0,
                        artURL: id == last.track.id ? last.track.artURL : "")
        s.position = (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0
        s.volume = last.volume
        s.shuffling = last.shuffling
        s.repeating = last.repeating
        publish(s)
        refresh()
    }

    private func publish(_ snapshot: Snapshot) {
        let wasPlaying = last.playback == .playing
        last = snapshot
        onSnapshot(snapshot)
        if wasPlaying != (snapshot.playback == .playing) { schedule() }
    }

    func refresh() {
        guard Self.isRunning else { return }
        let sampled = ProcessInfo.processInfo.systemUptime
        scripts.run(Scripts.state) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let descriptor):
                self.setDenied(false)
                guard let snapshot = Scripts.snapshot(descriptor, sampledAt: sampled) else { return }
                var s = snapshot
                if s.track.artURL.isEmpty && s.track.id == self.last.track.id { s.track.artURL = self.last.track.artURL }
                var projected = self.last
                projected.position = self.last.position(at: sampled)
                projected.sampledAt = sampled
                let drift = abs(projected.position - s.position)
                projected.position = s.position
                if projected != s || drift > 0.3 { self.publish(s) }
            case .failure(let error):
                if error.code == -1743 || error.code == -1744 { self.setDenied(true) }
            }
        }
    }

    func refreshPosition() {
        guard Self.isRunning else { return }
        let sampled = ProcessInfo.processInfo.systemUptime
        scripts.position { [weak self] position in
            guard let self, let position, self.last.playback == .playing else { return }
            let drift = abs(self.last.position(at: sampled) - position)
            guard drift > 0.3 else { return }
            var s = self.last
            s.position = position
            s.sampledAt = sampled
            self.publish(s)
        }
    }

    private func setDenied(_ denied: Bool) {
        guard denied != automationDenied else { return }
        automationDenied = denied
        onAutomationDenied(denied)
    }

    func send(_ command: Command) {
        guard Self.isRunning else {
            onError("Spotify is not running")
            return
        }
        let source: String = switch command {
        case .playPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        case .seek(let seconds): "set player position to \(max(0, seconds))"
        case .skip(let seconds): "set player position to (player position + \(seconds))"
        case .volume(let volume): "set sound volume to \(Int((volume.clamped(0, 1) * 100).rounded()))"
        case .shuffle(let on): "set shuffling to \(on)"
        case .repeating(let on): "set repeating to \(on)"
        }
        var optimistic = last
        optimistic.position = last.position(at: ProcessInfo.processInfo.systemUptime)
        optimistic.sampledAt = ProcessInfo.processInfo.systemUptime
        switch command {
        case .playPause: optimistic.playback = last.playback == .playing ? .paused : .playing
        case .seek(let seconds): optimistic.position = max(0, seconds)
        case .skip(let seconds): optimistic.position = max(0, optimistic.position + seconds)
        case .volume(let volume): optimistic.volume = volume
        case .shuffle(let on): optimistic.shuffling = on
        case .repeating(let on): optimistic.repeating = on
        case .next, .previous: break
        }
        if optimistic != last { publish(optimistic) }
        scripts.run("tell application id \"\(Self.bundleID)\" to \(source)") { [weak self] result in
            if case .failure(let error) = result {
                if error.code == -1743 || error.code == -1744 {
                    self?.setDenied(true)
                } else {
                    self?.onError("Spotify is not responding")
                }
            }
            self?.refresh()
        }
    }
}

extension ScriptRunner {
    func position(completion: @escaping @MainActor (Double?) -> Void) {
        queue.async {
            let target = NSAppleEventDescriptor(bundleIdentifier: SpotifyBridge.bundleID)
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAEGetData),
                                               targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            let specifier = NSAppleEventDescriptor.record().coerce(toDescriptorType: DescType(typeObjectSpecifier))
            specifier?.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(typeProperty)),
                                     forKeyword: AEKeyword(keyAEDesiredClass))
            specifier?.setDescriptor(NSAppleEventDescriptor(enumCode: DescType(formPropertyID)),
                                     forKeyword: AEKeyword(keyAEKeyForm))
            specifier?.setDescriptor(NSAppleEventDescriptor(typeCode: 0x7050_6F73),
                                     forKeyword: AEKeyword(keyAEKeyData))
            specifier?.setDescriptor(NSAppleEventDescriptor.null(), forKeyword: AEKeyword(keyAEContainer))
            if let specifier { event.setParam(specifier, forKeyword: AEKeyword(keyDirectObject)) }
            let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1)
            let value = reply?.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.doubleValue
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(value) } }
        }
    }
}

struct ScriptError: Error {
    var code: Int
    var message: String
}

final class ScriptRunner: @unchecked Sendable {
    let queue = DispatchQueue(label: "io.github.paulneja.vitrilyr.applescript", qos: .userInitiated)
    private var compiled: [String: NSAppleScript] = [:]
    private var busy = 0

    func run(_ source: String, completion: @escaping @MainActor (Result<NSAppleEventDescriptor, ScriptError>) -> Void) {
        queue.async { [self] in
            let script: NSAppleScript
            if let cached = compiled[source] {
                script = cached
            } else if let created = NSAppleScript(source: source) {
                compiled[source] = created
                script = created
            } else {
                return
            }
            var info: NSDictionary?
            let output = script.executeAndReturnError(&info)
            let result: Result<NSAppleEventDescriptor, ScriptError>
            if let info {
                result = .failure(ScriptError(code: (info[NSAppleScript.errorNumber] as? Int) ?? 0,
                                              message: info[NSAppleScript.errorMessage] as? String ?? ""))
            } else {
                result = .success(output)
            }
            let box = UncheckedBox(result)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(box.value) } }
        }
    }
}

struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

enum Scripts {
    static let state = """
    tell application id "\(SpotifyBridge.bundleID)"
        set ps to player state as string
        set pp to player position
        set sv to sound volume
        set sh to false
        set rp to false
        try
            set sh to shuffling
            set rp to repeating
        end try
        try
            set t to current track
            return {ps, pp, sv, sh, rp, id of t, name of t, artist of t, album of t, duration of t, artwork url of t}
        on error
            return {ps, pp, sv, sh, rp}
        end try
    end tell
    """

    static func snapshot(_ d: NSAppleEventDescriptor, sampledAt: TimeInterval) -> Snapshot? {
        guard d.numberOfItems >= 5 else { return nil }
        func item(_ i: Int) -> NSAppleEventDescriptor? { d.numberOfItems >= i ? d.atIndex(i) : nil }
        func string(_ i: Int) -> String { item(i)?.stringValue ?? "" }
        var s = Snapshot(sampledAt: sampledAt)
        s.playback = switch string(1).lowercased() {
        case "playing", "kpsp": .playing
        case "paused", "kpsp2", "kpsP": .paused
        default: .stopped
        }
        s.position = item(2)?.doubleValue ?? 0
        if let volume = item(3)?.int32Value { s.volume = Double(volume) / 100 }
        s.shuffling = item(4)?.booleanValue ?? false
        s.repeating = item(5)?.booleanValue ?? false
        if d.numberOfItems >= 11 {
            s.track = Track(id: string(6), title: string(7),
                            artists: string(8).isEmpty ? [] : [string(8)],
                            album: string(9), lengthMs: Int(item(10)?.int32Value ?? 0),
                            artURL: string(11))
        }
        return s
    }
}
