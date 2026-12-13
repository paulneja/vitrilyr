import CryptoKit
import Foundation

public enum DiskCache {
    public static func key(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    public static var root: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Vitrilyr", isDirectory: true)
    }

    public static func read(_ url: URL, max: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: max + 1), data.count <= max else { return nil }
        return data
    }

    public static func write(_ url: URL, _ data: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public static func evict(_ directory: URL, max: Int) throws {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
            .compactMap { url -> (Date, Int, URL)? in
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true else { return nil }
                return (values.contentModificationDate ?? .distantPast, values.fileSize ?? 0, url)
            }
            .sorted { $0.0 < $1.0 }
        var total = entries.reduce(0) { $0 + $1.1 }
        for (_, size, url) in entries where total > max {
            try FileManager.default.removeItem(at: url)
            total -= size
        }
    }

    public static func evictLater(_ directory: URL, max: Int) {
        Task.detached(priority: .background) { try? evict(directory, max: max) }
    }
}
