import Foundation

public struct GitCommitDateGroup: Identifiable, Sendable, Equatable {
    public var id: String { title }
    public let title: String
    public let commits: [GitCommitSummary]

    public init(title: String, commits: [GitCommitSummary]) {
        self.title = title
        self.commits = commits
    }
}

public enum GitCommitBadgeKind: String, Sendable, Equatable, Hashable {
    case head
    case merge
    case tag
    case branch
}

public struct GitCommitBadge: Sendable, Equatable, Hashable {
    public let kind: GitCommitBadgeKind
    public let label: String

    public init(kind: GitCommitBadgeKind, label: String) {
        self.kind = kind
        self.label = label
    }
}

public struct GitBranchPillSummary: Sendable, Equatable {
    public let displayName: String
    public let fullName: String
    public let aheadText: String?
    public let behindText: String?
    public let counterText: String?

    public init(
        displayName: String,
        fullName: String,
        aheadText: String?,
        behindText: String?,
        counterText: String?
    ) {
        self.displayName = displayName
        self.fullName = fullName
        self.aheadText = aheadText
        self.behindText = behindText
        self.counterText = counterText
    }
}

public enum GitHistoryGrouping {
    public static func dateGroupTitle(
        for date: Date,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.dateFormat = sameYear ? "MMM d" : "MMM d, yyyy"
        return formatter.string(from: date)
    }

    public static func groupCommitsByDate(
        _ commits: [GitCommitSummary],
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> [GitCommitDateGroup] {
        var order: [Date] = []
        var titlesByDay: [Date: String] = [:]
        var commitsByDay: [Date: [GitCommitSummary]] = [:]

        for commit in commits {
            let day = calendar.startOfDay(for: commit.date)
            if commitsByDay[day] == nil {
                order.append(day)
                titlesByDay[day] = dateGroupTitle(for: commit.date, now: now, calendar: calendar, locale: locale)
                commitsByDay[day] = []
            }
            commitsByDay[day, default: []].append(commit)
        }

        return order.compactMap { day in
            guard let title = titlesByDay[day], let items = commitsByDay[day] else { return nil }
            return GitCommitDateGroup(title: title, commits: items)
        }
    }

    public static func filterCommits(
        _ commits: [GitCommitSummary],
        query: String,
        filesByCommit: [String: [GitCommitFileChange]] = [:]
    ) -> [GitCommitSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return commits }
        let needle = trimmed.lowercased()

        return commits.filter { commit in
            if commit.subject.lowercased().contains(needle)
                || commit.fullMessage.lowercased().contains(needle)
                || commit.authorName.lowercased().contains(needle)
                || commit.authorEmail.lowercased().contains(needle)
                || commit.hash.lowercased().contains(needle)
                || commit.shortHash.lowercased().contains(needle) {
                return true
            }
            if commit.refs.contains(where: { $0.lowercased().contains(needle) }) {
                return true
            }
            if let files = filesByCommit[commit.hash] {
                if files.contains(where: {
                    $0.path.lowercased().contains(needle)
                        || ($0.previousPath?.lowercased().contains(needle) ?? false)
                }) {
                    return true
                }
            }
            return false
        }
    }

    public static func commitBadges(for commit: GitCommitSummary) -> [GitCommitBadge] {
        var badges: [GitCommitBadge] = []
        let isHead = commit.refs.contains { ref in
            ref == "HEAD" || ref.hasPrefix("HEAD -> ")
        }
        if isHead {
            badges.append(GitCommitBadge(kind: .head, label: "HEAD"))
        }
        if commit.isMerge {
            badges.append(GitCommitBadge(kind: .merge, label: "merge"))
        }
        return badges
    }

