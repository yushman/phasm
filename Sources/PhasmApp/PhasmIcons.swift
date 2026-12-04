import AppKit
import PhasmCore

@MainActor
enum PhasmIcons {
    private struct CacheKey: Hashable {
        let path: String
        let sizeSteps: Int
        let isTemplate: Bool
    }

    private static var cache: [CacheKey: NSImage] = [:]
    private static var missingPaths: Set<String> = []

    private static let resourceBundle: Bundle = {
        if let bundledURL = Bundle.main.resourceURL?.appendingPathComponent("Phasm_PhasmApp.bundle"),
           let bundle = Bundle(url: bundledURL)
        {
            return bundle
        }
        return Bundle.module
    }()

    static func isDark(for view: NSView? = nil) -> Bool {
        let appearance = view?.effectiveAppearance ?? NSApp?.effectiveAppearance ?? NSAppearance(named: .darkAqua)
        return appearance?.bestMatch(from: [.darkAqua, .aqua]) != .aqua
    }

    static func lucide(
        _ name: String,
        size: CGFloat = 14,
        fallbackSymbol: String? = nil
    ) -> NSImage? {
        if let image = loadSVG(
            name: name,
            subdirectory: "Resources/Icons/Lucide",
            size: size,
            isTemplate: true
        ) {
            return image
        }
        guard let fallbackSymbol,
              let fallback = NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: nil)
        else {
            return nil
        }
        fallback.isTemplate = true
        return fallback
    }

    static func agentIcon(
        _ kind: AgentResumeKind,
        size: CGFloat = 13
    ) -> NSImage? {
        loadSVG(
            name: kind.rawValue,
            subdirectory: "Resources/Icons/Agents",
            size: size,
            isTemplate: true
        )
    }

    static func terminalIcon(
        for session: TerminalSession,
        size: CGFloat = 13
    ) -> NSImage? {
        if let kind = session.detectedAgentKind,
           let image = agentIcon(kind, size: size)
        {
            return image
        }
        return lucide("terminal", size: size, fallbackSymbol: "terminal")
    }

    static func catppuccin(
        _ name: String,
        isDark: Bool = true,
        size: CGFloat = 16
    ) -> NSImage? {
        let theme = isDark ? "mocha" : "latte"
        return loadSVG(
            name: name,
            subdirectory: "Resources/Icons/Catppuccin/\(theme)",
            size: size,
            isTemplate: false
        )
    }

    static func fileIcon(
        for url: URL,
        isDirectory: Bool,
        isExpanded: Bool = false,
        isDark: Bool = true,
        size: CGFloat = 16
    ) -> NSImage? {
        if isDirectory {
            let folderName = folderIconName(for: url, isExpanded: isExpanded)
            if let image = catppuccin(folderName, isDark: isDark, size: size) {
                return image
            }
            let fallback = isExpanded ? "_folder_open" : "_folder"
            return catppuccin(fallback, isDark: isDark, size: size)
        }

        let fileName = fileIconName(for: url)
        if let image = catppuccin(fileName, isDark: isDark, size: size) {
            return image
        }
        return catppuccin("_file", isDark: isDark, size: size)
    }

    private static func loadSVG(
        name: String,
        subdirectory: String,
        size: CGFloat,
        isTemplate: Bool
    ) -> NSImage? {
        let resourcePath = "\(subdirectory)/\(name)"
        if missingPaths.contains(resourcePath) {
            return nil
        }

        let sizeSteps = max(1, Int((size * 2).rounded()))
        let key = CacheKey(path: resourcePath, sizeSteps: sizeSteps, isTemplate: isTemplate)
        if let cached = cache[key] {
            return cached
        }

        guard let url = resourceBundle.url(forResource: name, withExtension: "svg", subdirectory: subdirectory)
            ?? resourceBundle.url(forResource: name, withExtension: "svg"),
              let image = NSImage(contentsOf: url)
        else {
            missingPaths.insert(resourcePath)
            return nil
        }

        image.isTemplate = isTemplate
        image.size = NSSize(width: size, height: size)
        cache[key] = image
        return image
    }

    private static func folderIconName(for url: URL, isExpanded: Bool) -> String {
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        let base: String

        if ext == "xcodeproj" || ext == "xcworkspace" {
            base = "folder_xcode"
        } else if let mapped = specialFolderMap[name] {
            base = mapped
        } else {
            base = "_folder"
        }

        return isExpanded ? "\(base)_open" : base
    }

    private static func fileIconName(for url: URL) -> String {
        let fileName = url.lastPathComponent.lowercased()
        if let mapped = specialFileNames[fileName] {
            return mapped
        }

        if fileName.hasPrefix(".env.") {
            return "env"
        }
        if fileName.hasSuffix(".d.ts") || fileName.hasSuffix(".d.mts") || fileName.hasSuffix(".d.cts") {
            return "typescript-def"
        }
        if fileName.hasSuffix(".test.ts") || fileName.hasSuffix(".spec.ts")
            || fileName.hasSuffix(".test.tsx") || fileName.hasSuffix(".spec.tsx") {
            return "typescript-test"
        }
        if fileName.hasSuffix(".test.js") || fileName.hasSuffix(".spec.js")
            || fileName.hasSuffix(".test.jsx") || fileName.hasSuffix(".spec.jsx") {
            return "javascript-test"
        }

        let ext = url.pathExtension.lowercased()
        if let mapped = fileExtensionMap[ext] {
            return mapped
        }

        return "_file"
    }

    private static let specialFolderMap: [String: String] = [
        "src": "folder_src",
        "sources": "folder_src",
        "test": "folder_tests",
        "tests": "folder_tests",
        "__tests__": "folder_tests",
        "spec": "folder_tests",
        "doc": "folder_docs",
        "docs": "folder_docs",
        "script": "folder_scripts",
        "scripts": "folder_scripts",
        "asset": "folder_assets",
        "assets": "folder_assets",
        ".git": "folder_git",
        ".github": "folder_github",
        "workflows": "folder_workflows",
        "node_modules": "folder_node",
        "config": "folder_config",
        ".config": "folder_config",
        "dist": "folder_dist",
        "build": "folder_dist",
        ".build": "folder_dist",
        "out": "folder_dist",
        "lib": "folder_lib",
        "libs": "folder_lib",
        "packages": "folder_packages",
        "public": "folder_public",
        "util": "folder_utils",
        "utils": "folder_utils",
        "types": "folder_types",
        "components": "folder_components",
        "images": "folder_images",
        "img": "folder_images",
        "macos": "folder_macos",
        "xcode": "folder_xcode",
        ".vscode": "folder_vscode",
        "templates": "folder_templates",
        "themes": "folder_themes",
        "views": "folder_views",
        "routes": "folder_routes",
        "server": "folder_server",
        "client": "folder_client",
        "core": "folder_core",
        "app": "folder_app",
        "api": "folder_api",
        "database": "folder_database",
        "db": "folder_database",
        "docker": "folder_docker",
        "examples": "folder_examples",
        "hooks": "folder_hooks",
        "include": "folder_include",
        "locales": "folder_locales",
        "middleware": "folder_middleware",
        "mocks": "folder_mocks",
        "plugins": "folder_plugins",
        "private": "folder_private",
        "proto": "folder_proto",
        "shared": "folder_shared",
        "styles": "folder_styles",
        "svg": "folder_svg",
        "temp": "folder_temp",
        "tmp": "folder_temp",
    ]

    private static let specialFileNames: [String: String] = [
        "package.swift": "swift",
        "package.resolved": "lock",
        "package.json": "package-json",
        "package-lock.json": "npm-lock",
        "pnpm-lock.yaml": "pnpm-lock",
        "yarn.lock": "yarn-lock",
        "bun.lock": "bun-lock",
        "bun.lockb": "bun-lock",
        ".gitignore": "git",
        ".gitattributes": "git",
        ".gitmodules": "git",
        "readme.md": "readme",
        "readme": "readme",
        "readme.txt": "readme",
        "license": "license",
        "license.md": "license",
        "license.txt": "license",
        "copying": "license",
        "changelog.md": "changelog",
        "changelog": "changelog",
        "contributing.md": "contributing",
        "code_of_conduct.md": "code-of-conduct",
        "codeowners": "codeowners",
        "agents.md": "markdown",
        "claude.md": "markdown",
        "dockerfile": "docker",
        "containerfile": "docker",
        "docker-compose.yml": "docker-compose",
        "docker-compose.yaml": "docker-compose",
        "compose.yml": "docker-compose",
        "compose.yaml": "docker-compose",
        ".dockerignore": "docker-ignore",
        "makefile": "makefile",
        "gnumakefile": "makefile",
        "cmakelists.txt": "cmake",
        "cargo.toml": "cargo",
        "cargo.lock": "cargo-lock",
        "go.mod": "go-mod",
        "go.sum": "lock",
        ".env": "env",
        ".envrc": "envrc",
        ".swiftformat": "swiftformat",
        "tsconfig.json": "typescript-config",
        "jsconfig.json": "javascript-config",
        "eslint.config.js": "eslint",
        "eslint.config.mjs": "eslint",
        ".eslintrc": "eslint",
        ".eslintrc.json": "eslint",
        "prettier.config.js": "prettier",
        "prettier.config.mjs": "prettier",
        ".prettierrc": "prettier",
        ".prettierrc.json": "prettier",
        "vite.config.js": "vite",
        "vite.config.ts": "vite",
        "vite.config.mjs": "vite",
        "vitest.config.js": "vitest",
        "vitest.config.ts": "vitest",
        "webpack.config.js": "webpack",
        "webpack.config.ts": "webpack",
        "tailwind.config.js": "tailwind",
        "tailwind.config.ts": "tailwind",
        "tailwind.config.mjs": "tailwind",
        "flake.nix": "nix",
        "shell.nix": "nix",
        "default.nix": "nix",
        "flake.lock": "nix-lock",
    ]

    private static let fileExtensionMap: [String: String] = [
        "swift": "swift",
        "rs": "rust",
        "py": "python",
        "pyi": "python",
        "pyc": "python-compiled",
        "ts": "typescript",
        "mts": "typescript",
        "cts": "typescript",
        "tsx": "typescript-react",
        "js": "javascript",
        "mjs": "javascript",
        "cjs": "javascript",
        "jsx": "javascript-react",
        "json": "json",
        "jsonc": "json",
        "jsonl": "json",
        "toml": "toml",
        "yaml": "yaml",
        "yml": "yaml",
        "md": "markdown",
        "markdown": "markdown",
        "mdx": "markdown-mdx",
        "sh": "bash",
        "bash": "bash",
        "zsh": "bash",
        "fish": "bash",
        "c": "c",
        "cpp": "cpp",
        "cc": "cpp",
        "cxx": "cpp",
        "h": "c-header",
        "hpp": "cpp-header",
        "hh": "cpp-header",
        "hxx": "cpp-header",
        "html": "html",
        "htm": "html",
        "css": "css",
        "sql": "database",
        "sqlite": "database",
        "db": "database",
        "zig": "zig",
        "java": "java",
        "rb": "ruby",
        "go": "go",
        "kt": "kotlin",
        "kts": "kotlin",
        "lua": "lua",
        "php": "php",
        "svelte": "svelte",
        "vue": "vue",
        "astro": "astro",
        "nix": "nix",
        "tf": "terraform",
        "tfvars": "terraform",
        "prisma": "prisma",
        "proto": "proto",
        "graphql": "graphql",
        "gql": "graphql",
        "svg": "svg",
        "xml": "xml",
        "plist": "xml",
        "xcconfig": "xml",
        "csv": "csv",
        "txt": "text",
        "log": "text",
        "pdf": "pdf",
        "png": "image",
        "jpg": "image",
        "jpeg": "image",
        "gif": "image",
        "webp": "image",
        "icns": "image",
        "ico": "image",
        "mp4": "video",
        "mov": "video",
        "webm": "video",
        "mkv": "video",
        "mp3": "audio",
        "wav": "audio",
        "aac": "audio",
        "flac": "audio",
        "m4a": "audio",
        "lock": "lock",
        "env": "env",
        "conf": "config",
        "ini": "config",
        "cfg": "config",
    ]
}
