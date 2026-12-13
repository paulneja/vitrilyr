import Foundation

public struct LyricLine: Equatable, Hashable, Sendable {
    public var timestamp: Int
    public var text: String

    public init(timestamp: Int, text: String) {
        self.timestamp = timestamp
        self.text = text
    }

    public var seconds: Double { Double(timestamp) / 1000 }
}

public enum LRC {
    public static func timestamp(_ value: Substring) -> Int? {
        guard let colon = value.firstIndex(of: ":") else { return nil }
        let minutes = value[..<colon]
        var seconds = value[value.index(after: colon)...]
        var fraction: Substring = ""
        if let dot = seconds.firstIndex(of: ".") {
            fraction = seconds[seconds.index(after: dot)...]
            seconds = seconds[..<dot]
        }
        guard !minutes.isEmpty, minutes.allSatisfy(\.isASCIIDigit),
              seconds.count == 2, seconds.allSatisfy(\.isASCIIDigit),
              fraction.count <= 3, fraction.allSatisfy(\.isASCIIDigit),
              let m = Int(minutes), let s = Int(seconds), s < 60
        else { return nil }
        var ms = 0
        if !fraction.isEmpty {
            guard let f = Int(fraction) else { return nil }
            ms = f * [1, 100, 10, 1][fraction.count]
        }
        let (byMinute, overflow) = m.multipliedReportingOverflow(by: 60_000)
        guard !overflow else { return nil }
        let (total, overflow2) = byMinute.addingReportingOverflow(s * 1000 + ms)
        return overflow2 ? nil : total
    }

    public static func parse(_ source: String) -> [LyricLine] {
        let rows = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let offset = rows.lazy.compactMap { row -> Int? in
            let t = row.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("[offset:"), t.hasSuffix("]") else { return nil }
            return Int(t.dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces))
        }.first ?? 0

        var lines: [LyricLine] = []
        for row in rows {
            var rest = Substring(row.trimmingCharacters(in: .whitespaces))
            while rest.first == "\u{feff}" { rest = rest.dropFirst() }
            var times: [Int] = []
            while rest.first == "[" {
                let tail = rest.dropFirst()
                guard let close = tail.firstIndex(of: "]") else { break }
                if let time = timestamp(tail[..<close]) { times.append(time) }
                rest = tail[tail.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for time in times {
                lines.append(LyricLine(timestamp: max(0, time + offset), text: text))
            }
        }
        lines = lines.enumerated()
            .sorted { ($0.element.timestamp, $0.offset) < ($1.element.timestamp, $1.offset) }
            .map(\.element)
        var merged: [LyricLine] = []
        for line in lines {
            if var last = merged.last, last.timestamp == line.timestamp {
                if !line.text.isEmpty && last.text != line.text {
                    if !last.text.isEmpty { last.text += " / " }
                    last.text += line.text
                    merged[merged.count - 1] = last
                }
            } else {
                merged.append(line)
            }
        }
        return merged
    }

    public static func active(_ lines: [LyricLine], at position: Int) -> Int? {
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].timestamp <= position { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
