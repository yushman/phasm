import Foundation

public struct GitTurnDiffFile: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { path }
    public let path: String
    public let previousPath: String?
    public let status: GitFileChangeKind
    public let additions: Int
    public let deletions: Int
    public let isBinary: Bool

    public init(
        path: String,
        previousPath: String? = nil,
        status: GitFileChangeKind,
        additions: Int = 0,
        deletions: Int = 0,
        isBinary: Bool = false
    ) {
        self.path = path
        self.previousPath = previousPath
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.isBinary = isBinary
    }
}

public struct GitTurnSnapshot: Sendable, Equatable {
    public let baselineTreeSHA: String
    public let afterTreeSHA: String
    public let files: [GitTurnDiffFile]
    public let isInProgress: Bool

    public var isEmpty: Bool { files.isEmpty }
    public var totalAdditions: Int { files.reduce(0) { $0 + $1.additions } }
    public var totalDeletions: Int { files.reduce(0) { $0 + $1.deletions } }

    public init(
        baselineTreeSHA: String,
        afterTreeSHA: String,
        files: [GitTurnDiffFile],
        isInProgress: Bool = false
    ) {
        self.baselineTreeSHA = baselineTreeSHA
        self.afterTreeSHA = afterTreeSHA
        self.files = files
        self.isInProgress = isInProgress
    }

    public func neighbors(for path: String) -> (previous: GitTurnDiffFile?, next: GitTurnDiffFile?) {
        guard let index = files.firstIndex(where: { $0.path == path }) else {
            return (nil, nil)
        }
        let previous = index > 0 ? files[index - 1] : nil
        let next = index + 1 < files.count ? files[index + 1] : nil
        return (previous, next)
    }

    public func adjacentFile(for path: String, delta: Int) -> GitTurnDiffFile? {
        guard delta != 0,
              let index = files.firstIndex(where: { $0.path == path })
        else {
            return nil
        }
        let targetIndex = index + delta
        guard files.indices.contains(targetIndex) else { return nil }
        return files[targetIndex]
    }
}

public enum GitTurnDiffParser {
    public static func parse(nameStatusZ: String, numstatZ: String) -> [GitTurnDiffFile] {
        let statsByPath = parseNumstatZ(numstatZ)
        let tokens = nameStatusZ.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var result: [GitTurnDiffFile] = []
        var i = 0

        while i < tokens.count {
            let statusToken = tokens[i]
            if statusToken.isEmpty {
                i += 1
                continue
            }
            let code = statusToken.first ?? "M"
            if (code == "R" || code == "C"), i + 2 < tokens.count {
                let oldPath = tokens[i + 1]
                let newPath = tokens[i + 2]
                let stat = statsByPath[newPath]
                result.append(
                    GitTurnDiffFile(
                        path: newPath,
                        previousPath: oldPath,
                        status: code == "R" ? .renamed : .copied,
                        additions: stat?.additions ?? 0,
                        deletions: stat?.deletions ?? 0,
                        isBinary: stat?.isBinary ?? false
                    )
                )
                i += 3
            } else if i + 1 < tokens.count {
                let path = tokens[i + 1]
                let stat = statsByPath[path]
                result.append(
                    GitTurnDiffFile(
                        path: path,
                        previousPath: nil,
                        status: mapStatus(code),
                        additions: stat?.additions ?? 0,
                        deletions: stat?.deletions ?? 0,
                        isBinary: stat?.isBinary ?? false
                    )
                )
                i += 2
            } else {
                break
            }
        }

        return result
    }

    private struct NumstatEntry {
        let additions: Int
        let deletions: Int
        let isBinary: Bool
    }

