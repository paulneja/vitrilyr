import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import VitrilyrCore

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, position, lyrics, shortcuts, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "Startup"
        case .appearance: "Appearance"
        case .position: "Behavior"
        case .lyrics: "Lyrics"
        case .shortcuts: "Shortcuts"
        case .about: "Vitrilyr"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .position: "macwindow.on.rectangle"
        case .lyrics: "quote.bubble"
        case .shortcuts: "command"
        case .about: "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .appearance: .pink
        case .position: .blue
        case .lyrics: .green
        case .shortcuts: .orange
        case .about: .indigo
        }
    }
}

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var pane: SettingsPane? = .appearance

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $pane) { item in
                Label {
                    Text(model.t(item.title))
                } icon: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(item.tint.gradient, in: .rect(cornerRadius: 6, style: .continuous))
                }
                .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 240)
        } detail: {
            Group {
                switch pane ?? .appearance {
                case .general: GeneralPane(model: model)
                case .appearance: AppearancePane(model: model)
                case .position: BehaviorPane(model: model)
                case .lyrics: LyricsPane(model: model)
                case .shortcuts: ShortcutsPane(model: model)
                case .about: AboutPane(model: model)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(model.t((pane ?? .appearance).title))
        }
        .frame(minWidth: 720, minHeight: 520)
    }
}

