import AppKit
import SwiftUI
import VitrilyrCore

@main
struct VitrilyrApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra(isInserted: $model.config.menuBarIcon) {
            MenuBarView(model: model)
        } label: {
            Image(systemName: model.snapshot.playback == .playing ? "quote.bubble.fill" : "quote.bubble")
                .accessibilityLabel("Vitrilyr")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = AppModel.shared
    private var overlay: OverlayController?
    private var settingsWindow: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.openSettings = { [weak self] in self?.showSettings() }
        if CommandLine.arguments.contains("--demo") { model.startDemo() }
        model.start()
        overlay = OverlayController(model: model)
        if CommandLine.arguments.contains("--settings") { showSettings() }
        if let index = CommandLine.arguments.firstIndex(of: "--render"), index + 1 < CommandLine.arguments.count {
            Snapshots.render(model: model, to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.flushSave()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "vitrilyr" { handle(url) }
    }

    private func handle(_ url: URL) {
        let command = url.host() ?? ""
        let argument = url.pathComponents.dropFirst().first ?? ""
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch command {
        case "toggle": model.toggleOverlay()
        case "show": model.overlayShown = true
        case "hide": model.overlayShown = false
        case "settings": showSettings()
        case "lyrics": model.toggleLyrics()
        case "game-mode": model.toggleGameMode()
        case "play-pause": model.send(.playPause)
        case "next": model.send(.next)
        case "previous": model.send(.previous)
        case "recover": model.recover()
        case "reset-position":
            model.config.freePosition = false
            model.config.margin = 16
        case "layout" where ["normal", "line", "square"].contains(argument): model.config.layout = argument
        case "style" where Config.themes.contains(argument) || argument == "frosted":
            model.config.theme = argument == "frosted" ? "glass" : argument
            if argument == "frosted" { model.config.liquid = false }
            if argument == "glass" { model.config.liquid = true }
        case "language" where Config.languages.contains(argument): model.config.language = argument
        case "position":
            if let x = query.first(where: { $0.name == "x" })?.value.flatMap(Int.init),
               let y = query.first(where: { $0.name == "y" })?.value.flatMap(Int.init) {
                model.config.freePosition = true
                model.config.x = x
                model.config.y = y
            }
        default: NSLog("Vitrilyr: unknown URL command \(url.absoluteString)")
        }
    }

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            window.title = model.t("Vitrilyr · Settings")
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("VitrilyrSettings")
            window.delegate = self
            if !window.setFrameUsingName("VitrilyrSettings") { window.center() }
            settingsWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        NSApp.setActivationPolicy(.accessory)
    }
}
