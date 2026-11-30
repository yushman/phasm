import Foundation
import XCTest
@testable import PhasmCore

final class ScratchFileStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-scratch-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testCreatesSequentialScratchFilesAndChecksContainment() throws {
        let scratchDir = tempDir.appendingPathComponent("scratches", isDirectory: true)

        let first = try ScratchFileStore.createScratchFile(in: scratchDir)
        let second = try ScratchFileStore.createScratchFile(in: scratchDir)
        let third = try ScratchFileStore.createScratchFile(in: scratchDir)

        XCTAssertEqual(first.lastPathComponent, "scratch-1.txt")
        XCTAssertEqual(second.lastPathComponent, "scratch-2.txt")
        XCTAssertEqual(third.lastPathComponent, "scratch-3.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.path))

        XCTAssertTrue(ScratchFileStore.isScratchFile(first, directory: scratchDir))
        let outside = tempDir.appendingPathComponent("regular.txt")
        XCTAssertFalse(ScratchFileStore.isScratchFile(outside, directory: scratchDir))
    }

    func testListScratchFilesSortedByModifiedDateDescending() throws {
        let scratchDir = tempDir.appendingPathComponent("scratches", isDirectory: true)
        let first = try ScratchFileStore.createScratchFile(in: scratchDir)
        let second = try ScratchFileStore.createScratchFile(in: scratchDir)

        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_700_001_000)
        try FileManager.default.setAttributes([.modificationDate: older], ofItemAtPath: first.path)
        try FileManager.default.setAttributes([.modificationDate: newer], ofItemAtPath: second.path)

        let items = ScratchFileStore.listScratchFiles(in: scratchDir)
        XCTAssertEqual(items.map(\.name), ["scratch-2.txt", "scratch-1.txt"])
    }

    func testDeleteIfEmptyRemovesWhitespaceOnlyScratchAndPreservesNonEmptyAndNonScratch() throws {
        let scratchDir = tempDir.appendingPathComponent("scratches", isDirectory: true)
        let emptyScratch = try ScratchFileStore.createScratchFile(in: scratchDir)
        let whitespaceScratch = try ScratchFileStore.createScratchFile(in: scratchDir)
        let nonEmptyScratch = try ScratchFileStore.createScratchFile(in: scratchDir)

        try "   \n\t  ".write(to: whitespaceScratch, atomically: true, encoding: .utf8)
        try "hello notes".write(to: nonEmptyScratch, atomically: true, encoding: .utf8)

        let regularFile = tempDir.appendingPathComponent("project.txt")
        try "".write(to: regularFile, atomically: true, encoding: .utf8)

        XCTAssertTrue(ScratchFileStore.deleteIfEmpty(emptyScratch, directory: scratchDir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: emptyScratch.path))

        XCTAssertTrue(ScratchFileStore.deleteIfEmpty(whitespaceScratch, directory: scratchDir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: whitespaceScratch.path))

        XCTAssertFalse(ScratchFileStore.deleteIfEmpty(nonEmptyScratch, directory: scratchDir))
        XCTAssertTrue(FileManager.default.fileExists(atPath: nonEmptyScratch.path))

        XCTAssertFalse(ScratchFileStore.deleteIfEmpty(regularFile, directory: scratchDir))
        XCTAssertTrue(FileManager.default.fileExists(atPath: regularFile.path))
    }

    func testPruneExpiredDeletesFilesOlderThanTTLWhileSparingOpenTabs() throws {
        let scratchDir = tempDir.appendingPathComponent("scratches", isDirectory: true)
        let expiredClosed = try ScratchFileStore.createScratchFile(in: scratchDir)
        let expiredOpen = try ScratchFileStore.createScratchFile(in: scratchDir)
        let freshClosed = try ScratchFileStore.createScratchFile(in: scratchDir)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let thirtyOneDaysAgo = now.addingTimeInterval(-31 * 24 * 60 * 60)
        let fiveDaysAgo = now.addingTimeInterval(-5 * 24 * 60 * 60)

        try FileManager.default.setAttributes([.modificationDate: thirtyOneDaysAgo], ofItemAtPath: expiredClosed.path)
        try FileManager.default.setAttributes([.modificationDate: thirtyOneDaysAgo], ofItemAtPath: expiredOpen.path)
        try FileManager.default.setAttributes([.modificationDate: fiveDaysAgo], ofItemAtPath: freshClosed.path)

        let deleted = ScratchFileStore.pruneExpired(
            in: scratchDir,
            olderThan: ScratchFileStore.defaultTTL,
            now: now,
            excludingOpenURLs: [expiredOpen]
        )

        XCTAssertEqual(deleted.map(\.lastPathComponent), [expiredClosed.lastPathComponent])
        XCTAssertFalse(FileManager.default.fileExists(atPath: expiredClosed.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: expiredOpen.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshClosed.path))
    }

    func testDefaultDirectoryLivesUnderApplicationSupportPhasmScratches() {
        let dir = ScratchFileStore.defaultDirectory()
        XCTAssertTrue(dir.path.hasSuffix("/Library/Application Support/Phasm/scratches"))
    }
}
