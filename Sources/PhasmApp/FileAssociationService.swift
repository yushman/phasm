import AppKit
import UniformTypeIdentifiers

struct FileTypeGroup: Identifiable, Sendable {
    let id: String
    let title: String
    let extensions: [String]
}

struct FileTypeGroupStatus: Sendable {
    let matched: Int
    let total: Int
    let otherAppName: String?
}

enum FileAssociationError: LocalizedError {
    case notAppBundle
    case invalidExtension(String)

    var errorDescription: String? {
        switch self {
        case .notAppBundle:
            return "File associations require running the bundled Phasm.app."
        case .invalidExtension(let ext):
            return "Unable to resolve a file type for .\(ext)."
        }
    }
}

@MainActor
enum FileAssociationService {
    static let groups: [FileTypeGroup] = [
        FileTypeGroup(
            id: "markdown-text",
            title: "Markdown & Text",
            extensions: ["md", "txt", "log"]
        ),
        FileTypeGroup(
            id: "config-data",
            title: "Config & Data",
            extensions: ["json", "yaml", "yml", "toml", "xml"]
        ),
        FileTypeGroup(
            id: "web",
            title: "Web",
            extensions: ["html", "css", "js", "ts", "tsx", "jsx"]
        ),
        FileTypeGroup(
            id: "systems-mobile",
            title: "Systems & Mobile",
            extensions: ["swift", "c", "h", "cpp", "rs", "go"]
        ),
        FileTypeGroup(
            id: "scripting-shell",
            title: "Scripting & Shell",
            extensions: ["py", "rb", "sh", "zsh"]
        ),
    ]

    static func normalizeExtension(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix(".") {
            value.removeFirst()
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func resolveContentTypes(for extensions: [String]) -> [(ext: String, type: UTType)] {
        var seen = Set<UTType>()
        var result: [(ext: String, type: UTType)] = []

        for raw in extensions {
            let ext = normalizeExtension(raw)
            guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { continue }
            if seen.insert(type).inserted {
                result.append((ext: ext, type: type))
            }
        }
        return result
    }

    static func isPhasmAppBundle() -> Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
            && Bundle.main.bundleIdentifier != nil
    }

    static func groupStatuses(for groups: [FileTypeGroup] = groups) -> [String: FileTypeGroupStatus] {
        let phasmBundleID = Bundle.main.bundleIdentifier
        var typeToAppURL: [UTType: URL?] = [:]
        var appURLToInfo: [URL: (bundleID: String?, displayName: String)] = [:]
        var result: [String: FileTypeGroupStatus] = [:]
        result.reserveCapacity(groups.count)

        for group in groups {
            let normalized = group.extensions.map(normalizeExtension).filter { !$0.isEmpty }
            var matched = 0
            var otherAppNames = Set<String>()

            for ext in normalized {
                guard let type = UTType(filenameExtension: ext) else { continue }
                let appURL: URL?
                if let cached = typeToAppURL[type] {
                    appURL = cached
                } else {
                    let resolved = NSWorkspace.shared.urlForApplication(toOpen: type)
                    typeToAppURL[type] = resolved
                    appURL = resolved
                }

                guard let appURL else { continue }
                let info: (bundleID: String?, displayName: String)
                if let cachedInfo = appURLToInfo[appURL] {
                    info = cachedInfo
                } else {
                    let bundle = Bundle(url: appURL)
                    let displayName = resolvedAppName(for: appURL, bundle: bundle)
                    let resolvedInfo = (bundleID: bundle?.bundleIdentifier, displayName: displayName)
                    appURLToInfo[appURL] = resolvedInfo
                    info = resolvedInfo
                }

                if let phasmBundleID, info.bundleID == phasmBundleID {
                    matched += 1
                } else {
                    otherAppNames.insert(info.displayName)
                }
            }

            let otherAppName = otherAppNames.count == 1 ? otherAppNames.first : nil
            result[group.id] = FileTypeGroupStatus(
                matched: matched,
                total: normalized.count,
                otherAppName: otherAppName
            )
        }

        return result
    }

    private static func resolvedAppName(for appURL: URL, bundle: Bundle?) -> String {
        if let bundle {
            if let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
               !displayName.isEmpty
            {
                return stripAppSuffix(displayName)
            }
            if let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
               !name.isEmpty
            {
                return stripAppSuffix(name)
            }
        }
        return appURL.deletingPathExtension().lastPathComponent
    }

    static func setPhasmAsDefault(for extensions: [String]) async -> (succeeded: [String], failed: [(String, Error)]) {
        let normalized = extensions.map(normalizeExtension).filter { !$0.isEmpty }
        guard isPhasmAppBundle() else {
            return ([], normalized.map { ($0, FileAssociationError.notAppBundle) })
        }

        var failed: [(String, Error)] = []
        for ext in normalized where UTType(filenameExtension: ext) == nil {
            failed.append((ext, FileAssociationError.invalidExtension(ext)))
        }

        let resolved = resolveContentTypes(for: normalized)
        let appURL = Bundle.main.bundleURL
        var succeeded: [String] = []

        for entry in resolved {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: entry.type)
                succeeded.append(entry.ext)
            } catch {
                failed.append((entry.ext, error))
            }
        }

        return (succeeded, failed)
    }

    private static func stripAppSuffix(_ name: String) -> String {
        if name.lowercased().hasSuffix(".app") {
            return String(name.dropLast(4))
        }
        return name
    }
}
