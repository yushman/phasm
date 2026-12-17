import Foundation

public enum FileTreeCopyPathStyle: Sendable, Equatable {
    case absolutePath
    case relativePath
    case fileName
}

public struct FileTreeGitBadge: Sendable, Equatable {
    public let isDirectoryDot: Bool
    public let statusKind: GitFileChangeKind

    public init(isDirectoryDot: Bool, statusKind: GitFileChangeKind) {
        self.isDirectoryDot = isDirectoryDot
        self.statusKind = statusKind
    }
}

public struct FileTreePasteResult: @unchecked Sendable {
    public let movedPairs: [(URL, URL)]
    public let movedSources: Set<URL>
    public let didMutate: Bool
    public let firstError: Error?

    public init(
        movedPairs: [(URL, URL)],
        movedSources: Set<URL>,
        didMutate: Bool,
        firstError: Error?
    ) {
        self.movedPairs = movedPairs
        self.movedSources = movedSources
        self.didMutate = didMutate
        self.firstError = firstError
    }
}

public struct FileTreeBatchResult: @unchecked Sendable {
    public let didMutate: Bool
    public let firstError: Error?

    public init(didMutate: Bool, firstError: Error?) {
        self.didMutate = didMutate
        self.firstError = firstError
    }
}

public struct FileTreeTrashResult: @unchecked Sendable {
    public let trashedURLs: [URL]
    public let firstError: Error?

    public init(trashedURLs: [URL], firstError: Error?) {
        self.trashedURLs = trashedURLs
        self.firstError = firstError
    }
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

    public static func validatedRelativeSubpath(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else { return nil }
        let cleaned = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty else { return nil }
        let components = cleaned.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return nil
        }
        return cleaned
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

    public static func isStrictlyContained(
        _ url: URL,
        inResolvedRootPath rootPath: String,
        fileManager: FileManager = .default
    ) -> Bool {
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return resolvedPathForContainment(url, fileManager: fileManager).hasPrefix(prefix)
    }

    public static func ancestorDirectories(of directory: URL, rootURL: URL) -> Set<URL> {
        let root = rootURL.standardizedFileURL
        var result: Set<URL> = []
        var cursor = directory.standardizedFileURL
        while cursor != root && cursor.path.hasPrefix(root.path + "/") {
            result.insert(cursor)
            let parent = cursor.deletingLastPathComponent().standardizedFileURL
            if parent == cursor { break }
            cursor = parent
        }
        return result
    }

    public static func deduplicatedTopLevelURLs(_ urls: [URL]) -> [URL] {
        let sorted = urls.sorted { $0.path.count < $1.path.count }
        var result: [URL] = []
        for url in sorted {
            let resolved = url.resolvingSymlinksInPath().path
            let isCovered = result.contains { parent in
                let parentResolved = parent.resolvingSymlinksInPath().path
                let prefix = parentResolved.hasSuffix("/") ? parentResolved : parentResolved + "/"
                return resolved == parentResolved || resolved.hasPrefix(prefix)
            }
            if !isCovered {
                result.append(url)
            }
        }
        return result
    }

    public static func targetDirectory(for firstNode: FileTreeNode?, rootURL: URL?) -> URL? {
        if let firstNode {
            let dir = firstNode.isDirectory ? firstNode.url : firstNode.url.deletingLastPathComponent()
            return dir.standardizedFileURL
        }
        return rootURL?.standardizedFileURL
    }

    public static func invalidPathError(_ message: String) -> NSError {
        NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteInvalidFileNameError,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    public static func validateRename(
        oldURL: URL,
        newName: String,
        resolvedRootPath: String,
        fileManager: FileManager = .default
    ) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed != ".", trimmed != ".." else {
            throw invalidPathError("Name cannot contain '/' or be '.' or '..'.")
        }

        let standardizedOld = oldURL.standardizedFileURL
        let parentDir = standardizedOld.deletingLastPathComponent().standardizedFileURL
        let newURL = parentDir.appendingPathComponent(trimmed).standardizedFileURL
        guard isStrictlyContained(newURL, inResolvedRootPath: resolvedRootPath, fileManager: fileManager) else {
            throw invalidPathError("Renamed item must stay inside the workspace root.")
        }

        if standardizedOld.path.lowercased() != newURL.path.lowercased(),
           fileManager.fileExists(atPath: newURL.path) {
            throw CocoaError(.fileWriteFileExists)
        }
        return newURL
    }

