import AppKit
import Carbon.HIToolbox

struct KeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: NSEvent.ModifierFlags

    static let keys: [(String, Int)] = {
        var keys: [(String, Int)] = [
            ("A", kVK_ANSI_A), ("B", kVK_ANSI_B), ("C", kVK_ANSI_C), ("D", kVK_ANSI_D), ("E", kVK_ANSI_E),
            ("F", kVK_ANSI_F), ("G", kVK_ANSI_G), ("H", kVK_ANSI_H), ("I", kVK_ANSI_I), ("J", kVK_ANSI_J),
            ("K", kVK_ANSI_K), ("L", kVK_ANSI_L), ("M", kVK_ANSI_M), ("N", kVK_ANSI_N), ("O", kVK_ANSI_O),
            ("P", kVK_ANSI_P), ("Q", kVK_ANSI_Q), ("R", kVK_ANSI_R), ("S", kVK_ANSI_S), ("T", kVK_ANSI_T),
            ("U", kVK_ANSI_U), ("V", kVK_ANSI_V), ("W", kVK_ANSI_W), ("X", kVK_ANSI_X), ("Y", kVK_ANSI_Y),
            ("Z", kVK_ANSI_Z), ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3),
            ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8),
            ("9", kVK_ANSI_9), ("Space", kVK_Space), ("Return", kVK_Return), ("Tab", kVK_Tab),
            ("Comma", kVK_ANSI_Comma), ("Period", kVK_ANSI_Period), ("Slash", kVK_ANSI_Slash),
            ("Semicolon", kVK_ANSI_Semicolon), ("Quote", kVK_ANSI_Quote), ("Minus", kVK_ANSI_Minus),
            ("Equal", kVK_ANSI_Equal), ("BracketLeft", kVK_ANSI_LeftBracket),
            ("BracketRight", kVK_ANSI_RightBracket), ("Backslash", kVK_ANSI_Backslash), ("Grave", kVK_ANSI_Grave),
            ("Left", kVK_LeftArrow), ("Right", kVK_RightArrow), ("Up", kVK_UpArrow), ("Down", kVK_DownArrow),
            ("Home", kVK_Home), ("End", kVK_End), ("PageUp", kVK_PageUp), ("PageDown", kVK_PageDown),
        ]
        let f = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                 kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        keys += f.enumerated().map { ("F\($0.offset + 1)", $0.element) }
        return keys
    }()

    static let symbols: [String: String] = [
        "Space": "Space", "Return": "↩", "Tab": "⇥", "Comma": ",", "Period": ".", "Slash": "/",
        "Semicolon": ";", "Quote": "'", "Minus": "-", "Equal": "=", "BracketLeft": "[", "BracketRight": "]",
        "Backslash": "\\", "Grave": "`", "Left": "←", "Right": "→", "Up": "↑", "Down": "↓",
        "Home": "↖", "End": "↘", "PageUp": "⇞", "PageDown": "⇟",
    ]

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift])
    }

    init?(_ text: String) {
        let parts = text.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.last, !key.isEmpty else { return nil }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts.dropLast() {
            switch part.lowercased() {
            case "cmd", "command", "super", "meta", "mod": modifiers.insert(.command)
            case "alt", "option", "opt": modifiers.insert(.option)
            case "ctrl", "control": modifiers.insert(.control)
            case "shift": modifiers.insert(.shift)
            default: return nil
            }
        }
        guard let code = Self.keys.first(where: { $0.0.caseInsensitiveCompare(key) == .orderedSame })?.1 else {
            return nil
        }
        self.init(keyCode: UInt32(code), modifiers: modifiers)
    }

    var keyName: String? { Self.keys.first { $0.1 == Int(keyCode) }?.0 }

    var text: String? {
        guard let key = keyName else { return nil }
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("Ctrl") }
        if modifiers.contains(.option) { parts.append("Alt") }
        if modifiers.contains(.shift) { parts.append("Shift") }
        if modifiers.contains(.command) { parts.append("Cmd") }
        return (parts + [key]).joined(separator: "+")
    }

    var display: String {
        var out = ""
        if modifiers.contains(.control) { out += "⌃" }
        if modifiers.contains(.option) { out += "⌥" }
        if modifiers.contains(.shift) { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        let key = keyName ?? "?"
        return out + (Self.symbols[key] ?? key)
    }

    var carbonModifiers: UInt32 {
        var flags: UInt32 = 0
        if modifiers.contains(.command) { flags |= UInt32(cmdKey) }
        if modifiers.contains(.option) { flags |= UInt32(optionKey) }
        if modifiers.contains(.control) { flags |= UInt32(controlKey) }
        if modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }

    static func display(_ text: String) -> String { KeyCombo(text)?.display ?? text }
}

@MainActor
final class HotkeyCenter {
    static let shared = HotkeyCenter()

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let key = id.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotkeyCenter.shared.actions[key]?() } }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    @discardableResult
    func register(_ bindings: [(String, () -> Void)]) -> [String] {
        unregisterAll()
        var failed: [String] = []
        var seen: [String] = []
        for (index, (text, action)) in bindings.enumerated() where !text.isEmpty {
            guard let combo = KeyCombo(text), !seen.contains(text) else {
                failed.append(text)
                continue
            }
            seen.append(text)
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x5654_4C59), id: UInt32(index + 1))
            let status = RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, id,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[UInt32(index + 1)] = action
            } else {
                failed.append(text)
            }
        }
        return failed
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }
}
