import Foundation
import Testing
@testable import PhasmCore

@Suite("Git Branch Tree")
struct GitBranchTreeTests {
    @Test("builds Recent (capped 5), Local (/ compacted folders with leaf counts), and Remote (per-remote / trees)")
    func buildsRecentLocalAndRemoteSections() {
        let localBranches = [
            "main",
            "develop",
            "feature/auth/login",
            "feature/auth/logout",
            "feature/ui/sidebar/tabs",
            "fix/crash",
            "extra-1",
            "extra-2",
        ]
        let recentBranches = [
            "feature/auth/login",
            "deleted-branch",
            "main",
            "develop",
            "fix/crash",
            "extra-1",
            "extra-2",
        ]
        let remoteBranches = [
            "origin/HEAD",
            "origin/main",
            "origin/feature/auth/login",
            "upstream/release/v2/hotfix",
        ]

        let rows = GitBranchTreeBuilder.buildRows(
            localBranches: localBranches,
            remoteBranches: remoteBranches,
            recentBranches: recentBranches,
            currentBranch: "feature/auth/login"
        )

        // Recent section: capped at 5, drops deleted-branch, preserves order
        #expect(rows.prefix(6) == [
            .section(key: "section::recent", kind: .recent, title: "Recent", count: 5, isCollapsed: false),
            .branch(fullName: "feature/auth/login", displayName: "feature/auth/login", scope: .recent, depth: 0, isCurrent: true, matchRanges: []),
            .branch(fullName: "main", displayName: "main", scope: .recent, depth: 0, isCurrent: false, matchRanges: []),
            .branch(fullName: "develop", displayName: "develop", scope: .recent, depth: 0, isCurrent: false, matchRanges: []),
            .branch(fullName: "fix/crash", displayName: "fix/crash", scope: .recent, depth: 0, isCurrent: false, matchRanges: []),
            .branch(fullName: "extra-1", displayName: "extra-1", scope: .recent, depth: 0, isCurrent: false, matchRanges: []),
        ])

        // Local section: root branches + compacted folders with accurate leaf counts
        #expect(rows.contains(.section(key: "section::local", kind: .local, title: "Local", count: 8, isCollapsed: false)))
        #expect(rows.contains(.folder(key: "local::feature", scope: .local, displayName: "feature", fullPath: "feature", depth: 0, leafCount: 3, isCollapsed: false)))
        #expect(rows.contains(.folder(key: "local::feature/auth", scope: .local, displayName: "auth", fullPath: "feature/auth", depth: 1, leafCount: 2, isCollapsed: false)))
        #expect(rows.contains(.branch(fullName: "feature/auth/login", displayName: "login", scope: .local, depth: 2, isCurrent: true, matchRanges: [])))
        #expect(rows.contains(.folder(key: "local::feature/ui/sidebar", scope: .local, displayName: "ui/sidebar", fullPath: "feature/ui/sidebar", depth: 1, leafCount: 1, isCollapsed: false)))
        #expect(rows.contains(.branch(fullName: "feature/ui/sidebar/tabs", displayName: "tabs", scope: .local, depth: 2, isCurrent: false, matchRanges: [])))
        #expect(rows.contains(.folder(key: "local::fix", scope: .local, displayName: "fix", fullPath: "fix", depth: 0, leafCount: 1, isCollapsed: false)))

        // Remote section: skips origin/HEAD, keeps origin & upstream as separate depth-0 collapsible folders
        #expect(rows.contains(.section(key: "section::remote", kind: .remote, title: "Remote", count: 3, isCollapsed: false)))
        #expect(rows.contains(.folder(key: "remote::origin", scope: .remote, displayName: "origin", fullPath: "origin", depth: 0, leafCount: 2, isCollapsed: false)))
        #expect(rows.contains(.branch(fullName: "origin/main", displayName: "main", scope: .remote, depth: 1, isCurrent: false, matchRanges: [])))
        #expect(rows.contains(.folder(key: "remote::origin/feature/auth", scope: .remote, displayName: "feature/auth", fullPath: "origin/feature/auth", depth: 1, leafCount: 1, isCollapsed: false)))
        #expect(rows.contains(.branch(fullName: "origin/feature/auth/login", displayName: "login", scope: .remote, depth: 2, isCurrent: false, matchRanges: [])))
        #expect(rows.contains(.folder(key: "remote::upstream", scope: .remote, displayName: "upstream", fullPath: "upstream", depth: 0, leafCount: 1, isCollapsed: false)))
        #expect(rows.contains(.folder(key: "remote::upstream/release/v2", scope: .remote, displayName: "release/v2", fullPath: "upstream/release/v2", depth: 1, leafCount: 1, isCollapsed: false)))
        #expect(rows.contains(.branch(fullName: "upstream/release/v2/hotfix", displayName: "hotfix", scope: .remote, depth: 2, isCurrent: false, matchRanges: [])))
    }

    @Test("collapsing sections and folders hides their descendants")
    func collapsingSectionsAndFolders() {
        let rows = GitBranchTreeBuilder.buildRows(
            localBranches: ["main", "feature/a", "feature/b"],
            remoteBranches: ["origin/main", "origin/feature/a"],
            recentBranches: ["main"],
            currentBranch: "main",
            collapsedKeys: ["section::recent", "local::feature", "remote::origin"]
        )

        #expect(rows == [
            .section(key: "section::recent", kind: .recent, title: "Recent", count: 1, isCollapsed: true),
            .section(key: "section::local", kind: .local, title: "Local", count: 3, isCollapsed: false),
            .branch(fullName: "main", displayName: "main", scope: .local, depth: 0, isCurrent: true, matchRanges: []),
            .folder(key: "local::feature", scope: .local, displayName: "feature", fullPath: "feature", depth: 0, leafCount: 2, isCollapsed: true),
            .section(key: "section::remote", kind: .remote, title: "Remote", count: 2, isCollapsed: false),
            .folder(key: "remote::origin", scope: .remote, displayName: "origin", fullPath: "origin", depth: 0, leafCount: 2, isCollapsed: true),
        ])
    }

    @Test("search flattens local and remote matches with case-insensitive NSRanges and offers create-from-current when empty")
    func searchFlatteningHighlightAndCreateFallback() {
        let local = ["main", "feature/auth", "auth/reauth"]
        let remote = ["origin/main", "origin/feature/auth"]

        // Multi-occurrence case-insensitive match ranges
        let ranges = GitBranchTreeBuilder.matchRanges(in: "auth/ReAuth", query: "AUTH")
        #expect(ranges == [NSRange(location: 0, length: 4), NSRange(location: 7, length: 4)])

        // Flattened search results (local first, then remote, depth 0)
        let matched = GitBranchTreeBuilder.buildRows(
            localBranches: local,
            remoteBranches: remote,
            recentBranches: ["main"],
            currentBranch: "feature/auth",
            query: "  auth "
        )
        #expect(matched == [
            .branch(
                fullName: "auth/reauth",
                displayName: "auth/reauth",
                scope: .local,
                depth: 0,
                isCurrent: false,
                matchRanges: [NSRange(location: 0, length: 4), NSRange(location: 7, length: 4)]
            ),
            .branch(
                fullName: "feature/auth",
                displayName: "feature/auth",
                scope: .local,
                depth: 0,
                isCurrent: true,
                matchRanges: [NSRange(location: 8, length: 4)]
            ),
            .branch(
                fullName: "origin/feature/auth",
                displayName: "origin/feature/auth",
                scope: .remote,
                depth: 0,
                isCurrent: false,
                matchRanges: [NSRange(location: 15, length: 4)]
            ),
        ])

        // Empty search result offers + Create <query> from <current>
        let emptySearch = GitBranchTreeBuilder.buildRows(
            localBranches: local,
            remoteBranches: remote,
            recentBranches: ["main"],
            currentBranch: "feature/auth",
            query: "feature/new-thing"
        )
        #expect(emptySearch == [
            .createBranch(name: "feature/new-thing", baseBranch: "feature/auth"),
        ])

        // Empty repo with no query returns empty
        let emptyRepo = GitBranchTreeBuilder.buildRows(
            localBranches: [],
            remoteBranches: [],
            recentBranches: [],
            currentBranch: nil
        )
        #expect(emptyRepo.isEmpty)
    }
}
