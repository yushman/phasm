import AppKit
import PhasmCore
import UniformTypeIdentifiers

@MainActor
enum FileAssociationService: PlatformFileAssociationService {
    static var groups: [FileTypeGroup] {
        FileTypeCatalog.groups
    }

    static func normalizeExtension(_ raw: String) -> String {
        FileTypeCatalog.normalizeExtension(raw)
    }

    static func resolveContentTypes(for extensions: [String]) -> [(ext: String, type: UTType)] {
        var seen = Set<UTType>()
        var result: [(ext: String, type: UTType)] = []

        for raw in extensions {
            let ext = FileTypeCatalog.normalizeExtension(raw)
            guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { continue }
            if seen.insert(type).inserted {
                result.append((ext: ext, type: type))
            }
        }
        return result
    }

    static func isSupportedBundle() -> Bool {
        isPhasmAppBundle()
    }

    static func isPhasmAppBundle() -> Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
            && Bundle.main.bundleIdentifier != nil
    }

    static func groupStatuses(for groups: [FileTypeGroup] = FileTypeCatalog.groups) -> [String: FileTypeGroupStatus] {
        let phasmBundleID = Bundle.main.bundleIdentifier
        var typeToAppURL: [UTType: URL?] = [:]
        var appURLToInfo: [URL: (bundleID: String?, displayName: String)] = [:]
        var result: [String: FileTypeGroupStatus] = [:]
        result.reserveCapacity(groups.count)

        for group in groups {
            let normalized = group.extensions.map(FileTypeCatalog.normalizeExtension).filter { !$0.isEmpty }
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

    static func setAsDefault(for extensions: [String]) async -> (succeeded: [String], failed: [(String, Error)]) {
        await setPhasmAsDefault(for: extensions)
    }

    static func setPhasmAsDefault(for extensions: [String]) async -> (succeeded: [String], failed: [(String, Error)]) {
        let normalized = extensions.map(FileTypeCatalog.normalizeExtension).filter { !$0.isEmpty }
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

    private static func resolvedAppName(for appURL: URL, bundle: Bundle?) -> String {
        if let bundle {
            if let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
               !displayName.isEmpty
            {
                return FileTypeCatalog.stripAppSuffix(displayName)
            }
            if let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
               !name.isEmpty
            {
                return FileTypeCatalog.stripAppSuffix(name)
            }
        }
        return appURL.deletingPathExtension().lastPathComponent
    }
}
