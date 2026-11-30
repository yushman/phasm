import Foundation

public enum EditorSyntaxLanguage: String, Equatable, Hashable, CaseIterable, Sendable {
    case bash
    case c
    case csharp
    case cpp
    case css
    case diff
    case docker
    case dotenv
    case elixir
    case go
    case graphql
    case groovy
    case hcl
    case html
    case ini
    case java
    case javascript
    case json
    case jsonc
    case jsx
    case kotlin
    case lua
    case makefile
    case markdown
    case nginx
    case nix
    case objectiveC
    case objectiveCpp
    case perl
    case php
    case prisma
    case protobuf
    case python
    case ruby
    case rust
    case scala
    case sql
    case swift
    case terraform
    case toml
    case tsx
    case typescript
    case xml
    case yaml
    case zig

    public var displayName: String {
        switch self {
        case .bash: "Bash"
        case .c: "C"
        case .csharp: "C#"
        case .cpp: "C++"
        case .css: "CSS"
        case .diff: "Diff"
        case .docker: "Dockerfile"
        case .dotenv: "Dotenv"
        case .elixir: "Elixir"
        case .go: "Go"
        case .graphql: "GraphQL"
        case .groovy: "Groovy"
        case .hcl: "HCL"
        case .html: "HTML"
        case .ini: "INI"
        case .java: "Java"
        case .javascript: "JavaScript"
        case .json: "JSON"
        case .jsonc: "JSON with Comments"
        case .jsx: "JSX"
        case .kotlin: "Kotlin"
        case .lua: "Lua"
        case .makefile: "Makefile"
        case .markdown: "Markdown"
        case .nginx: "Nginx"
        case .nix: "Nix"
        case .objectiveC: "Objective-C"
        case .objectiveCpp: "Objective-C++"
        case .perl: "Perl"
        case .php: "PHP"
        case .prisma: "Prisma"
        case .protobuf: "Protocol Buffers"
        case .python: "Python"
        case .ruby: "Ruby"
        case .rust: "Rust"
        case .scala: "Scala"
        case .sql: "SQL"
        case .swift: "Swift"
        case .terraform: "Terraform"
        case .toml: "TOML"
        case .tsx: "TSX"
        case .typescript: "TypeScript"
        case .xml: "XML"
        case .yaml: "YAML"
        case .zig: "Zig"
        }
    }

    public var grammarResourceName: String {
        switch self {
        case .bash: "shellscript"
        case .c: "c"
        case .csharp: "csharp"
        case .cpp: "cpp"
        case .css: "css"
        case .diff: "diff"
        case .docker: "docker"
        case .dotenv: "dotenv"
        case .elixir: "elixir"
        case .go: "go"
        case .graphql: "graphql"
        case .groovy: "groovy"
        case .hcl: "hcl"
        case .html: "html"
        case .ini: "ini"
        case .java: "java"
        case .javascript: "javascript"
        case .json: "json"
        case .jsonc: "jsonc"
        case .jsx: "jsx"
        case .kotlin: "kotlin"
        case .lua: "lua"
        case .makefile: "make"
        case .markdown: "markdown"
        case .nginx: "nginx"
        case .nix: "nix"
        case .objectiveC: "objective-c"
        case .objectiveCpp: "objective-cpp"
        case .perl: "perl"
        case .php: "php"
        case .prisma: "prisma"
        case .protobuf: "proto"
        case .python: "python"
        case .ruby: "ruby"
        case .rust: "rust"
        case .scala: "scala"
        case .sql: "sql"
        case .swift: "swift"
        case .terraform: "terraform"
        case .toml: "toml"
        case .tsx: "tsx"
        case .typescript: "typescript"
        case .xml: "xml"
        case .yaml: "yaml"
        case .zig: "zig"
        }
    }

