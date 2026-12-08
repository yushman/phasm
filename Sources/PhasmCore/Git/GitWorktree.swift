import Foundation

public struct GitWorktree: Identifiable, Sendable, Equatable, Hashable {
    public let path: URL
    public let head: String?
    public let branch: String?
    public let isMain: Bool
    public let isBare: Bool
    public let isDetached: Bool
    public let isLocked: Bool
    public let lockReason: String?
    public let isPrunable: Bool
    public let prunableReason: String?

    public init(
        path: URL,
        head: String? = nil,
        branch: String? = nil,
        isMain: Bool = false,
        isBare: Bool = false,
        isDetached: Bool = false,
        isLocked: Bool = false,
        lockReason: String? = nil,
        isPrunable: Bool = false,
        prunableReason: String? = nil
    ) {
        self.path = path.standardizedFileURL
        self.head = head
        self.branch = branch
        self.isMain = isMain
        self.isBare = isBare
        self.isDetached = isDetached
        self.isLocked = isLocked
        self.lockReason = lockReason
        self.isPrunable = isPrunable
        self.prunableReason = prunableReason
    }

    public var id: String { path.standardizedFileURL.path }

    public var displayName: String {
        if let branch = branch?.trimmingCharacters(in: .whitespacesAndNewlines), !branch.isEmpty {
            return branch
        }
        let component = path.lastPathComponent
        if !component.isEmpty {
            return component
        }
        if let head, !head.isEmpty {
            return String(head.prefix(7))
        }
        return path.path
    }
}

public struct WorkspaceWorktreeSummary: Identifiable, Sendable, Equatable, Hashable {
    public let path: URL
    public let branch: String?
    public let head: String?
    public let isDetached: Bool
    public let isLocked: Bool
    public let lockReason: String?
    public let isPrunable: Bool
    public let prunableReason: String?
    public let dirtyCount: Int
    public let ahead: Int
    public let behind: Int

    public init(
        path: URL,
        branch: String? = nil,
        head: String? = nil,
        isDetached: Bool = false,
        isLocked: Bool = false,
        lockReason: String? = nil,
        isPrunable: Bool = false,
        prunableReason: String? = nil,
        dirtyCount: Int = 0,
        ahead: Int = 0,
        behind: Int = 0
    ) {
        self.path = path.standardizedFileURL
        self.branch = branch
        self.head = head
        self.isDetached = isDetached
        self.isLocked = isLocked
        self.lockReason = lockReason
        self.isPrunable = isPrunable
        self.prunableReason = prunableReason
        self.dirtyCount = dirtyCount
        self.ahead = ahead
        self.behind = behind
    }

    public var id: String { path.standardizedFileURL.path }

    public var displayName: String {
        if let branch = branch?.trimmingCharacters(in: .whitespacesAndNewlines), !branch.isEmpty {
            return branch
        }
        let component = path.lastPathComponent
        if !component.isEmpty {
            return component
        }
        if let head, !head.isEmpty {
            return String(head.prefix(7))
        }
        return path.path
    }
}