private struct GeneralPane: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle(model.t("Start at login"), isOn: $model.config.autostart)
                if model.loginItemStatus == .requiresApproval {
                    LabeledContent(model.t("Approve Vitrilyr in Login Items")) {
                        Button(model.t("Open")) { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Toggle(model.t("Start hidden"), isOn: $model.config.startHidden)
                Toggle(model.t("Menu bar icon"), isOn: $model.config.menuBarIcon)
            }
            Section {
                Picker(model.t("Language"), selection: $model.config.language) {
                    Text(model.t("Automatic")).tag("auto")
                    Text("English").tag("en")
                    Text("Español").tag("es")
                    Text("简体中文").tag("zh")
                }
            }
            Section(model.t("Spotify")) {
                LabeledContent(model.t("Spotify")) {
                    Label(model.spotifyRunning ? model.t("Connected") : model.t("Disconnected"),
                          systemImage: model.spotifyRunning ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(model.spotifyRunning ? .green : .secondary)
                }
                if model.automationDenied {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.t("Allow Vitrilyr to control Spotify"))
                            .font(.headline)
                        Text(model.t("Lyrics keep working. Allow it for exact position, artwork and controls."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button(model.t("Open Privacy settings")) {
                            NSWorkspace.shared.open(URL(string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                        }
                    }
                }
            }
        }
    }
}

private struct AppearancePane: View {
    @Bindable var model: AppModel

    private var styles: [(String, String, Bool)] {
        [("Liquid Glass", "glass", true), ("Frosted", "glass", false), ("Dark", "dark", true),
         ("Light", "light", true), ("High contrast", "contrast", true), ("Minimal", "minimal", true)]
    }

    var body: some View {
        Form {
            Section(model.t("Style")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(styles, id: \.0) { name, theme, liquid in
                        StyleCard(title: model.t(name), theme: theme, liquid: liquid,
                                  selected: model.config.theme == theme && (theme != "glass" || model.config.liquid == liquid)) {
                            model.config.theme = theme
                            if theme == "glass" { model.config.liquid = liquid }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                Picker(model.t("Layout"), selection: $model.config.layout) {
                    Label(model.t("Normal"), systemImage: "rectangle.grid.1x2").tag("normal")
                    Label(model.t("Line"), systemImage: "minus.rectangle").tag("line")
                    Label(model.t("Square"), systemImage: "square").tag("square")
                }
                .pickerStyle(.segmented)
                if model.config.square {
                    Slider(value: intBinding(\.squareSize), in: 240...440, step: 10) {
                        Text(model.t("Square size"))
                    }
                } else {
                    Slider(value: intBinding(\.width), in: 360...900, step: 10) { Text(model.t("Width")) }
                }
                Slider(value: intBinding(\.fontSize), in: 14...32, step: 1) { Text(model.t("Lyric size")) }
                Picker(model.t("Font family"), selection: $model.config.fontFamily) {
                    Text("SF Pro").tag("System")
                    Text("SF Pro Rounded").tag("Rounded")
                    Text("New York").tag("Serif")
                    Text("SF Mono").tag("Mono")
                    Divider()
                    ForEach(NSFontManager.shared.availableFontFamilies, id: \.self) { Text($0).tag($0) }
                }
            }
            Section(model.t("Accent")) {
                HStack(spacing: 12) {
                    AccentSwatch(color: Color(nsColor: model.palette.accent), symbol: "photo",
                                 selected: model.config.accent == "artwork", label: model.t("Artwork")) {
                        model.config.accent = "artwork"
                    }
                    ForEach([("mint", Color(red: 0.57, green: 0.84, blue: 0.70)), ("blue", Color(red: 0.45, green: 0.66, blue: 1)),
                             ("rose", Color(red: 1, green: 0.55, blue: 0.68)), ("gold", Color(red: 1, green: 0.8, blue: 0.4))],
                            id: \.0) { name, color in
                        AccentSwatch(color: color, selected: model.config.accent == name,
                                     label: model.t(name.capitalized)) { model.config.accent = name }
                    }
                    ColorPicker(model.t("Custom color"), selection: Binding(
                        get: { Color(nsColor: NSColor(hex: model.config.customAccent) ?? .white) },
                        set: {
                            model.config.customAccent = NSColor($0).hex
                            model.config.accent = "custom"
                        }), supportsOpacity: false)
                        .labelsHidden()
                }
            }
            Section(model.t("Material")) {
                Toggle(model.t("Artwork glow"), isOn: $model.config.ambient)
                if model.config.ambient {
                    Slider(value: $model.config.ambientIntensity, in: 0.1...1) { Text(model.t("Glow intensity")) }
                    Toggle(isOn: $model.config.ambientMotion) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.t("Animated glow"))
                            Text(model.t("Moves while music plays, only when plugged in. Uses more energy."))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                if model.config.theme != "contrast" && model.config.theme != "minimal" {
                    Slider(value: $model.config.reflections, in: 0...1) { Text(model.t("Reflections")) }
                }
                Slider(value: $model.config.opacity, in: 0.3...1) { Text(model.t("Opacity")) }
                if model.config.theme == "glass" && model.config.liquid {
                    Slider(value: intBinding(\.liquidRadius), in: 12...48, step: 1) { Text(model.t("Corners")) }
                } else if model.config.theme != "minimal" {
                    Slider(value: intBinding(\.cornerRadius), in: 0...24, step: 1) { Text(model.t("Corners")) }
                }
            }
            Section(model.t("Overlay")) {
                Toggle(model.t("Artwork"), isOn: $model.config.showArtwork)
                Toggle(model.t("Playback controls"), isOn: $model.config.showControls)
                if model.config.showControls {
                    Toggle(model.t("Show controls only on hover"), isOn: $model.config.hoverControls)
                }
                Toggle(model.t("Progress bar"), isOn: $model.config.showProgress)
                Toggle(model.t("Neighboring lines"), isOn: $model.config.showContext)
                Toggle(model.t("Lyrics only"), isOn: $model.config.lyricsOnly)
            }
            Section(model.t("Animations")) {
                Toggle(model.t("Animations"), isOn: $model.config.animations)
                Slider(value: intBinding(\.lineSpacing), in: 4...20, step: 1) { Text(model.t("Line spacing")) }
                Slider(value: intBinding(\.transitionMs), in: 100...600, step: 20) { Text(model.t("Transition (ms)")) }
                Slider(value: $model.config.secondaryOpacity, in: 0.1...0.75) { Text(model.t("Secondary opacity")) }
            }
            Section {
                Button(model.t("Reset appearance"), role: .destructive) { model.config.resetAppearance() }
            }
        }
    }

    private func intBinding(_ path: WritableKeyPath<Config, Int>) -> Binding<Double> {
        Binding(get: { Double(model.config[keyPath: path]) },
                set: { model.config[keyPath: path] = Int($0.rounded()) })
    }
}

private struct StyleCard: View {
    let title: String
    let theme: String
    let liquid: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    LinearGradient(colors: [.pink, .orange, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
                    preview
                        .padding(.horizontal, 10)
                        .padding(.vertical, 14)
                }
                .frame(height: 62)
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                Text(title).font(.caption.weight(.medium))
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var preview: some View {
        let label = Text("♪ Lyrics").font(.system(size: 12, weight: .bold))
        switch theme {
        case "glass" where liquid:
            label.foregroundStyle(.white).shadow(radius: 2).frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.clear, in: .rect(cornerRadius: 10))
        case "glass":
            label.frame(maxWidth: .infinity, maxHeight: .infinity).glassEffect(.regular, in: .rect(cornerRadius: 10))
        case "dark":
            label.foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.regular.tint(.black.opacity(0.5)), in: .rect(cornerRadius: 10))
        case "light":
            label.foregroundStyle(.black).frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.regular.tint(.white.opacity(0.6)), in: .rect(cornerRadius: 10))
        case "contrast":
            label.foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black, in: .rect(cornerRadius: 10))
        default:
            label.foregroundStyle(.white).shadow(color: .black, radius: 3).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct AccentSwatch: View {
    let color: Color
    var symbol: String?
    let selected: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(color.gradient)
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.6))
                }
            }
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(.primary.opacity(selected ? 0.9 : 0), lineWidth: 2).padding(-4))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct BehaviorPane: View {
    @Bindable var model: AppModel

    private var anchor: Binding<String> {
        Binding(get: { model.config.freePosition ? "free" : model.config.bottom ? "bottom" : "top" },
                set: { value in
                    model.config.freePosition = value == "free"
                    model.config.bottom = value == "bottom"
                })
    }

    var body: some View {
        Form {
            Section(model.t("Position")) {
                Picker(model.t("Position"), selection: anchor) {
                    Text(model.t("Top")).tag("top")
                    Text(model.t("Bottom")).tag("bottom")
                    Text(model.t("Free")).tag("free")
                }
                .pickerStyle(.segmented)
                Picker(model.t("Monitor"), selection: $model.config.monitor) {
                    Text(model.t("Automatic")).tag("")
                    ForEach(NSScreen.screens, id: \.localizedName) { Text($0.localizedName).tag($0.localizedName) }
                }
                if !model.config.freePosition {
                    Slider(value: Binding(get: { Double(model.config.margin) },
                                          set: { model.config.margin = Int($0) }), in: 0...240, step: 2) {
                        Text(model.t("Edge distance"))
                    }
                }
                Toggle(model.t("Lock position"), isOn: $model.config.lockPosition)
                Button(model.t("Reset position")) {
                    model.config.freePosition = false
                    model.config.bottom = false
                    model.config.margin = 16
                    model.config.monitor = ""
                }
                Text(model.t("Drag the overlay anywhere to place it freely."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section(model.t("Visibility")) {
                Toggle(model.t("Hide when idle"), isOn: $model.config.hideIdle)
                Toggle(model.t("Hide when paused"), isOn: $model.config.hidePaused)
                Toggle(model.t("Show on all Spaces and over full-screen apps"), isOn: $model.config.allSpaces)
                Toggle(model.t("Hide from screenshots and screen sharing"), isOn: $model.config.hideFromCapture)
            }
            Section(model.t("While gaming")) {
                Toggle(model.t("Click through"), isOn: $model.config.clickThrough)
                Text(model.t("Clicks pass through the overlay. Turn it off from the menu bar or with the shortcut."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct LyricsPane: View {
    @Bindable var model: AppModel
    @State private var cacheSize = ""

    var body: some View {
        Form {
            Section {
                LabeledContent(model.t("Lyric offset (ms)")) {
                    HStack {
                        Slider(value: Binding(get: { Double(model.config.lyricOffsetMs) },
                                              set: { model.config.lyricOffsetMs = Int($0) }),
                               in: -3000...3000, step: 50)
                            .frame(width: 220)
                        TextField("", value: $model.config.lyricOffsetMs, format: .number)
                            .frame(width: 64)
                            .multilineTextAlignment(.trailing)
                    }
                }
                Text(model.t("Milliseconds; positive advances lyrics")).font(.callout).foregroundStyle(.secondary)
                Button(model.t("Search again")) { model.loadLyrics(force: true) }
                    .disabled(model.snapshot.track.isEmpty)
            }
            Section(model.t("Sources")) {
                LabeledContent("LRCLIB", value: model.t("Always"))
                Toggle(model.t("Also search NetEase"), isOn: $model.config.sourceNetease)
                Toggle(model.t("Also search Kugou"), isOn: $model.config.sourceKugou)
                Toggle(model.t("Unsynced lyrics from lyrics.ovh as a last resort"), isOn: $model.config.sourceLyricsOvh)
                Text(model.t("NetEase and Kugou are asked only when LRCLIB has no synced lyrics. They receive the title and artist; their servers are in China."))
                    .font(.callout).foregroundStyle(.secondary)
                if !model.lyricSource.isEmpty {
                    LabeledContent(model.t("Current source"), value: model.lyricSource)
                }
            }
            Section(model.t("Cache")) {
                LabeledContent(model.t("Size"), value: cacheSize)
                Button(model.t("Clear cache"), role: .destructive) {
                    try? FileManager.default.removeItem(at: DiskCache.root)
                    measure()
                }
            }
        }
        .onAppear(perform: measure)
    }

    private func measure() {
        let files = FileManager.default.enumerator(at: DiskCache.root, includingPropertiesForKeys: [.fileSizeKey])
        var total = 0
        while let url = files?.nextObject() as? URL {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        cacheSize = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
    }
}

private struct ShortcutsPane: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section(model.t("Global shortcuts")) {
                ShortcutRow(model: model, title: model.t("Show / hide"), path: \.toggle)
                ShortcutRow(model: model, title: model.t("Full lyrics"), path: \.lyrics)
                ShortcutRow(model: model, title: model.t("Open settings"), path: \.settings)
                ShortcutRow(model: model, title: model.t("Game mode"), path: \.game)
            }
            Section(model.t("Playback")) {
                ShortcutRow(model: model, title: model.t("Play / pause"), path: \.playPause)
                ShortcutRow(model: model, title: model.t("Previous"), path: \.previous)
                ShortcutRow(model: model, title: model.t("Next"), path: \.next)
            }
            if !model.shortcutFailures.isEmpty {
                Section {
                    Label(model.t("Already used by another app:") + " "
                          + model.shortcutFailures.map(KeyCombo.display).joined(separator: ", "),
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                Text(model.t("Click a shortcut and press the new keys. Delete clears it, Escape cancels."))
                    .font(.callout).foregroundStyle(.secondary)
                Button(model.t("Reset")) { model.config.shortcuts = Config.Shortcuts() }
            }
        }
    }
}

private struct ShortcutRow: View {
    @Bindable var model: AppModel
    let title: String
    let path: WritableKeyPath<Config.Shortcuts, String>

    var body: some View {
        LabeledContent(title) {
            ShortcutRecorder(model: model, value: Binding(
                get: { model.config.shortcuts[keyPath: path] },
                set: { model.config.shortcuts[keyPath: path] = $0 }))
        }
    }
}

struct ShortcutRecorder: View {
    let model: AppModel
    @Binding var value: String
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? model.t("Press keys…") : value.isEmpty ? "—" : KeyCombo.display(value))
                .font(.system(.body, design: .rounded).weight(.medium))
                .frame(minWidth: 96)
        }
        .buttonStyle(.glass)
        .tint(recording ? .accentColor : nil)
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        model.recordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case 53: stop()
            case 51, 117: value = ""; stop()
            default:
                let combo = KeyCombo(keyCode: UInt32(event.keyCode), modifiers: event.modifierFlags)
                let isFunctionKey = (combo.keyName ?? "").hasPrefix("F") && (combo.keyName ?? "").count > 1
                if let text = combo.text, !combo.modifiers.isEmpty || isFunctionKey {
                    value = text
                    stop()
                }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            model.recordingShortcut = false
        }
    }
}

private struct AboutPane: View {
    @Bindable var model: AppModel
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Vitrilyr").font(.title2.bold())
                        Text("\(model.t("Version")) \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0")")
                            .foregroundStyle(.secondary)
                        Link("github.com/paulneja/vitrilyr", destination: URL(string: "https://github.com/paulneja/vitrilyr")!)
                    }
                }
                .padding(.vertical, 6)
            }
            Section(model.t("Settings file")) {
                HStack {
                    Button(model.t("Export settings")) { export() }
                    Button(model.t("Import settings")) { importFile() }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            }
            Section {
                Button(model.t("Restore access")) { model.recover() }
                Button(model.t("Quit Vitrilyr"), role: .destructive) { NSApp.terminate(nil) }
            }
            Section {
                Text(model.t("Lyrics come from LRCLIB and, optionally, NetEase and Kugou. No account, no telemetry."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "vitrilyr-settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.exportSettings(to: url)
            message = model.t("Settings exported")
        } catch { message = error.localizedDescription }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.importSettings(from: url)
            message = nil
        } catch { message = error.localizedDescription }
    }
}

