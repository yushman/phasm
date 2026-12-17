import Foundation

public enum FileTreeCopyPathStyle: Sendable, Equatable {
    case absolutePath
    case relativePath
    case fileName
}

public enum FileTreeOperations {
    public static func uniqueDestinationURL(
        for sourceURL: URL,
        in directory: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let initial = directory.appendingPathComponent(sourceURL.lastPathComponent).standardizedFileURL
        if !fileManager.fileExists(atPath: initial.path) {
            return initial
        }

        var isDirObjC: ObjCBool = false
        let sourceExists = fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirObjC)
        let isDirectory = sourceExists
            ? isDirObjC.boolValue
            : ((try? sourceURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? sourceURL.hasDirectoryPath)

        let baseName: String
        let ext: String
        if isDirectory {
            baseName = sourceURL.lastPathComponent
            ext = ""
        } else {
            baseName = sourceURL.deletingPathExtension().lastPathComponent
            ext = sourceURL.pathExtension
        }

        var index = 1
        while true {
            let suffix = index == 1 ? " copy" : " copy \(index)"
            let candidateName = ext.isEmpty ? "\(baseName)\(suffix)" : "\(baseName)\(suffix).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidateName).standardizedFileURL
            if !fileManager.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
            index += 1
        }
    }

    public static func formatCopyPath(
        _ url: URL,
        style: FileTreeCopyPathStyle,
        rootURL: URL?
    ) -> String {
        let standardized = url.standardizedFileURL
        switch style {
        case .absolutePath:
            return standardized.path
        case .fileName:
            return standardized.lastPathComponent
        case .relativePath:
            guard let rootURL else { return standardized.path }
            if standardized.resolvingSymlinksInPath().path == rootURL.standardizedFileURL.resolvingSymlinksInPath().path {
                return "."
            }
            return PathUtilities.relativePath(for: standardized, rootURL: rootURL) ?? standardized.path
        }
    }

    public static func resolvedPathForContainment(
        _ url: URL,
        fileManager: FileManager = .default
    ) -> String {
        PathUtilities.resolvedPath(url, fileManager: fileManager)
    }

    public static func isContained(
        _ url: URL,
        in rootURL: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        PathUtilities.isStrictlyInside(
            PathUtilities.resolvedPath(url, fileManager: fileManager),
            directory: PathUtilities.resolvedPath(rootURL, fileManager: fileManager)
        )
    }

    public static func scanSubtreeChildren(
        for directoryURLs: [URL],
        ignoredNames: Set<String>,
        maxDepth: Int,
        maxExpanded: Int
    ) -> [URL: [FileTreeNode]] {
        var result: [URL: [FileTreeNode]] = [:]
        var expandedCount = 0

        func visit(_ urls: [URL], depth: Int) {
            guard depth < maxDepth else { return }
            for url in urls {
                guard !Task.isCancelled, expandedCount < maxExpanded else { return }
                let children = FileTreeScanner.scanDirectory(at: url, ignoredNames: ignoredNames)
                result[url] = children
                expandedCount += 1
                let childDirs = children.filter(\.isDirectory).map(\.url)
                if !childDirs.isEmpty {
                    visit(childDirs, depth: depth + 1)
                }
            }
        }

        visit(directoryURLs, depth: 0)
        return result
    }

    public static func scanTree(
        at directoryURL: URL,
        ignoredNames: Set<String>,
        expandedURLs: Set<URL>
    ) -> [FileTreeNode] {
        var nodes = FileTreeScanner.scanDirectory(at: directoryURL, ignoredNames: ignoredNames)
        guard !expandedURLs.isEmpty else { return nodes }
        for index in nodes.indices where nodes[index].isDirectory && expandedURLs.contains(nodes[index].url) {
            if Task.isCancelled { break }
            nodes[index].children = scanTree(
                at: nodes[index].url,
                ignoredNames: ignoredNames,
                expandedURLs: expandedURLs
            )
        }
        return nodes
    }
}