    public var scopeName: String {
        switch self {
        case .bash: "source.shell"
        case .c: "source.c"
        case .csharp: "source.cs"
        case .cpp: "source.cpp"
        case .css: "source.css"
        case .diff: "source.diff"
        case .docker: "source.dockerfile"
        case .dotenv: "source.dotenv"
        case .elixir: "source.elixir"
        case .go: "source.go"
        case .graphql: "source.graphql"
        case .groovy: "source.groovy"
        case .hcl: "source.hcl"
        case .html: "text.html.basic"
        case .ini: "source.ini"
        case .java: "source.java"
        case .javascript: "source.js"
        case .json: "source.json"
        case .jsonc: "source.json.comments"
        case .jsx: "source.js.jsx"
        case .kotlin: "source.kotlin"
        case .lua: "source.lua"
        case .makefile: "source.makefile"
        case .markdown: "text.html.markdown"
        case .nginx: "source.nginx"
        case .nix: "source.nix"
        case .objectiveC: "source.objc"
        case .objectiveCpp: "source.objcpp"
        case .perl: "source.perl"
        case .php: "source.php"
        case .prisma: "source.prisma"
        case .protobuf: "source.proto"
        case .python: "source.python"
        case .ruby: "source.ruby"
        case .rust: "source.rust"
        case .scala: "source.scala"
        case .sql: "source.sql"
        case .swift: "source.swift"
        case .terraform: "source.hcl.terraform"
        case .toml: "source.toml"
        case .tsx: "source.tsx"
        case .typescript: "source.ts"
        case .xml: "text.xml"
        case .yaml: "source.yaml"
        case .zig: "source.zig"
        }
    }

    public static func from(grammarResourceName: String) -> EditorSyntaxLanguage? {
        allCases.first { $0.grammarResourceName == grammarResourceName }
    }
}

public struct EditorLanguageInfo: Equatable, Sendable {
    public let displayName: String
    public let syntax: EditorSyntaxLanguage?

    public static let plainText = EditorLanguageInfo(displayName: "Plain Text", syntax: nil)

    public init(displayName: String, syntax: EditorSyntaxLanguage?) {
        self.displayName = displayName
        self.syntax = syntax
    }

    public init(syntax: EditorSyntaxLanguage) {
        self.displayName = syntax.displayName
        self.syntax = syntax
    }

    public static func detect(for url: URL, firstLine: String? = nil) -> EditorLanguageInfo {
        let filename = url.lastPathComponent.lowercased()

        if let byFilename = detectByFilename(filename) {
            return EditorLanguageInfo(syntax: byFilename)
        }

        if let byExtension = detectByExtension(url.pathExtension.lowercased()) {
            return EditorLanguageInfo(syntax: byExtension)
        }

        if let firstLine, let byFirstLine = detectByFirstLine(firstLine) {
            return EditorLanguageInfo(syntax: byFirstLine)
        }

        return .plainText
    }

