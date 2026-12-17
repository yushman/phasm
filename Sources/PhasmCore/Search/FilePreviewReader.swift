import Foundation

public enum PreviewLoadError: Error, Equatable, Sendable {
    case tooLarge
    case unreadable

    public var message: String {
        switch self {
        case .tooLarge:
            return "File too large to preview"
        case .unreadable:
            return "Unable to preview file"
        }
    }
}

public enum FilePreviewReader {
    public static func readFileLines(at url: URL, maxBytes: Int) -> Result<[String], PreviewLoadError> {
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let fileSize = values.fileSize,
           fileSize > maxBytes
        {
            return .failure(.tooLarge)
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .failure(.unreadable)
        }
        guard data.count <= maxBytes else {
            return .failure(.tooLarge)
        }
        guard let content = String(data: data, encoding: .utf8) else {
            return .failure(.unreadable)
        }
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        return .success(lines)
    }
}

public struct FileLinesLRUCache: Sendable {
    public let maxEntries: Int
    private var storage: [URL: [String]] = [:]
    private var order: [URL] = []

    public init(maxEntries: Int = 32) {
        self.maxEntries = max(1, maxEntries)
    }

    public var count: Int { storage.count }
    public var isEmpty: Bool { storage.isEmpty }

    public func lines(for url: URL) -> [String]? {
        storage[url]
    }

    public mutating func insert(_ lines: [String], for url: URL) {
        if storage[url] == nil {
            order.append(url)
            while order.count > maxEntries {
                let evicted = order.removeFirst()
                storage.removeValue(forKey: evicted)
            }
        }
        storage[url] = lines
    }

    public mutating func removeAll() {
        storage.removeAll()
        order.removeAll()
    }
}
