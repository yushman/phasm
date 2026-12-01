import Foundation
import Testing
@testable import PhasmCore

@Suite("ProjectSymbolIndex")
struct ProjectSymbolIndexTests {
    private struct SymbolSummary: Equatable {
        let name: String
        let kind: ProjectSymbolKind
        let line: Int?

        init(_ name: String, _ kind: ProjectSymbolKind, line: Int? = nil) {
            self.name = name
            self.kind = kind
            self.line = line
        }
    }

    private let dummyURL = URL(fileURLWithPath: "/tmp/Sample.swift")

    @Test("Extracts Swift types and skips class methods and comments")
    func extractsSwiftSymbols() {
        let source = """
        // class CommentedOut {}
        /* struct BlockCommented {} */
        @MainActor
        public final class WorkspaceController: NSObject {
            class func helper() {}
            class var shared: Int { 0 }
        }
        public struct FileNode: Sendable {}
        indirect enum SyntaxToken { case a }
        protocol ThemeRefreshable {}
        actor IndexingEngine {}
        public typealias Callback = () -> Void
        """

        let symbols = ProjectSymbolIndex.extractSymbols(
            from: source,
            url: dummyURL,
            relativePath: "Sources/Sample.swift",
            fileExtension: "swift"
        )

        #expect(symbols.map { SymbolSummary($0.name, $0.kind, line: $0.line) } == [
            SymbolSummary("WorkspaceController", .class, line: 4),
            SymbolSummary("FileNode", .struct, line: 8),
            SymbolSummary("SyntaxToken", .enum, line: 9),
            SymbolSummary("ThemeRefreshable", .protocol, line: 10),
            SymbolSummary("IndexingEngine", .actor, line: 11),
            SymbolSummary("Callback", .type, line: 12),
        ])
        #expect(symbols[0].column == 20)
    }

    @Test("Extracts TypeScript and JavaScript declarations")
    func extractsTypeScriptSymbols() {
        let source = """
        import type { Foo } from './foo'
        export default class AppRouter {}
        export interface SearchResult { id: string }
        export type SymbolID = string
        export const enum TabKind { All, Classes }
        export type { Foo }
        """

        let symbols = ProjectSymbolIndex.extractSymbols(
            from: source,
            url: URL(fileURLWithPath: "/tmp/router.ts"),
            relativePath: "src/router.ts",
            fileExtension: "ts"
        )

        #expect(symbols.map { SymbolSummary($0.name, $0.kind) } == [
            SymbolSummary("AppRouter", .class),
            SymbolSummary("SearchResult", .interface),
            SymbolSummary("SymbolID", .type),
            SymbolSummary("TabKind", .enum),
        ])
    }

    @Test("Extracts Kotlin, Java, Scala, and C# declarations")
    func extractsJvmAndCSharpSymbols() {
        let kotlinSource = """
        data class UserProfile(val id: String)
        sealed interface LoadState
        enum class Priority { LOW, HIGH }
        object Registry {
            companion object {
                val x = 1
            }
        }
        """
        let kotlinSymbols = ProjectSymbolIndex.extractSymbols(
            from: kotlinSource,
            url: URL(fileURLWithPath: "/tmp/User.kt"),
            relativePath: "src/User.kt",
            fileExtension: "kt"
        )
        #expect(kotlinSymbols.map { SymbolSummary($0.name, $0.kind) } == [
            SymbolSummary("UserProfile", .class),
            SymbolSummary("LoadState", .interface),
            SymbolSummary("Priority", .enum),
            SymbolSummary("Registry", .object),
        ])

        let javaSource = """
        public record Point(int x, int y) {}
        public trait ScalaTrait {}
        public struct CSharpStruct {}
        """
        let jvmSymbols = ProjectSymbolIndex.extractSymbols(
            from: javaSource,
            url: URL(fileURLWithPath: "/tmp/Point.java"),
            relativePath: "src/Point.java",
            fileExtension: "java"
        )
        #expect(jvmSymbols.map { SymbolSummary($0.name, $0.kind) } == [
            SymbolSummary("Point", .record),
            SymbolSummary("ScalaTrait", .trait),
            SymbolSummary("CSharpStruct", .struct),
        ])
    }

    @Test("Extracts Python classes and ignores hash comments")
    func extractsPythonSymbols() {
        let source = """
        # class NotAClass:
        class SearchEngine:
            class NestedIndex:
                pass
        """

        let symbols = ProjectSymbolIndex.extractSymbols(
            from: source,
            url: URL(fileURLWithPath: "/tmp/search.py"),
            relativePath: "search.py",
            fileExtension: "py"
        )

        #expect(symbols.map { SymbolSummary($0.name, $0.kind, line: $0.line) } == [
            SymbolSummary("SearchEngine", .class, line: 2),
            SymbolSummary("NestedIndex", .class, line: 3),
        ])
    }

    @Test("Extracts Go structs, interfaces, and type aliases")
    func extractsGoSymbols() {
        let source = """
        type Server struct {
            Port int
        }
        type Handler interface {
            Serve()
        }
        type UserID string
        """

        let symbols = ProjectSymbolIndex.extractSymbols(
            from: source,
            url: URL(fileURLWithPath: "/tmp/server.go"),
            relativePath: "server.go",
            fileExtension: "go"
        )

        #expect(symbols.map { SymbolSummary($0.name, $0.kind) } == [
            SymbolSummary("Server", .struct),
            SymbolSummary("Handler", .interface),
            SymbolSummary("UserID", .type),
        ])
    }

    @Test("Extracts Rust types including attributed declarations")
    func extractsRustSymbols() {
        let source = """
        #[derive(Debug)] pub struct TokenStream {}
        pub(crate) enum ParseError { Eof }
        pub trait Matcher {}
        pub type ResultCode = i32;
        union RawValue { i: i32, f: f32 }
        """

        let symbols = ProjectSymbolIndex.extractSymbols(
            from: source,
            url: URL(fileURLWithPath: "/tmp/lib.rs"),
            relativePath: "src/lib.rs",
            fileExtension: "rs"
        )

        #expect(symbols.map { SymbolSummary($0.name, $0.kind) } == [
            SymbolSummary("TokenStream", .struct),
            SymbolSummary("ParseError", .enum),
            SymbolSummary("Matcher", .trait),
            SymbolSummary("ResultCode", .type),
            SymbolSummary("RawValue", .union),
        ])
    }

    @Test("Extracts C, C++, and Objective-C types and skips variable declarations")
    func extractsCFamilySymbols() {
        let cppSource = """
        template<typename T> class Buffer : public Base {
        };
        struct Header {
            int size;
        };
        struct Header *ptr = nullptr;
        enum class Color { Red, Blue };
        union Payload { int a; float b; };
        """

        let cppSymbols = ProjectSymbolIndex.extractSymbols(
            from: cppSource,
            url: URL(fileURLWithPath: "/tmp/buffer.hpp"),
            relativePath: "include/buffer.hpp",
            fileExtension: "hpp"
        )
        #expect(cppSymbols.map { SymbolSummary($0.name, $0.kind) } == [
            SymbolSummary("Buffer", .class),
            SymbolSummary("Header", .struct),
            SymbolSummary("Color", .enum),
            SymbolSummary("Payload", .union),
        ])

        let objcSource = """
        @protocol ForwardOnly;
        @interface PhasmWindow : NSWindow
        @end
        @protocol PhasmDelegate <NSObject>
        @end
        """
        let objcSymbols = ProjectSymbolIndex.extractSymbols(
            from: objcSource,
            url: URL(fileURLWithPath: "/tmp/Window.h"),
            relativePath: "Window.h",
            fileExtension: "h"
        )
        #expect(objcSymbols.map { SymbolSummary($0.name, $0.kind) } == [
            SymbolSummary("PhasmWindow", .class),
            SymbolSummary("PhasmDelegate", .protocol),
        ])
    }

    @Test("Skips multi-line block comments and docblock lines")
    func skipsBlockComments() {
        let source = """
        /*
         * class InsideBlockComment {}
         struct AlsoInsideComment {}
         */
        class RealClass {}
        """

        let symbols = ProjectSymbolIndex.extractSymbols(
            from: source,
            url: dummyURL,
            relativePath: "Sample.swift",
            fileExtension: "swift"
        )

        #expect(symbols.map(\.name) == ["RealClass"])
    }

    @Test("Collects symbols from workspace and skips non-code and binary files")
    func collectSymbolsSkipsNonCodeAndBinary() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-symbol-index-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try "public struct IndexedType {}\n".write(
            to: tempRoot.appendingPathComponent("IndexedType.swift"),
            atomically: true,
            encoding: .utf8
        )
        try "{\"class\": \"NotAType\"}\n".write(
            to: tempRoot.appendingPathComponent("package.json"),
            atomically: true,
            encoding: .utf8
        )
        let binaryData = Data([0x00, 0x01, 0x02]) + Data("class BinaryFake {}".utf8)
        try binaryData.write(to: tempRoot.appendingPathComponent("Binary.swift"))

        let symbols = ProjectSymbolIndex.collectSymbols(in: tempRoot)
        #expect(symbols.count == 1)
        #expect(symbols.first?.name == "IndexedType")
        #expect(symbols.first?.kind == .struct)
    }

    @Test("Ranks symbols using FuzzyMatcher")
    func filterAndRankSymbols() {
        let entries = [
            ProjectSymbolEntry(name: "ProjectSymbolIndex", kind: .enum, url: dummyURL, relativePath: "a.swift", line: 1, column: 1),
            ProjectSymbolEntry(name: "ProjectFileIndex", kind: .enum, url: dummyURL, relativePath: "b.swift", line: 1, column: 1),
            ProjectSymbolEntry(name: "PsiHelper", kind: .struct, url: dummyURL, relativePath: "c.swift", line: 1, column: 1),
            ProjectSymbolEntry(name: "UnrelatedType", kind: .class, url: dummyURL, relativePath: "d.swift", line: 1, column: 1),
        ]

        let ranked = ProjectSymbolIndex.filterAndRank(query: "PSI", symbols: entries)
        #expect(ranked.count == 2)
        #expect(ranked.map(\.name).contains("ProjectSymbolIndex"))
        #expect(ranked.map(\.name).contains("PsiHelper"))
        #expect(!ranked.map(\.name).contains("UnrelatedType"))

        let exactRanked = ProjectSymbolIndex.filterAndRank(query: "ProjectSymbolIndex", symbols: entries)
        #expect(exactRanked.first?.name == "ProjectSymbolIndex")
    }
}
