import AppKit
import SwiftUI
import VitrilyrCore

struct OverlayStyle: Equatable {
    enum Backdrop: Equatable {
        case glass(NSGlassEffectView.Style, tint: NSColor?)
        case solid(NSColor)
        case none
    }

    var backdrop: Backdrop
    var appearance: NSAppearance.Name?
    var textShadow: Double
    var ambient: Bool
    var cornerRadius: CGFloat
    var windowShadow: Bool

    init(_ config: Config, palette: Palette = .fallback) {
        let r = CGFloat(config.liquid && config.theme == "glass" ? config.liquidRadius : config.cornerRadius)
        cornerRadius = r
        windowShadow = true
        switch config.theme {
        case "dark":
            backdrop = .glass(.regular, tint: NSColor.black.withAlphaComponent(0.55 * config.opacity))
            appearance = .darkAqua
            textShadow = 0
            ambient = config.ambient
        case "light":
            backdrop = .glass(.regular, tint: NSColor.white.withAlphaComponent(0.6 * config.opacity))
            appearance = .aqua
            textShadow = 0
            ambient = config.ambient
        case "contrast":
            backdrop = .solid(NSColor.black.withAlphaComponent(max(config.opacity, 0.92)))
            appearance = .darkAqua
            textShadow = 0
            ambient = false
        case "minimal":
            backdrop = .none
            appearance = .darkAqua
            textShadow = 0.85
            ambient = false
            cornerRadius = 0
            windowShadow = false
        default:
            if config.liquid {
                let c = palette.colors[0] * 0.55
                let tint = NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z),
                                   alpha: 0.10 + 0.22 * config.opacity)
                backdrop = .glass(.clear, tint: config.accent == "artwork" || config.ambient ? tint
                                  : NSColor.black.withAlphaComponent(0.14 * config.opacity))
                appearance = .darkAqua
                textShadow = 0.45
            } else {
                backdrop = .glass(.regular, tint: nil)
                appearance = nil
                textShadow = 0
            }
            ambient = config.ambient
        }
    }

    var isGlass: Bool { if case .glass = backdrop { true } else { false } }
}

enum OverlayMetrics {
    static let padding: CGFloat = 16
    static let header: CGFloat = 48

    static func lineHeight(_ config: Config) -> CGFloat { CGFloat(config.fontSize) * 1.3 }

    static func lyricsHeight(_ config: Config) -> CGFloat {
        let line = lineHeight(config)
        let spacing = CGFloat(config.lineSpacing)
        return config.showContext ? line * 3 + spacing * 2 + line * 0.6 : line * 1.6
    }

    static func size(_ config: Config, expanded: Bool) -> CGSize {
        let width = CGFloat(config.width)
        if expanded && !config.clickThrough {
            let side = max(CGFloat(config.squareSize), 440)
            return config.square ? CGSize(width: side, height: max(side, 520))
                : CGSize(width: max(width, 460), height: 520)
        }
        switch config.layout {
        case "square":
            return CGSize(width: CGFloat(config.squareSize), height: CGFloat(config.squareSize))
        case "line":
            let progress: CGFloat = config.showProgress && !config.lyricsOnly ? 8 : 0
            return CGSize(width: width, height: max(lineHeight(config) + 30, 52) + progress)
        default:
            var height = padding * 2 + lyricsHeight(config)
            if !config.lyricsOnly {
                height += header + 10
                if config.showProgress { height += 22 }
            }
            return CGSize(width: width, height: height)
        }
    }
}

extension Config {
    func font(_ size: CGFloat, weight: Font.Weight) -> Font {
        switch fontFamily {
        case "System": .system(size: size, weight: weight)
        case "Rounded": .system(size: size, weight: weight, design: .rounded)
        case "Serif": .system(size: size, weight: weight, design: .serif)
        case "Mono": .system(size: size, weight: weight, design: .monospaced)
        default: .custom(fontFamily, size: size).weight(weight)
        }
    }
}
