import Foundation
import Testing
@testable import PhasmCore

@Suite("Compare Files")
struct CompareFilesTests {
    private let service = GitService()

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-compare-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("GitService.diffFiles computes unified diff between two files outside a git repository")
    func diffFilesWithDifferencesOutsideGitRepo() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let left = dir.appendingPathComponent("a.txt")
        let right = dir.appendingPathComponent("b.txt")
        try "line 1\nold line\nline 3\n".write(to: left, atomically: true, encoding: .utf8)
        try "line 1\nnew line\nline 3\n".write(to: right, atomically: true, encoding: .utf8)

        let raw = try await service.diffFiles(left: left, right: right)
        let parsed = try #require(GitDiffParser.parseSingle(raw))
        #expect(!parsed.isBinary)
        #expect(parsed.hunks.count == 1)
        let hunk = try #require(parsed.hunks.first)
        #expect(hunk.lines.contains(where: { $0.kind == .deleted && $0.content == "old line" }))
        #expect(hunk.lines.contains(where: { $0.kind == .added && $0.content == "new line" }))
    }

    @Test("GitService.diffFiles returns empty output for identical files outside a git repository")
    func diffFilesIdentical() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let left = dir.appendingPathComponent("same1.txt")
        let right = dir.appendingPathComponent("same2.txt")
        try "identical\ncontent\n".write(to: left, atomically: true, encoding: .utf8)
        try "identical\ncontent\n".write(to: right, atomically: true, encoding: .utf8)

        let raw = try await service.diffFiles(left: left, right: right)
        #expect(raw.isEmpty)
        #expect(GitDiffParser.parseSingle(raw) == nil)
    }

    @Test("GitService.diffFiles detects differing binary files")
    func diffFilesBinary() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let left = dir.appendingPathComponent("bin1.dat")
        let right = dir.appendingPathComponent("bin2.dat")
        try Data([0x00, 0x01, 0x02, 0xFF]).write(to: left)
        try Data([0x00, 0x01, 0x03, 0xFE]).write(to: right)

        let raw = try await service.diffFiles(left: left, right: right)
        let parsed = try #require(GitDiffParser.parseSingle(raw))
        #expect(parsed.isBinary)
        #expect(parsed.hunks.isEmpty)
    }

    @Test("GitService.diffFiles throws when a file is missing")
    func diffFilesMissingThrows() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let existing = dir.appendingPathComponent("exists.txt")
        let missing = dir.appendingPathComponent("missing.txt")
        try "hello\n".write(to: existing, atomically: true, encoding: .utf8)

        await #expect(throws: GitServiceError.self) {
            _ = try await service.diffFiles(left: existing, right: missing)
        }
    }

    @Test("WorkspaceContext opens, deduplicates via symlinks, and swaps compare-files tabs")
    func openDeduplicateAndSwapCompareTab() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let realDir = dir.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        let linkDir = dir.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: realDir)

        let leftReal = realDir.appendingPathComponent("Alpha.swift")
        let rightReal = realDir.appendingPathComponent("Beta.swift")
        try "a".write(to: leftReal, atomically: true, encoding: .utf8)
        try "b".write(to: rightReal, atomically: true, encoding: .utf8)

        let leftLink = linkDir.appendingPathComponent("Alpha.swift")
        let rightLink = linkDir.appendingPathComponent("Beta.swift")

        var context = WorkspaceContext(rootURL: realDir)
        let first = context.openCompareFiles(left: leftReal, right: rightReal)
        #expect(first.title == "Alpha.swift ↔ Beta.swift")
        #expect(first.kind == .compareFiles(left: leftReal.standardizedFileURL, right: rightReal.standardizedFileURL))
        #expect(first.isUnmodifiedClosable)

        let deduplicated = context.openCompareFiles(left: leftLink, right: rightLink)
        #expect(deduplicated.id == first.id)
        #expect(context.activeGroup?.tabs.count == 1)

        let reversed = context.openCompareFiles(left: rightReal, right: leftReal)
        #expect(reversed.id != first.id)
        #expect(reversed.title == "Beta.swift ↔ Alpha.swift")
        #expect(context.activeGroup?.tabs.count == 2)

        let swappedResult = context.swapCompareFiles(tabID: first.id)
        let swapped = try #require(swappedResult)
        #expect(swapped.id == first.id)
        #expect(swapped.kind == .compareFiles(left: rightReal.standardizedFileURL, right: leftReal.standardizedFileURL))
        #expect(swapped.fileURL == leftReal.standardizedFileURL)
        #expect(swapped.title == "Beta.swift ↔ Alpha.swift")
    }

    @Test("WorkspaceContext updates compare-files tabs on rename and closes them on delete")
    func renameAndDeleteCompareTab() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

        let left = sub.appendingPathComponent("OldLeft.swift")
        let right = dir.appendingPathComponent("Right.swift")
        try "l".write(to: left, atomically: true, encoding: .utf8)
        try "r".write(to: right, atomically: true, encoding: .utf8)

        var context = WorkspaceContext(rootURL: dir)
        let tab = context.openCompareFiles(left: left, right: right)

        let renamedLeft = sub.appendingPathComponent("NewLeft.swift")
        let updatedIDs = context.handleRenamedItem(from: left, to: renamedLeft)
        #expect(updatedIDs == [tab.id])
        let afterFileRename = try #require(context.mainPaneRoot.tab(withID: tab.id))
        #expect(afterFileRename.title == "NewLeft.swift ↔ Right.swift")
        #expect(afterFileRename.kind == .compareFiles(left: renamedLeft.standardizedFileURL, right: right.standardizedFileURL))

        let renamedSub = dir.appendingPathComponent("sub2", isDirectory: true)
        let dirUpdatedIDs = context.handleRenamedItem(from: sub, to: renamedSub)
        #expect(dirUpdatedIDs == [tab.id])
        let expectedLeftAfterDirRename = renamedSub.appendingPathComponent("NewLeft.swift").standardizedFileURL
        let afterDirRename = try #require(context.mainPaneRoot.tab(withID: tab.id))
        #expect(afterDirRename.kind == .compareFiles(left: expectedLeftAfterDirRename, right: right.standardizedFileURL))

        let closedIDs = context.handleDeletedItems(at: [right])
        #expect(closedIDs == [tab.id])
        #expect(context.mainPaneRoot.tab(withID: tab.id) == nil)
    }

    @Test("SavedTabItem round-trips compare-files tabs")
    func savedTabItemRoundTrip() throws {
        let root = URL(fileURLWithPath: "/tmp/project")
        let left = root.appendingPathComponent("A.swift")
        let right = root.appendingPathComponent("B.swift")
        let tab = MainTabItem(fileURL: right, kind: .compareFiles(left: left, right: right))

        let saved = try #require(SavedTabItem(tab: tab))
        let encoded = try JSONEncoder().encode(saved)
        let decoded = try JSONDecoder().decode(SavedTabItem.self, from: encoded)
        let restored = decoded.toMainTabItem(workspaceRoot: root)

        #expect(restored.id == tab.id)
        #expect(restored.title == "A.swift ↔ B.swift")
        #expect(restored.kind == .compareFiles(left: left.standardizedFileURL, right: right.standardizedFileURL))
        #expect(restored.fileURL == right.standardizedFileURL)
    }
}