    private static func parseNumstatZ(_ output: String) -> [String: NumstatEntry] {
        let tokens = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var map: [String: NumstatEntry] = [:]
        var i = 0

        while i < tokens.count {
            let token = tokens[i]
            if token.isEmpty {
                i += 1
                continue
            }
            let parts = token.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else {
                i += 1
                continue
            }
            let isBinary = parts[0] == "-" || parts[1] == "-"
            let additions = Int(parts[0]) ?? 0
            let deletions = Int(parts[1]) ?? 0
            let entry = NumstatEntry(additions: additions, deletions: deletions, isBinary: isBinary)

            if parts[2].isEmpty {
                // Rename/copy format under -z: "<add>\t<del>\t\0<oldPath>\0<newPath>\0"
                if i + 2 < tokens.count {
                    let newPath = tokens[i + 2]
                    map[newPath] = entry
                    i += 3
                } else {
                    break
                }
            } else {
                map[String(parts[2])] = entry
                i += 1
            }
        }

        return map
    }

    private static func mapStatus(_ code: Character) -> GitFileChangeKind {
        switch code {
        case "A": return .added
        case "M": return .modified
        case "D": return .deleted
        case "R": return .renamed
        case "C": return .copied
        case "T": return .typeChanged
        case "U": return .unmerged
        default: return .modified
        }
    }
}

public enum WorkspaceTurnDiffAction: Sendable, Equatable {
    case none
    case captureBaseline
    case captureAfter(baselineTreeSHA: String, finalize: Bool)
}

public struct WorkspaceTurnDiffTracker: Sendable, Equatable {
    public private(set) var activeBaselineTreeSHA: String?
    public private(set) var isCapturingBaseline: Bool = false
    private var pendingCheckpointAfterBaseline: Bool = false
    private var pendingFinalizeAfterBaseline: Bool = false
    public private(set) var lastNonEmptySnapshot: GitTurnSnapshot?

    public init() {}

    public mutating func handleStatusTransition(
        from previousStatus: AgentSessionStatus,
        to newStatus: AgentSessionStatus
    ) -> WorkspaceTurnDiffAction {
        guard previousStatus != newStatus else { return .none }

        switch newStatus {
        case .working:
            if activeBaselineTreeSHA == nil && !isCapturingBaseline {
                isCapturingBaseline = true
                pendingCheckpointAfterBaseline = false
                pendingFinalizeAfterBaseline = false
                return .captureBaseline
            }
            return .none

        case .needsInput:
            if let baseline = activeBaselineTreeSHA {
                return .captureAfter(baselineTreeSHA: baseline, finalize: false)
            }
            if isCapturingBaseline {
                pendingCheckpointAfterBaseline = true
            }
            return .none

        case .done, .error:
            if let baseline = activeBaselineTreeSHA {
                activeBaselineTreeSHA = nil
                pendingCheckpointAfterBaseline = false
                pendingFinalizeAfterBaseline = false
                return .captureAfter(baselineTreeSHA: baseline, finalize: true)
            }
            if isCapturingBaseline {
                pendingFinalizeAfterBaseline = true
                pendingCheckpointAfterBaseline = false
            }
            return .none

        case .idle:
            return .none
        }
    }

    public mutating func completeBaselineCapture(treeSHA: String?) -> WorkspaceTurnDiffAction {
        isCapturingBaseline = false
        let shouldFinalize = pendingFinalizeAfterBaseline
        let shouldCheckpoint = pendingCheckpointAfterBaseline
        pendingFinalizeAfterBaseline = false
        pendingCheckpointAfterBaseline = false

        guard let treeSHA, !treeSHA.isEmpty else {
            return .none
        }

        if shouldFinalize {
            activeBaselineTreeSHA = nil
            return .captureAfter(baselineTreeSHA: treeSHA, finalize: true)
        }

        activeBaselineTreeSHA = treeSHA
        if shouldCheckpoint {
            return .captureAfter(baselineTreeSHA: treeSHA, finalize: false)
        }
        return .none
    }

    public mutating func applyCapturedSnapshot(_ snapshot: GitTurnSnapshot) {
        guard !snapshot.isEmpty else { return }
        lastNonEmptySnapshot = snapshot
    }
}