    public static func firstLine(of text: String) -> String? {
        guard !text.isEmpty else { return nil }
        if let newline = text.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
            return String(text[..<newline])
        }
        return text
    }

    private static func detectByFilename(_ filename: String) -> EditorSyntaxLanguage? {
        switch filename {
        case "jenkinsfile":
            return .groovy
        case "dockerfile", "containerfile":
            return .docker
        case "makefile", "gnumakefile", "bsdmakefile":
            return .makefile
        case "gemfile", "rakefile", "podfile", "vagrantfile", "fastfile", "appfile", "brewfile", "guardfile", "berksfile":
            return .ruby
        case ".env":
            return .dotenv
        case ".bashrc", ".bash_profile", ".bash_logout", ".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout", ".profile", ".kshrc", ".gitignore", ".dockerignore", ".npmignore":
            return .bash
        case "package.resolved":
            return .json
        case "nginx.conf":
            return .nginx
        case ".editorconfig", ".gitconfig", ".npmrc":
            return .ini
        default:
            break
        }

        if filename.hasPrefix("jenkinsfile.") || filename.hasSuffix(".jenkinsfile") {
            return .groovy
        }
        if filename.hasPrefix("dockerfile.") || filename.hasSuffix(".dockerfile") || filename.hasPrefix("containerfile.") {
            return .docker
        }
        if filename.hasPrefix(".env.") || filename.hasSuffix(".env") {
            return .dotenv
        }
        if filename.hasPrefix("makefile.") {
            return .makefile
        }

        return nil
    }

    private static func detectByExtension(_ ext: String) -> EditorSyntaxLanguage? {
        switch ext {
        case "swift":
            return .swift
        case "rs":
            return .rust
        case "py", "pyw", "pyi":
            return .python
        case "ts", "mts", "cts":
            return .typescript
        case "tsx":
            return .tsx
        case "js", "mjs", "cjs":
            return .javascript
        case "jsx":
            return .jsx
        case "json", "webmanifest":
            return .json
        case "jsonc", "json5":
            return .jsonc
        case "toml":
            return .toml
        case "yaml", "yml":
            return .yaml
        case "md", "markdown", "mdx":
            return .markdown
        case "sh", "bash", "zsh", "ksh", "fish":
            return .bash
        case "c", "h":
            return .c
        case "cc", "cpp", "cxx", "hpp", "hh", "hxx":
            return .cpp
        case "cs", "csx":
            return .csharp
        case "css", "scss", "less":
            return .css
        case "html", "htm", "xhtml":
            return .html
        case "go":
            return .go
        case "java":
            return .java
        case "php", "phtml":
            return .php
        case "rb", "rake", "gemspec", "ru":
            return .ruby
        case "sql", "ddl", "dml":
            return .sql
        case "groovy", "gradle", "gvy", "gy", "gsh", "jenkinsfile":
            return .groovy
        case "dockerfile":
            return .docker
        case "tf", "tfvars":
            return .terraform
        case "hcl", "nomad":
            return .hcl
        case "mk", "mak", "make":
            return .makefile
        case "nginx", "vhost":
            return .nginx
        case "diff", "patch":
            return .diff
        case "ini", "cfg", "conf", "properties", "editorconfig", "gitconfig":
            return .ini
        case "env":
            return .dotenv
        case "kt", "kts":
            return .kotlin
        case "scala", "sc", "sbt":
            return .scala
        case "m":
            return .objectiveC
        case "mm":
            return .objectiveCpp
        case "xml", "plist", "svg", "xaml", "xsd", "xsl", "xslt", "csproj", "fsproj", "vbproj":
            return .xml
        case "proto":
            return .protobuf
        case "graphql", "gql":
            return .graphql
        case "prisma":
            return .prisma
        case "lua":
            return .lua
        case "pl", "pm", "t", "pod":
            return .perl
        case "ex", "exs", "heex":
            return .elixir
        case "zig", "zon":
            return .zig
        case "nix":
            return .nix
        default:
            return nil
        }
    }

    private static func detectByFirstLine(_ rawLine: String) -> EditorSyntaxLanguage? {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }

        if line.hasPrefix("<?xml") {
            return .xml
        }
        if line.hasPrefix("<?php") {
            return .php
        }

        guard line.hasPrefix("#!") else { return nil }
        let remainder = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
        let parts = remainder.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let first = parts.first else { return nil }

        let firstName = URL(fileURLWithPath: first).lastPathComponent.lowercased()
        let interpreter: String
        if firstName == "env" {
            let arg = parts.dropFirst().first { !$0.hasPrefix("-") && !$0.contains("=") }
            guard let arg else { return nil }
            interpreter = URL(fileURLWithPath: arg).lastPathComponent.lowercased()
        } else {
            interpreter = firstName
        }

        let normalized = stripTrailingVersion(from: interpreter)
        switch normalized {
        case "sh", "bash", "zsh", "ksh", "dash", "ash", "fish":
            return .bash
        case "python", "pypy":
            return .python
        case "node", "nodejs", "deno", "bun":
            return .javascript
        case "ts-node", "tsx":
            return .typescript
        case "ruby", "jruby":
            return .ruby
        case "groovy":
            return .groovy
        case "perl":
            return .perl
        case "lua", "luajit":
            return .lua
        case "php":
            return .php
        case "swift":
            return .swift
        case "elixir":
            return .elixir
        case "make", "gmake":
            return .makefile
        case "kotlin", "kotlinc":
            return .kotlin
        case "scala", "scala-cli":
            return .scala
        case "nix", "nix-shell":
            return .nix
        default:
            return nil
        }
    }

    private static func stripTrailingVersion(from name: String) -> String {
        var end = name.endIndex
        while end > name.startIndex {
            let prev = name.index(before: end)
            let ch = name[prev]
            if ch.isNumber || ch == "." {
                end = prev
            } else {
                break
            }
        }
        let stripped = String(name[..<end])
        return stripped.isEmpty ? name : stripped
    }
}

