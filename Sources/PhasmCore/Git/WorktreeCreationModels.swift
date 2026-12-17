import Foundation

public struct WorktreeCreationRequest: Sendable, Equatable {
    public let branchName: String
    public let worktreeURL: URL
    public let baseBranch: String?
    public let agent: AgentPreset?

    public init(
        branchName: String,
        worktreeURL: URL,
        baseBranch: String?,
        agent: AgentPreset?
    ) {
        self.branchName = branchName
        self.worktreeURL = worktreeURL
        self.baseBranch = baseBranch
        self.agent = agent
    }
}

public struct WorktreePathPreview: Sendable, Equatable {
    public let relativePreview: String
    public let resolvedURL: URL

    public init(relativePreview: String, resolvedURL: URL) {
        self.relativePreview = relativePreview
        self.resolvedURL = resolvedURL
    }
}

public enum WorktreeCreationValidator {
    public static func effectiveBranchName(input: String, defaultBranchName: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultBranchName : trimmed
    }

    public static func isValidBranchName(_ branch: String) -> Bool {
        !branch.isEmpty
            && !branch.hasPrefix("-")
            && branch.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
    }

    public static func targetPathPreview(for repoURL: URL, branchName: String) -> WorktreePathPreview {
        let standardized = repoURL.standardizedFileURL
        let repoName = standardized.lastPathComponent
        let sanitized = GitWorktreeNaming.sanitizeDirectoryName(branchName)
        let resolvedURL = GitWorktreeNaming.defaultWorktreeURL(for: standardized, branchName: branchName)
        return WorktreePathPreview(
            relativePreview: "../\(repoName)-worktrees/\(sanitized)",
            resolvedURL: resolvedURL
        )
    }

    public static func isSelectableBaseBranch(_ branch: String) -> Bool {
        !branch.isEmpty && branch != "(detached)" && branch != "HEAD"
    }

    public static func normalizedBaseBranches(
        currentBranch: String?,
        availableBranches: [String]
    ) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []

        if let trimmedCurrent = currentBranch?.trimmingCharacters(in: .whitespacesAndNewlines),
           isSelectableBaseBranch(trimmedCurrent),
           seen.insert(trimmedCurrent).inserted {
            result.append(trimmedCurrent)
        }

        for branch in availableBranches {
            let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isSelectableBaseBranch(trimmed), seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }

        return result
    }
}
