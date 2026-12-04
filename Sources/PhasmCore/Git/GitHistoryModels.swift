import Foundation

public struct GitCommitSummary: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { hash }
    public let hash: String
    public let shortHash: String
    public let authorName: String
    public let authorEmail: String
    public let date: Date
    public let relativeDate: String
    public let subject: String
    public let fullMessage: String
    public let refs: [String]
    public let parentHashes: [String]

    public var isMerge: Bool { parentHashes.count > 1 }

    public init(
        hash: String,
        shortHash: String,
        authorName: String,
        authorEmail: String,
        date: Date,
        relativeDate: String,
        subject: String,
        fullMessage: String? = nil,
        refs: [String] = [],
        parentHashes: [String] = []
    ) {
        self.hash = hash
        self.shortHash = shortHash
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.date = date
        self.relativeDate = relativeDate
        self.subject = subject
        self.fullMessage = fullMessage ?? subject
        self.refs = refs
        self.parentHashes = parentHashes
    }
}

public struct GitCommitFileChange: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { "\(status.rawValue):\(path)" }
    public let path: String
    public let previousPath: String?
    public let status: GitFileChangeKind

    public init(path: String, previousPath: String? = nil, status: GitFileChangeKind) {
        self.path = path
        self.previousPath = previousPath
        self.status = status
    }
}

public struct GitPushPreview: Sendable, Equatable, Hashable {
    public let branch: String
    public let remote: String
    public let remoteBranch: String
    public let hasUpstream: Bool
    public let baseRef: String?
    public let commits: [GitCommitSummary]
    public let aggregateFiles: [GitCommitFileChange]

    public var targetDisplayName: String {
        "\(remote)/\(remoteBranch)"
    }

    public init(
        branch: String,
        remote: String,
        remoteBranch: String,
        hasUpstream: Bool,
        baseRef: String?,
        commits: [GitCommitSummary],
        aggregateFiles: [GitCommitFileChange]
    ) {
        self.branch = branch
        self.remote = remote
        self.remoteBranch = remoteBranch
        self.hasUpstream = hasUpstream
        self.baseRef = baseRef
        self.commits = commits
        self.aggregateFiles = aggregateFiles
    }
}

public struct GitBlameLine: Sendable, Equatable, Hashable {
    public let hash: String
    public let shortHash: String
    public let authorName: String
    public let authorEmail: String?
    public let authorDate: Date?
    public let summary: String
    public let lineNumber: Int
    public let originalLineNumber: Int
    public let filename: String?
    public let isUncommitted: Bool

    public init(
        hash: String,
        shortHash: String,
        authorName: String,
        authorEmail: String?,
        authorDate: Date?,
        summary: String,
        lineNumber: Int,
        originalLineNumber: Int,
        filename: String?,
        isUncommitted: Bool
    ) {
        self.hash = hash
        self.shortHash = shortHash
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.authorDate = authorDate
        self.summary = summary
        self.lineNumber = lineNumber
        self.originalLineNumber = originalLineNumber
        self.filename = filename
        self.isUncommitted = isUncommitted
    }
}

public enum GitHistoryParser {
    public static let logFormat = "%H%x1f%h%x1f%an%x1f%ae%x1f%at%x1f%ar%x1f%s%x1f%D%x1f%P%x1f%B%x1e"

    public static func parseLog(_ output: String) -> [GitCommitSummary] {
        guard !output.isEmpty else { return [] }
        let records = output.split(separator: "\u{1e}", omittingEmptySubsequences: true)
        var results: [GitCommitSummary] = []
        results.reserveCapacity(records.count)

        for rawRecord in records {
            let trimmed = rawRecord.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 7 else { continue }

            let hash = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !hash.isEmpty else { continue }
            let shortHash = fields[1].isEmpty ? String(hash.prefix(7)) : fields[1]
            let authorName = fields[2]
            let authorEmail = fields[3]
            let timestamp = TimeInterval(fields[4]) ?? 0
            let relativeDate = fields[5]
            let subject = fields[6]

            let refsRaw = fields.count > 7 ? fields[7] : ""
            let refs = refsRaw
                .split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let parentsRaw = fields.count > 8 ? fields[8] : ""
            let parentHashes = parentsRaw
                .split(separator: " ")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let fullMessageRaw = fields.count > 9
                ? fields[9...].joined(separator: "\u{1f}").trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            let fullMessage = fullMessageRaw.isEmpty ? subject : fullMessageRaw

            results.append(
                GitCommitSummary(
                    hash: hash,
                    shortHash: shortHash,
                    authorName: authorName,
                    authorEmail: authorEmail,
                    date: Date(timeIntervalSince1970: timestamp),
                    relativeDate: relativeDate,
                    subject: subject,
                    fullMessage: fullMessage,
                    refs: refs,
                    parentHashes: parentHashes
                )
            )
        }
        return results
    }

    public static func parseCommitFiles(_ output: String) -> [GitCommitFileChange] {
        guard !output.isEmpty else { return [] }
        var results: [GitCommitFileChange] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard !line.isEmpty else { continue }
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, let codeChar = parts[0].first else { continue }
            let kind = GitFileChangeKind(porcelainCode: codeChar) ?? .modified

            if (kind == .renamed || kind == .copied), parts.count >= 3 {
                let previousPath = GitStatusParser.unquoteGitPath(parts[1])
                let newPath = GitStatusParser.unquoteGitPath(parts[2])
                results.append(GitCommitFileChange(path: newPath, previousPath: previousPath, status: kind))
            } else {
                let path = GitStatusParser.unquoteGitPath(parts[1])
                results.append(GitCommitFileChange(path: path, previousPath: nil, status: kind))
            }
        }
        return results
    }

    public static func parseBlamePorcelain(_ output: String) -> GitBlameLine? {
        let lines = output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        guard let firstLine = lines.first(where: { !$0.isEmpty }) else { return nil }
        let headerParts = firstLine.split(separator: " ")
        guard headerParts.count >= 3 else { return nil }

        let hash = String(headerParts[0])
        guard hash.count >= 7,
              let originalLine = Int(headerParts[1]),
              let finalLine = Int(headerParts[2])
        else {
            return nil
        }

        var authorName = ""
        var authorEmail: String?
        var authorDate: Date?
        var summary = ""
        var filename: String?

        for line in lines.dropFirst() {
            if line.hasPrefix("\t") {
                break
            }
            if let value = stripPrefix("author ", from: line) {
                authorName = value
            } else if let value = stripPrefix("author-mail ", from: line) {
                let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
                authorEmail = trimmed.isEmpty ? nil : trimmed
            } else if let value = stripPrefix("author-time ", from: line),
                      let timestamp = TimeInterval(value.trimmingCharacters(in: .whitespaces)) {
                authorDate = Date(timeIntervalSince1970: timestamp)
            } else if let value = stripPrefix("summary ", from: line) {
                summary = value
            } else if let value = stripPrefix("filename ", from: line) {
                filename = GitStatusParser.unquoteGitPath(value)
            }
        }

        let isUncommitted = !hash.isEmpty && hash.allSatisfy { $0 == "0" }
        let shortHash = String(hash.prefix(7))

        return GitBlameLine(
            hash: hash,
            shortHash: shortHash,
            authorName: authorName,
            authorEmail: authorEmail,
            authorDate: authorDate,
            summary: summary,
            lineNumber: finalLine,
            originalLineNumber: originalLine,
            filename: filename,
            isUncommitted: isUncommitted
        )
    }

    private static func stripPrefix(_ prefix: String, from line: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        return String(line.dropFirst(prefix.count))
    }
}