public enum EditorSyntaxTokenKind: Equatable, Hashable, Sendable {
    case plain
    case comment
    case string
    case number
    case keyword
    case storage
    case constant
    case constantBuiltin
    case type
    case function
    case property
    case punctuation
    case tag
    case heading
}

public enum EditorSyntaxScopeMatcher {
    public static func tokenKind(for scopes: [String]) -> EditorSyntaxTokenKind {
        for scope in scopes.reversed() {
            if let kind = match(scope: scope) {
                return kind
            }
        }
        return .plain
    }

    private static func match(scope: String) -> EditorSyntaxTokenKind? {
        if hasPrefix(scope, "comment") || hasPrefix(scope, "punctuation.definition.comment") {
            return .comment
        }
        if hasPrefix(scope, "constant.character.escape") {
            return .number
        }
        if hasPrefix(scope, "string") || hasPrefix(scope, "punctuation.definition.string") {
            return .string
        }
        if hasPrefix(scope, "constant.numeric") {
            return .number
        }
        if hasPrefix(scope, "constant.language") {
            return .constantBuiltin
        }
        if hasPrefix(scope, "constant") {
            return .constant
        }
        if hasPrefix(scope, "keyword.operator") {
            if hasPrefix(scope, "keyword.operator.word")
                || hasPrefix(scope, "keyword.operator.new")
                || hasPrefix(scope, "keyword.operator.expression")
                || hasPrefix(scope, "keyword.operator.logical.python")
            {
                return .keyword
            }
            return .punctuation
        }
        if hasPrefix(scope, "keyword") {
            return .keyword
        }
        if hasPrefix(scope, "storage") {
            return .storage
        }
        if hasPrefix(scope, "entity.name.tag") {
            return .tag
        }
        if hasPrefix(scope, "entity.name.function") || hasPrefix(scope, "support.function") {
            return .function
        }
        if hasPrefix(scope, "entity.name.type")
            || hasPrefix(scope, "entity.name.class")
            || hasPrefix(scope, "entity.name.struct")
            || hasPrefix(scope, "entity.name.enum")
            || hasPrefix(scope, "entity.name.interface")
            || hasPrefix(scope, "entity.name.trait")
            || hasPrefix(scope, "entity.name.namespace")
            || hasPrefix(scope, "entity.other.inherited-class")
            || hasPrefix(scope, "support.type")
            || hasPrefix(scope, "support.class")
        {
            return .type
        }
        if hasPrefix(scope, "entity.name.section") || hasPrefix(scope, "markup.heading") {
            return .heading
        }
        if hasPrefix(scope, "entity.other.attribute-name")
            || hasPrefix(scope, "variable.parameter")
            || hasPrefix(scope, "variable.other.property")
            || hasPrefix(scope, "variable.other.member")
            || hasPrefix(scope, "variable.other.object.property")
            || hasPrefix(scope, "support.variable")
            || hasPrefix(scope, "meta.object-literal.key")
        {
            return .property
        }
        if hasPrefix(scope, "support.constant") || hasPrefix(scope, "variable.other.constant") {
            return .constant
        }
        if hasPrefix(scope, "variable.language") {
            return .keyword
        }
        if hasPrefix(scope, "markup.inline.raw")
            || hasPrefix(scope, "markup.fenced_code")
            || hasPrefix(scope, "markup.raw")
            || hasPrefix(scope, "markup.inserted")
        {
            return .string
        }
        if hasPrefix(scope, "markup.underline.link") {
            return .function
        }
        if hasPrefix(scope, "markup.deleted") {
            return .keyword
        }
        if hasPrefix(scope, "markup.changed") {
            return .number
        }
        if hasPrefix(scope, "punctuation.section.embedded")
            || hasPrefix(scope, "punctuation.definition.template-expression")
        {
            return .keyword
        }
        if hasPrefix(scope, "punctuation") || hasPrefix(scope, "meta.tag") {
            return .punctuation
        }
        return nil
    }

    private static func hasPrefix(_ scope: String, _ prefix: String) -> Bool {
        guard scope.hasPrefix(prefix) else { return false }
        if scope.count == prefix.count {
            return true
        }
        let nextIndex = scope.index(scope.startIndex, offsetBy: prefix.count)
        return scope[nextIndex] == "."
    }
}