    public static func buildRows(
        state: GitHistoryViewState,
        filterQuery: String,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> [HistoryRow] {
        let filtered = filterCommits(
            state.commits,
            query: filterQuery,
            filesByCommit: state.commitFilesByHash
        )
        let groups = groupCommitsByDate(filtered, now: now, calendar: calendar, locale: locale)

        var result: [HistoryRow] = []
        for group in groups {
            result.append(.dateHeader(group.title))
            for commit in group.commits {
                let isExpanded = state.expandedCommitHash == commit.hash
                result.append(.commit(commit, isExpanded: isExpanded))
                if isExpanded {
                    result.append(.commitDetails(commit))
                    if let files = state.commitFilesByHash[commit.hash] {
                        if files.isEmpty {
                            result.append(.commitFilesEmpty(commit.hash))
                        } else {
                            for file in files {
                                result.append(.commitFile(commit, file))
                            }
                        }
                    } else if state.loadingCommitFilesHash == commit.hash {
                        result.append(.commitFilesLoading(commit.hash))
                    }
                    result.append(.commitActions(commit))
                }
            }
        }

        if state.hasMore {
            result.append(.loadMore(isLoading: state.isLoading))
        }

        return result
    }
}

public struct GitHistoryViewState: Equatable, Sendable {
    public var commits: [GitCommitSummary]
    public var isLoading: Bool
    public var hasMore: Bool
    public var fileFilterPath: String?
    public var expandedCommitHash: String?
    public var commitFilesByHash: [String: [GitCommitFileChange]]
    public var loadingCommitFilesHash: String?
    public var errorMessage: String?

    public init(
        commits: [GitCommitSummary] = [],
        isLoading: Bool = false,
        hasMore: Bool = false,
        fileFilterPath: String? = nil,
        expandedCommitHash: String? = nil,
        commitFilesByHash: [String: [GitCommitFileChange]] = [:],
        loadingCommitFilesHash: String? = nil,
        errorMessage: String? = nil
    ) {
        self.commits = commits
        self.isLoading = isLoading
        self.hasMore = hasMore
        self.fileFilterPath = fileFilterPath
        self.expandedCommitHash = expandedCommitHash
        self.commitFilesByHash = commitFilesByHash
        self.loadingCommitFilesHash = loadingCommitFilesHash
        self.errorMessage = errorMessage
    }
}

public enum HistoryRow: Equatable, Sendable {
    case dateHeader(String)
    case commit(GitCommitSummary, isExpanded: Bool)
    case commitDetails(GitCommitSummary)
    case commitFilesLoading(String)
    case commitFilesEmpty(String)
    case commitFile(GitCommitSummary, GitCommitFileChange)
    case commitActions(GitCommitSummary)
    case loadMore(isLoading: Bool)

    public static func commitRowIndex(for hash: String, in rows: [HistoryRow]) -> Int? {
        rows.firstIndex { row in
            if case .commit(let commit, _) = row {
                return commit.hash == hash
            }
            return false
        }
    }
}

public enum GitPanelFormatting {
    public static func badgeText(for count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : "\(count)"
    }

    public static func branchPillSummary(
        branch: String?,
        ahead: Int = 0,
        behind: Int = 0,
        maxLength: Int = 24
    ) -> GitBranchPillSummary {
        let trimmed = branch?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fullName = trimmed.isEmpty ? "HEAD" : trimmed
        let displayName = truncateBranchHead(fullName, maxLength: maxLength)
        let aheadText = ahead > 0 ? "↑\(ahead)" : nil
        let behindText = behind > 0 ? "↓\(behind)" : nil
        let parts = [aheadText, behindText].compactMap { $0 }
        let counterText = parts.isEmpty ? nil : parts.joined(separator: " ")

        return GitBranchPillSummary(
            displayName: displayName,
            fullName: fullName,
            aheadText: aheadText,
            behindText: behindText,
            counterText: counterText
        )
    }

    private static func truncateBranchHead(_ name: String, maxLength: Int) -> String {
        let limit = max(2, maxLength)
        guard name.count > limit else { return name }

        if let lastSlash = name.lastIndex(of: "/") {
            let tail = String(name[name.index(after: lastSlash)...])
            if !tail.isEmpty {
                let candidate = "…/\(tail)"
                if candidate.count <= limit {
                    return candidate
                }
            }
        }

        let suffixLength = max(1, limit - 1)
        return "…" + String(name.suffix(suffixLength))
    }
}
