import AppKit
import simd

struct Palette: Equatable {
    var colors: [SIMD3<Float>]
    var accent: NSColor

    static let fallback = Palette(
        colors: [SIMD3(0.36, 0.78, 0.62), SIMD3(0.30, 0.45, 0.95), SIMD3(0.85, 0.40, 0.65), SIMD3(0.95, 0.75, 0.35)],
        accent: NSColor(srgbRed: 0.57, green: 0.84, blue: 0.70, alpha: 1))

    static func from(_ image: CGImage) -> Palette {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return .fallback }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        struct Bucket { var sum = SIMD3<Float>(); var weight: Float = 0; var count = 0 }
        var buckets = [Bucket](repeating: Bucket(), count: 12 * 3 + 1)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let rgb = SIMD3(Float(pixels[i]), Float(pixels[i + 1]), Float(pixels[i + 2])) / 255
            let (h, s, l) = hsl(rgb)
            let index = s < 0.12 ? 36 : Int(h * 12) % 12 * 3 + min(Int(l * 3), 2)
            let weight = 0.15 + s * (1 - abs(l - 0.5) * 1.6)
            buckets[index].sum += rgb
            buckets[index].weight += max(weight, 0.05)
            buckets[index].count += 1
        }
        let ranked = buckets.filter { $0.count > 0 }.sorted { $0.weight > $1.weight }
        var colors: [SIMD3<Float>] = ranked.prefix(4).map { $0.sum / Float($0.count) }
        if colors.isEmpty { return .fallback }
        while colors.count < 4 { colors.append(colors[colors.count % max(colors.count, 1)] * 0.8) }
        colors = colors.map { c in
            var (h, s, l) = hsl(c)
            s = min(1, s * 1.25 + 0.05)
            l = min(max(l, 0.38), 0.72)
            return rgb(h, s, l)
        }

        let vivid = ranked.map { $0.sum / Float($0.count) }.max { hsl($0).1 < hsl($1).1 } ?? colors[0]
        var (h, s, l) = hsl(vivid)
        if s < 0.18 { s = 0.0; l = 0.92 } else { s = min(1, max(s, 0.55)); l = min(max(l, 0.66), 0.8) }
        let a = rgb(h, s, l)
        return Palette(colors: colors,
                       accent: NSColor(srgbRed: CGFloat(a.x), green: CGFloat(a.y), blue: CGFloat(a.z), alpha: 1))
    }

    static func hsl(_ c: SIMD3<Float>) -> (Float, Float, Float) {
        let maxV = c.max(), minV = c.min()
        let l = (maxV + minV) / 2
        guard maxV != minV else { return (0, 0, l) }
        let d = maxV - minV
        let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
        var h: Float
        if maxV == c.x { h = (c.y - c.z) / d + (c.y < c.z ? 6 : 0) }
        else if maxV == c.y { h = (c.z - c.x) / d + 2 }
        else { h = (c.x - c.y) / d + 4 }
        h /= 6
        return (h, s, l)
    }

    static func rgb(_ h: Float, _ s: Float, _ l: Float) -> SIMD3<Float> {
        guard s > 0 else { return SIMD3(repeating: l) }
        func channel(_ p: Float, _ q: Float, _ t: Float) -> Float {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        return SIMD3(channel(p, q, h + 1 / 3), channel(p, q, h), channel(p, q, h - 1 / 3))
    }
}
