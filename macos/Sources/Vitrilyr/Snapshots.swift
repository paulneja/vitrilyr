import AppKit
import SwiftUI

@MainActor
enum Snapshots {
    static func render(model: AppModel, to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = model.config
        var shots: [(String, () -> Void)] = []
        for layout in ["normal", "line", "square"] {
            shots.append((layout, { model.config.layout = layout }))
        }
        shots.append(("expanded", { model.config.layout = "normal"; model.expanded = true }))
        shots.append(("hover", { model.expanded = false; model.hovering = true }))
        shots.append(("light", { model.hovering = false; model.config.theme = "light" }))
        var index = 0
        func next() {
            guard index < shots.count else {
                model.config = original
                model.expanded = false
                renderSettings(model: model, to: directory)
                exit(0)
            }
            let (name, change) = shots[index]
            index += 1
            change()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                write(OverlayView(model: model), name: name, dark: model.config.theme != "light", to: directory, then: next)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { next() }
    }

    static func write<V: View>(_ view: V, name: String, dark: Bool, to directory: URL, then: @escaping () -> Void) {
        let backdrop = ZStack {
            LinearGradient(colors: [Color(red: 0.12, green: 0.2, blue: 0.35), Color(red: 0.45, green: 0.2, blue: 0.4)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            view.background(Color.black.opacity(dark ? 0.25 : 0).background(Color.white.opacity(dark ? 0 : 0.55)))
                .clipShape(.rect(cornerRadius: 28, style: .continuous))
                .padding(40)
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .fixedSize()
        let host = NSHostingView(rootView: backdrop)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderBack(nil)
        window.alphaValue = 0.01
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: directory.appendingPathComponent("\(name).png"))
            }
            window.orderOut(nil)
            then()
        }
    }

    static func renderSettings(model: AppModel, to directory: URL) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: SettingsView(model: model))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("settings.png"))
    }
}
