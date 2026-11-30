import Foundation
import Testing
@testable import PhasmCore

@Suite("EditorSyntax")
struct EditorSyntaxTests {
    @Test("Detects exact filenames and patterns")
    func filenameDetection() {
        let cases: [(String, EditorSyntaxLanguage)] = [
            ("Jenkinsfile", .groovy),
            ("Jenkinsfile.deploy", .groovy),
            ("ci.jenkinsfile", .groovy),
            ("Dockerfile", .docker),
            ("Dockerfile.prod", .docker),
            ("app.dockerfile", .docker),
            ("Makefile", .makefile),
            ("GNUmakefile", .makefile),
            ("Gemfile", .ruby),
            ("Rakefile", .ruby),
            ("Podfile", .ruby),
            ("Vagrantfile", .ruby),
            (".env", .dotenv),
            (".env.local", .dotenv),
            (".env.production", .dotenv),
            (".bashrc", .bash),
            (".zshrc", .bash),
            (".gitignore", .bash),
            (".dockerignore", .bash),
            ("Package.resolved", .json),
            ("nginx.conf", .nginx),
        ]

        for (name, expected) in cases {
            let url = URL(fileURLWithPath: "/tmp/\(name)")
            #expect(EditorLanguageInfo.detect(for: url).syntax == expected, "Expected \(expected) for \(name)")
        }
    }

    @Test("Detects extensions across supported languages")
    func extensionDetection() {
        let cases: [(String, EditorSyntaxLanguage)] = [
            ("main.swift", .swift),
            ("lib.rs", .rust),
            ("app.py", .python),
            ("index.ts", .typescript),
            ("App.tsx", .tsx),
            ("index.js", .javascript),
            ("App.jsx", .jsx),
            ("config.json", .json),
            ("tsconfig.jsonc", .jsonc),
            ("Cargo.toml", .toml),
            ("deploy.yaml", .yaml),
            ("README.md", .markdown),
            ("build.sh", .bash),
            ("main.c", .c),
            ("main.cpp", .cpp),
            ("Program.cs", .csharp),
            ("styles.css", .css),
            ("index.html", .html),
            ("main.go", .go),
            ("Main.java", .java),
            ("index.php", .php),
            ("app.rb", .ruby),
            ("schema.sql", .sql),
            ("build.gradle", .groovy),
            ("script.groovy", .groovy),
            ("main.tf", .terraform),
            ("vars.tfvars", .terraform),
            ("policy.hcl", .hcl),
            ("rules.mk", .makefile),
            ("site.nginx", .nginx),
            ("changes.diff", .diff),
            ("fix.patch", .diff),
            ("settings.ini", .ini),
            ("app.properties", .ini),
            ("Main.kt", .kotlin),
            ("build.gradle.kts", .kotlin),
            ("App.scala", .scala),
            ("View.m", .objectiveC),
            ("Bridge.mm", .objectiveCpp),
            ("Info.plist", .xml),
            ("icon.svg", .xml),
            ("service.proto", .protobuf),
            ("schema.graphql", .graphql),
            ("schema.prisma", .prisma),
            ("init.lua", .lua),
            ("script.pl", .perl),
            ("server.ex", .elixir),
            ("build.zig", .zig),
            ("flake.nix", .nix),
        ]

        for (name, expected) in cases {
            let url = URL(fileURLWithPath: "/tmp/\(name)")
            #expect(EditorLanguageInfo.detect(for: url).syntax == expected, "Expected \(expected) for \(name)")
        }
    }

    @Test("Detects language from shebang and first line")
    func shebangDetection() {
        let cases: [(String, EditorSyntaxLanguage)] = [
            ("#!/usr/bin/env groovy", .groovy),
            ("#!/bin/bash", .bash),
            ("#!/usr/bin/env zsh", .bash),
            ("#!/usr/bin/env python3", .python),
            ("#!/usr/bin/env python3.12", .python),
            ("#!/usr/bin/env -S node --experimental-strip-types", .javascript),
            ("#!/usr/bin/env ruby", .ruby),
            ("#!/usr/bin/perl -w", .perl),
            ("#!/usr/bin/env lua5.4", .lua),
            ("#!/usr/bin/env swift", .swift),
            ("#!/usr/bin/env elixir", .elixir),
            ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>", .xml),
            ("<?php", .php),
        ]

        let unknownURL = URL(fileURLWithPath: "/tmp/script")
        for (firstLine, expected) in cases {
            #expect(
                EditorLanguageInfo.detect(for: unknownURL, firstLine: firstLine).syntax == expected,
                "Expected \(expected) for \(firstLine)"
            )
        }

