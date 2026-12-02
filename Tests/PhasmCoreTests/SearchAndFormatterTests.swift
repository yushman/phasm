import Foundation
import Testing
@testable import PhasmCore

@Suite("SearchAndFormatterTests")
struct SearchAndFormatterTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-search-fmt-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("CLIFormatterService reliably captures stdout from fast-exiting formatter and caches login shell PATH")
    func formatterCapturesStdoutAndCachesLoginShellPath() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let fileURL = root.appendingPathComponent("sample.txt")
        let formatter = FormatterPreset(
            id: "fast-cat",
            name: "Fast Cat",
            extensions: ["txt"],
            command: "/bin/cat"
        )

        for index in 0..<25 {
            let input = "formatted-line-\(index)\n"
            let output = try await CLIFormatterService.format(
                text: input,
                fileURL: fileURL,
                workspaceRoot: root,
                formatter: formatter
            )
            #expect(output == input)
        }

        // Verify login shell PATH lookup is cached across calls
        let binDir = root.appendingPathComponent("custom-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let toolURL = binDir.appendingPathComponent("my-cached-tool")
        try "#!/bin/sh\necho ok\n".write(to: toolURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: toolURL.path)

        let counterURL = root.appendingPathComponent("shell-invocations.txt")
        let fakeShellURL = root.appendingPathComponent("fake-shell.sh")
        try """
        #!/bin/sh
        echo hit >> "\(counterURL.path)"
        printf %s "\(binDir.path)"
        """.write(to: fakeShellURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeShellURL.path)

        let env = [
            "SHELL": fakeShellURL.path,
            "PATH": "",
            "HOME": root.path,
        ]

        let first = CLIFormatterService.resolveExecutable(
            command: "my-cached-tool",
            workspaceRoot: root,
            environment: env
        )
        let second = CLIFormatterService.resolveExecutable(
            command: "my-cached-tool",
            workspaceRoot: root,
            environment: env
        )
        #expect(first?.path == toolURL.standardizedFileURL.path)
        #expect(second?.path == toolURL.standardizedFileURL.path)

        let countText = try String(contentsOf: counterURL, encoding: .utf8)
        let invocations = countText.split(whereSeparator: \.isNewline).count
        #expect(invocations == 1)

        // Verify login shell timeout returns nil promptly without hanging
        let slowShellURL = root.appendingPathComponent("slow-shell.sh")
        try "#!/bin/sh\nsleep 5\n".write(to: slowShellURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slowShellURL.path)

        let start = Date()
        let timedOutPath = CLIFormatterService.defaultLoginShellPath(
            environment: ["SHELL": slowShellURL.path, "HOME": root.path],
            timeout: 0.2
        )
        #expect(timedOutPath == nil)
        #expect(Date().timeIntervalSince(start) < 2.0)
    }

    @Test("RipgrepJSONParser computes UTF-16 column after multi-byte characters and RipgrepSearchService handles launch error without hanging")
    func ripgrepComputesUTF16ColumnAndHandlesLaunchError() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        // "привет " = 13 UTF-8 bytes, 7 UTF-16 code units -> 1-based column 8
        // "🚀 " = 5 UTF-8 bytes, 3 UTF-16 code units -> 1-based column 4
        let jsonOutput = """
        {"type":"match","data":{"path":{"text":"src/cyrillic.txt"},"lines":{"text":"привет world\\n"},"line_number":3,"submatches":[{"start":13}]}}
        {"type":"match","data":{"path":{"text":"src/emoji.txt"},"lines":{"text":"🚀 foo\\n"},"line_number":7,"submatches":[{"start":5}]}}
        """

        let matches = RipgrepJSONParser.parse(output: jsonOutput, rootURL: root)
        #expect(matches.count == 2)
        #expect(matches[0].line == 3)
        #expect(matches[0].column == 8)
        #expect(matches[1].line == 7)
        #expect(matches[1].column == 4)

        let service = RipgrepSearchService(executableURL: root.appendingPathComponent("nonexistent-rg"))
        var threw = false
        do {
            _ = try await service.search(query: "hello", in: root)
        } catch {
            threw = true
        }
        #expect(threw)
    }

    private func runGit(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test("RipgrepSearchService falls back to git grep when rg is unavailable")
    func gitGrepFallbackWhenRipgrepUnavailable() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        try runGit(["init"], in: root)
        try runGit(["config", "user.name", "Test User"], in: root)
        try runGit(["config", "user.email", "test@example.com"], in: root)

        try "ignored.txt\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "Needle in ignored file\n".write(to: root.appendingPathComponent("ignored.txt"), atomically: true, encoding: .utf8)

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try "first line\nпривет Needle\n🚀 foo [unclosed\n".write(
            to: srcDir.appendingPathComponent("tracked.txt"),
            atomically: true,
            encoding: .utf8
        )

        let ignoredDir = root.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try "Needle in node_modules\n".write(
            to: ignoredDir.appendingPathComponent("dep.js"),
            atomically: true,
            encoding: .utf8
        )

        try runGit(["add", ".gitignore", "src/tracked.txt"], in: root)
        try runGit(["commit", "-m", "initial"], in: root)

        try "untracked needle here\n".write(
            to: srcDir.appendingPathComponent("untracked.txt"),
            atomically: true,
            encoding: .utf8
        )

        let service = RipgrepSearchService(ripgrepExecutableProvider: { nil })

        let smartCaseLower = try await service.search(query: "needle", in: root)
        let lowerPaths = Set(smartCaseLower.map(\.relativePath))
        #expect(lowerPaths == Set(["src/tracked.txt", "src/untracked.txt"]))
        let trackedMatch = try #require(smartCaseLower.first { $0.relativePath == "src/tracked.txt" })
        #expect(trackedMatch.line == 2)
        #expect(trackedMatch.column == 8)

        let smartCaseUpper = try await service.search(query: "Needle", in: root)
        #expect(smartCaseUpper.count == 1)
        #expect(smartCaseUpper[0].relativePath == "src/tracked.txt")

        let emojiMatches = try await service.search(query: "foo", in: root)
        #expect(emojiMatches.count == 1)
        #expect(emojiMatches[0].line == 3)
        #expect(emojiMatches[0].column == 4)

        let literalFallback = try await service.search(query: "[unclosed", in: root)
        #expect(literalFallback.count == 1)
        #expect(literalFallback[0].relativePath == "src/tracked.txt")
        #expect(literalFallback[0].line == 3)

        let noMatches = try await service.search(query: "does_not_exist_anywhere", in: root)
        #expect(noMatches.isEmpty)
    }

    @Test("RipgrepSearchService falls back to native Swift search when neither rg nor git grep is available")
    func nativeSwiftFallbackInNonGitDirectory() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try "alpha\nпривет Needle\n🚀 needle [broken\nneedle three\n".write(
            to: srcDir.appendingPathComponent("notes.txt"),
            atomically: true,
            encoding: .utf8
        )

        let buildDir = root.appendingPathComponent(".build", isDirectory: true)
        try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)
        try "needle inside build\n".write(
            to: buildDir.appendingPathComponent("artifact.txt"),
            atomically: true,
            encoding: .utf8
        )

        let binaryData = Data([0x6E, 0x65, 0x65, 0x64, 0x6C, 0x65, 0x00, 0xFF])
        try binaryData.write(to: srcDir.appendingPathComponent("blob.bin"))

        let largeData = Data(repeating: 0x61, count: 1_100_000) + Data("needle".utf8)
        try largeData.write(to: srcDir.appendingPathComponent("large.txt"))

        let service = RipgrepSearchService(ripgrepExecutableProvider: { nil })

        let allLower = try await service.search(query: "needle", in: root)
        #expect(allLower.count == 3)
        #expect(allLower.allSatisfy { $0.relativePath == "src/notes.txt" })
        #expect(allLower[0].line == 2)
        #expect(allLower[0].column == 8)
        #expect(allLower[1].line == 3)
        #expect(allLower[1].column == 4)
        #expect(allLower[2].line == 4)
        #expect(allLower[2].column == 1)

        let upperOnly = try await service.search(query: "Needle", in: root)
        #expect(upperOnly.count == 1)
        #expect(upperOnly[0].line == 2)
        #expect(upperOnly[0].column == 8)

        let capped = try await service.search(query: "needle", in: root, maxResults: 2)
        #expect(capped.count == 2)

        let invalidRegex = try await service.search(query: "[broken", in: root)
        #expect(invalidRegex.count == 1)
        #expect(invalidRegex[0].line == 3)
        #expect(invalidRegex[0].matchLength == 7)
    }

    @Test("RipgrepSearchService.parseFileMask normalizes extensions and preserves globs")
    func parseFileMaskNormalization() {
        #expect(RipgrepSearchService.parseFileMask("") == [])
        #expect(RipgrepSearchService.parseFileMask("   ,  \t ") == [])
        #expect(RipgrepSearchService.parseFileMask("*.swift, *.ts") == ["*.swift", "*.ts"])
        #expect(RipgrepSearchService.parseFileMask("swift ts") == ["*.swift", "*.ts"])
        #expect(RipgrepSearchService.parseFileMask(".swift, !*.md, !txt") == ["*.swift", "!*.md", "!*.txt"])
        #expect(RipgrepSearchService.parseFileMask("src/**/*.swift, !*.test.ts, Package.swift") == ["src/**/*.swift", "!*.test.ts", "Package.swift"])
    }

    @Test("RipgrepJSONParser extracts UTF-16 matchLength from submatches")
    func ripgrepJSONParserMatchLength() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        // "привет " = 13 UTF-8 bytes; "мир" = 6 UTF-8 bytes, 3 UTF-16 code units
        let jsonOutput = """
        {"type":"match","data":{"path":{"text":"a.txt"},"lines":{"text":"привет мир!\\n"},"line_number":1,"submatches":[{"start":13,"end":19}]}}
        """
        let matches = RipgrepJSONParser.parse(output: jsonOutput, rootURL: root)
        #expect(matches.count == 1)
        #expect(matches[0].column == 8)
        #expect(matches[0].matchLength == 3)
    }

    @Test("RipgrepSearchService respects caseSensitivity and fileMask across native, git grep, and ripgrep backends")
    func caseSensitivityAndFileMaskAcrossBackends() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try "let token = 1\nlet Token = 2\n".write(
            to: srcDir.appendingPathComponent("app.swift"),
            atomically: true,
            encoding: .utf8
        )
        try "const token = 1;\n".write(
            to: srcDir.appendingPathComponent("app.ts"),
            atomically: true,
            encoding: .utf8
        )
        try "const token = 2;\n".write(
            to: srcDir.appendingPathComponent("app.test.ts"),
            atomically: true,
            encoding: .utf8
        )
        try "# Token docs\n".write(
            to: root.appendingPathComponent("README.md"),
            atomically: true,
            encoding: .utf8
        )

        let ignoredDir = root.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try "const token = 99;\n".write(
            to: ignoredDir.appendingPathComponent("lib.ts"),
            atomically: true,
            encoding: .utf8
        )

        func verify(service: RipgrepSearchService) async throws {
            let sensitiveLower = try await service.search(
                query: "token",
                in: root,
                caseSensitivity: .sensitive
            )
            #expect(sensitiveLower.count == 3)
            #expect(Set(sensitiveLower.map(\.relativePath)) == Set(["src/app.swift", "src/app.ts", "src/app.test.ts"]))

            let insensitiveUpper = try await service.search(
                query: "TOKEN",
                in: root,
                caseSensitivity: .insensitive
            )
            #expect(insensitiveUpper.count == 5)

            let smartUpper = try await service.search(
                query: "Token",
                in: root,
                caseSensitivity: .smart
            )
            #expect(smartUpper.count == 2)
            #expect(Set(smartUpper.map(\.relativePath)) == Set(["src/app.swift", "README.md"]))

            let swiftOnly = try await service.search(
                query: "token",
                in: root,
                caseSensitivity: .insensitive,
                fileMask: "swift"
            )
            #expect(swiftOnly.count == 2)
            #expect(swiftOnly.allSatisfy { $0.relativePath == "src/app.swift" })

            let tsExcludingTests = try await service.search(
                query: "token",
                in: root,
                caseSensitivity: .insensitive,
                fileMask: "*.ts, !*.test.ts"
            )
            #expect(tsExcludingTests.count == 1)
            #expect(tsExcludingTests[0].relativePath == "src/app.ts")

            let excludeMarkdown = try await service.search(
                query: "token",
                in: root,
                caseSensitivity: .insensitive,
                fileMask: "!*.md"
            )
            #expect(!excludeMarkdown.contains { $0.relativePath == "README.md" })
            #expect(excludeMarkdown.count == 4)
        }

        // 1. Native Swift fallback (non-git directory, no rg)
        let nativeService = RipgrepSearchService(ripgrepExecutableProvider: { nil }, gitExecutableURL: nil)
        try await verify(service: nativeService)

        // 2. git grep fallback
        try runGit(["init"], in: root)
        try runGit(["config", "user.name", "Test User"], in: root)
        try runGit(["config", "user.email", "test@example.com"], in: root)
        try runGit(["add", "README.md", "src/app.swift", "src/app.ts", "src/app.test.ts"], in: root)
        try runGit(["commit", "-m", "initial"], in: root)

        let gitService = RipgrepSearchService(ripgrepExecutableProvider: { nil })
        try await verify(service: gitService)

        // 3. ripgrep backend (when rg is installed)
        if let rgURL = RipgrepSearchService.findRipgrepExecutable() {
            let rgService = RipgrepSearchService(executableURL: rgURL)
            try await verify(service: rgService)
        }
    }

    @Test("BinaryFileExtensions identifies binary extensions case-insensitively and ignores source files")
    func binaryFileExtensionsMatching() {
        #expect(BinaryFileExtensions.isBinaryExtension(forPath: "build/App.class"))
        #expect(BinaryFileExtensions.isBinaryExtension(forPath: "libs/guava.JAR"))
        #expect(BinaryFileExtensions.isBinaryExtension(forPath: "assets/logo.Png"))
        #expect(BinaryFileExtensions.isBinaryExtension(for: URL(fileURLWithPath: "/tmp/out/Main.CLASS")))
        #expect(BinaryFileExtensions.isBinaryExtension(for: URL(fileURLWithPath: "/tmp/archive.tar.gz")))
        #expect(BinaryFileExtensions.sortedExcluded == BinaryFileExtensions.defaultExcluded.sorted())

        #expect(!BinaryFileExtensions.isBinaryExtension(forPath: "src/Main.java"))
        #expect(!BinaryFileExtensions.isBinaryExtension(forPath: "Sources/App.swift"))
        #expect(!BinaryFileExtensions.isBinaryExtension(for: URL(fileURLWithPath: "/tmp/Makefile")))
        #expect(!BinaryFileExtensions.isBinaryExtension(forPath: "README"))
    }

    @Test("RipgrepSearchService excludes binary extensions by default and honors excludeBinaries toggle across backends")
    func binaryExclusionAcrossBackends() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try "class NeedleTarget {}\n".write(
            to: srcDir.appendingPathComponent("Main.java"),
            atomically: true,
            encoding: .utf8
        )
        // Plain UTF-8 text in a .class file to isolate extension-based exclusion from NUL-byte detection.
        try "NeedleTarget compiled artifact\n".write(
            to: srcDir.appendingPathComponent("Main.class"),
            atomically: true,
            encoding: .utf8
        )

        func verify(service: RipgrepSearchService) async throws {
            let excluded = try await service.search(query: "NeedleTarget", in: root)
            #expect(excluded.count == 1)
            #expect(excluded[0].relativePath == "src/Main.java")

            let included = try await service.search(
                query: "NeedleTarget",
                in: root,
                excludeBinaries: false
            )
            #expect(Set(included.map(\.relativePath)) == Set(["src/Main.java", "src/Main.class"]))
        }

        // 1. Native Swift fallback
        let nativeService = RipgrepSearchService(ripgrepExecutableProvider: { nil }, gitExecutableURL: nil)
        try await verify(service: nativeService)

        // 2. git grep fallback
        try runGit(["init"], in: root)
        try runGit(["config", "user.name", "Test User"], in: root)
        try runGit(["config", "user.email", "test@example.com"], in: root)
        try runGit(["add", "src/Main.java", "src/Main.class"], in: root)
        try runGit(["commit", "-m", "initial"], in: root)

        let gitService = RipgrepSearchService(ripgrepExecutableProvider: { nil })
        try await verify(service: gitService)

        // 3. ripgrep backend (when rg is installed)
        if let rgURL = RipgrepSearchService.findRipgrepExecutable() {
            let rgService = RipgrepSearchService(executableURL: rgURL)
            try await verify(service: rgService)
        }
    }

    @Test("ProjectFileIndex excludes binary files by default and respects .gitignore in git repos")
    func projectFileIndexGitIgnoreAndBinaryExclusion() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let outDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        try "out/\n*.log\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "class App {}\n".write(to: srcDir.appendingPathComponent("App.java"), atomically: true, encoding: .utf8)
        try "compiled".write(to: srcDir.appendingPathComponent("App.class"), atomically: true, encoding: .utf8)
        try "png".write(to: srcDir.appendingPathComponent("icon.png"), atomically: true, encoding: .utf8)
        try "generated".write(to: outDir.appendingPathComponent("Generated.java"), atomically: true, encoding: .utf8)
        try "log".write(to: root.appendingPathComponent("debug.log"), atomically: true, encoding: .utf8)

        // Non-git fallback: still excludes binaries by default, includes .gitignore-listed files since not a git repo
        let nonGitDefault = ProjectFileIndex.collectFiles(in: root).map(\.relativePath)
        #expect(nonGitDefault.contains("src/App.java"))
        #expect(nonGitDefault.contains("out/Generated.java"))
        #expect(!nonGitDefault.contains("src/App.class"))
        #expect(!nonGitDefault.contains("src/icon.png"))

        let nonGitWithBinaries = ProjectFileIndex.collectFiles(in: root, excludeBinaries: false).map(\.relativePath)
        #expect(nonGitWithBinaries.contains("src/App.class"))
        #expect(nonGitWithBinaries.contains("src/icon.png"))

        // Git repository: respects .gitignore and excludes binaries by default
        try runGit(["init"], in: root)
        try runGit(["config", "user.name", "Test User"], in: root)
        try runGit(["config", "user.email", "test@example.com"], in: root)
        try runGit(["add", ".gitignore", "src/App.java"], in: root)
        try runGit(["commit", "-m", "initial"], in: root)

        let gitDefault = ProjectFileIndex.collectFiles(in: root).map(\.relativePath)
        #expect(gitDefault.contains("src/App.java"))
        #expect(gitDefault.contains(".gitignore"))
        #expect(!gitDefault.contains("src/App.class"))
        #expect(!gitDefault.contains("src/icon.png"))
        #expect(!gitDefault.contains("out/Generated.java"))
        #expect(!gitDefault.contains("debug.log"))

        let gitWithBinaries = ProjectFileIndex.collectFiles(in: root, excludeBinaries: false).map(\.relativePath)
        #expect(gitWithBinaries.contains("src/App.class"))
        #expect(gitWithBinaries.contains("src/icon.png"))
        #expect(!gitWithBinaries.contains("out/Generated.java"))
        #expect(!gitWithBinaries.contains("debug.log"))

        let gitIgnoringGitIgnore = ProjectFileIndex.collectFiles(in: root, respectGitIgnore: false).map(\.relativePath)
        #expect(gitIgnoringGitIgnore.contains("out/Generated.java"))
        #expect(gitIgnoringGitIgnore.contains("debug.log"))
        #expect(!gitIgnoringGitIgnore.contains("src/App.class"))
    }
}