    public static func renameItem(
        at oldURL: URL,
        to newName: String,
        resolvedRootPath: String,
        fileManager: FileManager = .default
    ) throws -> URL {
        let standardizedOld = oldURL.standardizedFileURL
        let newURL = try validateRename(
            oldURL: standardizedOld,
            newName: newName,
            resolvedRootPath: resolvedRootPath,
            fileManager: fileManager
        )
        try fileManager.moveItem(at: standardizedOld, to: newURL)
        return newURL
    }

    public static func planPasteStep(
        sourceURL: URL,
        into destinationDir: URL,
        isMove: Bool,
        fileManager: FileManager = .default
    ) -> URL? {
        let destDir = destinationDir.standardizedFileURL
        let destResolvedPath = destDir.resolvingSymlinksInPath().path
        let sourceResolvedPath = sourceURL.resolvingSymlinksInPath().path
        if sourceResolvedPath == destResolvedPath || destResolvedPath.hasPrefix(sourceResolvedPath + "/") {
            return nil
        }
        if isMove && sourceURL.deletingLastPathComponent().standardizedFileURL == destDir {
            return nil
        }
        return uniqueDestinationURL(for: sourceURL, in: destDir, fileManager: fileManager)
    }

    public static func executePaste(
        sourceURLs: [URL],
        into destinationDir: URL,
        isMove: Bool,
        fileManager: FileManager = .default
    ) -> FileTreePasteResult {
        let destDir = destinationDir.standardizedFileURL
        var movedPairs: [(URL, URL)] = []
        var movedSources: Set<URL> = []
        var didMutate = false
        var firstError: Error?

        for sourceURL in sourceURLs {
            guard let targetURL = planPasteStep(
                sourceURL: sourceURL,
                into: destDir,
                isMove: isMove,
                fileManager: fileManager
            ) else { continue }

            do {
                if isMove {
                    try fileManager.moveItem(at: sourceURL, to: targetURL)
                    movedPairs.append((sourceURL, targetURL))
                    movedSources.insert(sourceURL.standardizedFileURL)
                } else {
                    try fileManager.copyItem(at: sourceURL, to: targetURL)
                }
                didMutate = true
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }

        return FileTreePasteResult(
            movedPairs: movedPairs,
            movedSources: movedSources,
            didMutate: didMutate,
            firstError: firstError
        )
    }

    public static func duplicateItems(
        _ urls: [URL],
        fileManager: FileManager = .default
    ) -> FileTreeBatchResult {
        var didMutate = false
        var firstError: Error?

        for sourceURL in urls {
            let parentDir = sourceURL.deletingLastPathComponent().standardizedFileURL
            let destinationURL = uniqueDestinationURL(for: sourceURL, in: parentDir, fileManager: fileManager)
            do {
                try fileManager.copyItem(at: sourceURL, to: destinationURL)
                didMutate = true
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }

        return FileTreeBatchResult(didMutate: didMutate, firstError: firstError)
    }

    public static func trashItems(
        _ urls: [URL],
        fileManager: FileManager = .default,
        trashOperation: ((URL) throws -> Void)? = nil
    ) -> FileTreeTrashResult {
        var trashedURLs: [URL] = []
        var firstError: Error?

        for url in urls {
            do {
                if let trashOperation {
                    try trashOperation(url)
                } else {
                    try fileManager.trashItem(at: url, resultingItemURL: nil)
                }
                trashedURLs.append(url)
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }

        return FileTreeTrashResult(trashedURLs: trashedURLs, firstError: firstError)
    }

    public static func relativePath(
        forResolvedPath itemPath: String,
        resolvedRootPath: String
    ) -> String? {
        let prefix = resolvedRootPath.hasSuffix("/") ? resolvedRootPath : resolvedRootPath + "/"
        guard itemPath.hasPrefix(prefix) else { return nil }
        return String(itemPath.dropFirst(prefix.count))
    }

    public static func gitBadge(
        forResolvedPath resolvedPath: String,
        isDirectory: Bool,
        resolvedRootPath: String,
        directoryStatusByRelativePath: [String: GitFileChangeKind],
        statusByRelativePath: [String: GitStatusEntry]
    ) -> FileTreeGitBadge? {
        guard let relPath = relativePath(forResolvedPath: resolvedPath, resolvedRootPath: resolvedRootPath) else {
            return nil
        }

        if isDirectory {
            guard let kind = directoryStatusByRelativePath[relPath] else {
                return nil
            }
            return FileTreeGitBadge(isDirectoryDot: true, statusKind: kind)
        }

        guard let entry = statusByRelativePath[relPath],
              let kind = entry.unstagedStatus ?? entry.stagedStatus
        else {
            return nil
        }

        return FileTreeGitBadge(isDirectoryDot: false, statusKind: kind)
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