public enum GitWorktreeParser {
    public static func parse(_ output: String) -> [GitWorktree] {
        var results: [GitWorktree] = []

        var currentPath: String?
        var head: String?
        var branch: String?
        var isBare = false
        var isDetached = false
        var isLocked = false
        var lockReason: String?
        var isPrunable = false
        var prunableReason: String?

        func flush() {
            guard let pathString = currentPath, !pathString.isEmpty else {
                reset()
                return
            }
            let worktree = GitWorktree(
                path: URL(fileURLWithPath: pathString, isDirectory: true),
                head: head,
                branch: branch,
                isMain: results.isEmpty,
                isBare: isBare,
                isDetached: isDetached,
                isLocked: isLocked,
                lockReason: lockReason,
                isPrunable: isPrunable,
                prunableReason: prunableReason
            )
            results.append(worktree)
            reset()
        }

        func reset() {
            currentPath = nil
            head = nil
            branch = nil
            isBare = false
            isDetached = false
            isLocked = false
            lockReason = nil
            isPrunable = false
            prunableReason = nil
        }

        let normalized = output.replacingOccurrences(of: "\r\n", with: "\n")
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.isEmpty {
                flush()
                continue
            }

            if line.hasPrefix("worktree ") {
                if currentPath != nil {
                    flush()
                }
                let rawPath = String(line.dropFirst("worktree ".count))
                currentPath = GitStatusParser.unquoteGitPath(rawPath)
            } else if line.hasPrefix("HEAD ") {
                let value = String(line.dropFirst("HEAD ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                head = value.isEmpty ? nil : value
            } else if line.hasPrefix("branch ") {
                let rawRef = String(line.dropFirst("branch ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if rawRef.hasPrefix("refs/heads/") {
                    let short = String(rawRef.dropFirst("refs/heads/".count))
                    branch = short.isEmpty ? nil : short
                } else {
                    branch = rawRef.isEmpty ? nil : rawRef
                }
            } else if line == "bare" {
                isBare = true
            } else if line == "detached" {
                isDetached = true
            } else if line == "locked" {
                isLocked = true
            } else if line.hasPrefix("locked ") {
                isLocked = true
                let reason = String(line.dropFirst("locked ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                lockReason = reason.isEmpty ? nil : reason
            } else if line == "prunable" {
                isPrunable = true
            } else if line.hasPrefix("prunable ") {
                isPrunable = true
                let reason = String(line.dropFirst("prunable ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                prunableReason = reason.isEmpty ? nil : reason
            }
        }

        flush()
        return results
    }
}

public enum GitWorktreeNaming {
    public static func generatedBranchName(shortID: String? = nil) -> String {
        let candidate = shortID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let id: String
        if let candidate, !candidate.isEmpty {
            id = candidate
        } else {
            id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6)).lowercased()
        }
        return "wt-\(id)"
    }

    public static func resolvedBranchName(from input: String?, fallbackShortID: String? = nil) -> String {
        if let trimmed = input?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return generatedBranchName(shortID: fallbackShortID)
    }

    public static func sanitizeDirectoryName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var sanitized = ""
        sanitized.reserveCapacity(trimmed.count)

        var previousWasDash = false
        for scalar in trimmed.unicodeScalars {
            let isAllowed = (scalar.value >= 0x30 && scalar.value <= 0x39) // 0-9
                || (scalar.value >= 0x41 && scalar.value <= 0x5A) // A-Z
                || (scalar.value >= 0x61 && scalar.value <= 0x7A) // a-z
                || scalar == "." || scalar == "_" || scalar == "-"

            if isAllowed {
                if scalar == "-" {
                    if !previousWasDash {
                        sanitized.append("-")
                        previousWasDash = true
                    }
                } else {
                    sanitized.unicodeScalars.append(scalar)
                    previousWasDash = false
                }
            } else if !previousWasDash {
                sanitized.append("-")
                previousWasDash = true
            }
        }

        let stripSet = CharacterSet(charactersIn: ".-")
        let cleaned = sanitized.trimmingCharacters(in: stripSet)
        return cleaned.isEmpty ? "worktree" : cleaned
    }

    public static func defaultWorktreesContainer(for repoURL: URL) -> URL {
        let standardized = repoURL.standardizedFileURL
        let repoName = standardized.lastPathComponent
        return standardized
            .deletingLastPathComponent()
            .appendingPathComponent("\(repoName)-worktrees", isDirectory: true)
            .standardizedFileURL
    }

    public static func defaultWorktreeURL(for repoURL: URL, branchName: String) -> URL {
        defaultWorktreesContainer(for: repoURL)
            .appendingPathComponent(sanitizeDirectoryName(branchName), isDirectory: true)
            .standardizedFileURL
    }
}
