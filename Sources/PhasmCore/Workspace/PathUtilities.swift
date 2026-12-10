import Foundation

public enum PathUtilities {
    public static func resolvedPath(
        _ url: URL,
        fileManager: FileManager = .default
    ) -> String {
        let standardized = url.standardizedFileURL
        if fileManager.fileExists(atPath: standardized.path) {
            return standardized.resolvingSymlinksInPath().standardizedFileURL.path
        }

        var existing = standardized
        var trailing: [String] = []
        while !fileManager.fileExists(atPath: existing.path) {
            let parent = existing.deletingLastPathComponent().standardizedFileURL
            if parent.path == existing.path {
                break
            }
            trailing.append(existing.lastPathComponent)
            existing = parent
        }
        var resolved = existing.resolvingSymlinksInPath().standardizedFileURL
        for component in trailing.reversed() {
            resolved.appendPathComponent(component)
        }
        return resolved.standardizedFileURL.path
    }

    public static func isSameOrSubpath(_ path: String, of base: String) -> Bool {
        if path == base {
            return true
        }
        return isStrictlyInside(path, directory: base)
    }

    public static func isStrictlyInside(_ candidate: String, directory: String) -> Bool {
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        return candidate.hasPrefix(prefix)
    }

    public static func isStrictlyInside(_ candidate: URL, directory: URL) -> Bool {
        isStrictlyInside(candidate.path, directory: directory.path)
    }

    public static func relativePath(for fileURL: URL, rootURL: URL) -> String? {
        let rootPath = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
        let filePath = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard filePath.hasPrefix(prefix) else { return nil }
        return String(filePath.dropFirst(prefix.count))
    }
}
