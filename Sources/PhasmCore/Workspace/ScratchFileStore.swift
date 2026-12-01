import Foundation

public struct ScratchFileItem: Identifiable, Sendable, Equatable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let modifiedAt: Date

    public init(url: URL, name: String, modifiedAt: Date) {
        self.url = url
        self.name = name
        self.modifiedAt = modifiedAt
    }
}

public enum ScratchFileStore {
    public static let defaultTTL: TimeInterval = 30 * 24 * 60 * 60
    private static let ioQueue = DispatchQueue(label: "dev.phasm.scratch-file-store", qos: .utility)

    public static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Phasm", isDirectory: true)
            .appendingPathComponent("scratches", isDirectory: true)
            .standardizedFileURL
    }

    public static func isScratchFile(
        _ url: URL,
        directory: URL = defaultDirectory(),
        fileManager: FileManager = .default
    ) -> Bool {
        FileTreeOperations.isContained(url, in: directory, fileManager: fileManager)
    }

    public static func createScratchFile(
        in directory: URL = defaultDirectory(),
        fileManager: FileManager = .default
    ) throws -> URL {
        let dir = directory.standardizedFileURL
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        var index = 1
        while true {
            let candidate = dir.appendingPathComponent("scratch-\(index).txt").standardizedFileURL
            if !fileManager.fileExists(atPath: candidate.path) {
                try Data().write(to: candidate, options: .atomic)
                return candidate
            }
            index += 1
        }
    }

    public static func listScratchFiles(
        in directory: URL = defaultDirectory(),
        fileManager: FileManager = .default
    ) -> [ScratchFileItem] {
        let dir = directory.standardizedFileURL
        guard let urls = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [ScratchFileItem] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }
            let modified = values?.contentModificationDate ?? .distantPast
            let standardized = url.standardizedFileURL
            items.append(ScratchFileItem(
                url: standardized,
                name: standardized.lastPathComponent,
                modifiedAt: modified
            ))
        }

        items.sort { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt {
                return lhs.modifiedAt > rhs.modifiedAt
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return items
    }

    @discardableResult
    public static func deleteIfEmpty(
        _ url: URL,
        content: String? = nil,
        directory: URL = defaultDirectory(),
        fileManager: FileManager = .default
    ) -> Bool {
        guard isScratchFile(url, directory: directory, fileManager: fileManager) else {
            return false
        }
        let standardized = url.standardizedFileURL
        guard fileManager.fileExists(atPath: standardized.path) else {
            return false
        }

        let text: String
        if let content {
            text = content
        } else if let diskText = try? String(contentsOf: standardized, encoding: .utf8) {
            text = diskText
        } else {
            return false
        }

        guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        do {
            try fileManager.removeItem(at: standardized)
            return true
        } catch {
            return false
        }
    }

    public static func deleteIfEmptyAsync(
        at url: URL,
        content: String? = nil,
        directory: URL = defaultDirectory()
    ) {
        let standardizedURL = url.standardizedFileURL
        let standardizedDir = directory.standardizedFileURL
        ioQueue.async {
            _ = deleteIfEmpty(
                standardizedURL,
                content: content,
                directory: standardizedDir,
                fileManager: FileManager()
            )
        }
    }

    @discardableResult
    public static func pruneExpired(
        in directory: URL = defaultDirectory(),
        olderThan ttl: TimeInterval = defaultTTL,
        now: Date = Date(),
        excludingOpenURLs: Set<URL> = [],
        fileManager: FileManager = .default
    ) -> [URL] {
        let cutoff = now.addingTimeInterval(-ttl)
        let excludedPaths = Set(excludingOpenURLs.map {
            FileTreeOperations.resolvedPathForContainment($0, fileManager: fileManager)
        })

        var deleted: [URL] = []
        for item in listScratchFiles(in: directory, fileManager: fileManager) {
            guard item.modifiedAt < cutoff else { continue }
            let resolved = FileTreeOperations.resolvedPathForContainment(item.url, fileManager: fileManager)
            guard !excludedPaths.contains(resolved) else { continue }
            if (try? fileManager.removeItem(at: item.url)) != nil {
                deleted.append(item.url)
            }
        }
        return deleted
    }
}