        #expect(EditorLanguageInfo.detect(for: unknownURL, firstLine: "hello world") == .plainText)
        #expect(EditorLanguageInfo.firstLine(of: "first\nsecond") == "first")
        #expect(EditorLanguageInfo.firstLine(of: "") == nil)
    }

    @Test("Maps TextMate scopes to syntax token kinds")
    func scopeMatching() {
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "comment.line.double-slash.swift"]) == .comment)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "string.quoted.double.swift"]) == .string)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "string.quoted.double.swift", "constant.character.escape.swift"]) == .number)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "constant.numeric.integer.swift"]) == .number)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "constant.language.boolean.swift"]) == .constantBuiltin)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "keyword.control.swift"]) == .keyword)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "storage.type.function.swift"]) == .storage)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "storage.modifier.swift"]) == .storage)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "keyword.operator.assignment.swift"]) == .punctuation)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.python", "keyword.operator.logical.python"]) == .keyword)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "entity.name.function.swift"]) == .function)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "entity.name.type.class.swift"]) == .type)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "variable.parameter.swift"]) == .property)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["text.html.basic", "meta.tag.block.any.html", "entity.name.tag.html"]) == .tag)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["text.html.basic", "meta.tag.block.any.html", "entity.other.attribute-name.html"]) == .property)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["text.html.markdown", "markup.heading.1.markdown"]) == .heading)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift", "punctuation.section.scope.begin.swift"]) == .punctuation)
        #expect(EditorSyntaxScopeMatcher.tokenKind(for: ["source.swift"]) == .plain)
    }

    @Test("Keeps language catalog well-formed and sorted")
    func catalogIntegrity() {
        let names = EditorSyntaxLanguage.allCases.map(\.displayName)
        let sorted = names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        #expect(names == sorted)
        for language in EditorSyntaxLanguage.allCases {
            #expect(!language.grammarResourceName.isEmpty)
            #expect(!language.scopeName.isEmpty)
        }
    }

    @Test("Splits diff hunk into independent old/new syntax streams and maps unified and side-by-side rows")
    func diffHunkSyntaxStreams() {
        let hunk = GitDiffHunk(
            header: "@@ -1,4 +1,3 @@",
            oldStart: 1,
            oldCount: 4,
            newStart: 1,
            newCount: 3,
            lines: [
                GitDiffLine(kind: .context, content: "let a = 1", oldLineNumber: 1, newLineNumber: 1),
                GitDiffLine(kind: .deleted, content: "/* unclosed comment", oldLineNumber: 2, newLineNumber: nil),
                GitDiffLine(kind: .deleted, content: "let oldVal = 2", oldLineNumber: 3, newLineNumber: nil),
                GitDiffLine(kind: .added, content: "let newVal = 3", oldLineNumber: nil, newLineNumber: 2),
                GitDiffLine(kind: .context, content: "print(a)", oldLineNumber: 4, newLineNumber: 3),
            ]
        )

        let streams = hunk.syntaxStreams()
        #expect(streams.oldLines == ["let a = 1", "/* unclosed comment", "let oldVal = 2", "print(a)"])
        #expect(streams.newLines == ["let a = 1", "let newVal = 3", "print(a)"])

        let oldTags = ["old-0", "old-1", "old-2", "old-3"]
        let newTags = ["new-0", "new-1", "new-2"]

        let unified = hunk.mapUnifiedStreamValues(old: oldTags, new: newTags, fallback: "none")
        #expect(unified == ["new-0", "old-1", "old-2", "new-1", "new-2"])

        let rows = hunk.sideBySideRows()
        let leftMapped = GitDiffHunk.mapSideColumnStreamValues(rows: rows, isLeft: true, stream: oldTags, fallback: "none")
        let rightMapped = GitDiffHunk.mapSideColumnStreamValues(rows: rows, isLeft: false, stream: newTags, fallback: "none")
        #expect(leftMapped == ["old-0", "old-1", "old-2", "old-3"])
        #expect(rightMapped == ["new-0", "new-1", nil, "new-2"])
    }

    @Test("Extracts first line content from GitFileDiff for shebang language detection")
    func diffFirstLineContent() {
        let shebangHunk = GitDiffHunk(
            header: "@@ -1,2 +1,2 @@",
            oldStart: 1,
            oldCount: 2,
            newStart: 1,
            newCount: 2,
            lines: [
                GitDiffLine(kind: .deleted, content: "#!/bin/sh", oldLineNumber: 1, newLineNumber: nil),
                GitDiffLine(kind: .added, content: "#!/usr/bin/env python3", oldLineNumber: nil, newLineNumber: 1),
                GitDiffLine(kind: .context, content: "print('hi')", oldLineNumber: 2, newLineNumber: 2),
            ]
        )
        let diffWithLine1 = GitFileDiff(oldPath: "run", newPath: "run", headerLines: [], hunks: [shebangHunk])
        #expect(diffWithLine1.firstLineContent == "#!/usr/bin/env python3")
        #expect(EditorLanguageInfo.detect(for: URL(fileURLWithPath: "/tmp/run"), firstLine: diffWithLine1.firstLineContent).syntax == .python)

        let laterHunk = GitDiffHunk(
            header: "@@ -10,1 +10,1 @@",
            oldStart: 10,
            oldCount: 1,
            newStart: 10,
            newCount: 1,
            lines: [
                GitDiffLine(kind: .context, content: "echo hi", oldLineNumber: 10, newLineNumber: 10),
            ]
        )
        let diffWithoutLine1 = GitFileDiff(oldPath: "run", newPath: "run", headerLines: [], hunks: [laterHunk])
        #expect(diffWithoutLine1.firstLineContent == nil)
    }
}
