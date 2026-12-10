import Foundation

enum ExecutableLookup {
    static func fallbackDirectories(for environment: [String: String]) -> [String] {
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            (home as NSString).appendingPathComponent(".local/bin"),
            (home as NSString).appendingPathComponent(".cargo/bin"),
            (home as NSString).appendingPathComponent("Library/Android/sdk/platform-tools"),
            "/nix/var/nix/profiles/default/bin",
            "/usr/bin",
            "/bin",
        ]
    }

    static func findExecutable(
        named name: String,
        environment: [String: String],
        isExecutableFile: (String) -> Bool,
        loginShellPathProvider: (() -> String?)? = nil
    ) -> URL? {
        var checkedPaths = Set<String>()

        func firstExecutable(inDirectories directories: [String]) -> URL? {
            for rawDirectory in directories where !rawDirectory.isEmpty {
                let expandedDirectory = (rawDirectory as NSString).expandingTildeInPath
                let candidatePath = URL(fileURLWithPath: expandedDirectory, isDirectory: true)
                    .standardizedFileURL
                    .appendingPathComponent(name, isDirectory: false)
                    .path
                guard checkedPaths.insert(candidatePath).inserted else { continue }
                if isExecutableFile(candidatePath) {
                    return URL(fileURLWithPath: candidatePath)
                }
            }
            return nil
        }

        func firstExecutable(inPathList pathList: String?) -> URL? {
            guard let pathList, !pathList.isEmpty else { return nil }
            let directories = pathList
                .split(separator: ":", omittingEmptySubsequences: true)
                .map(String.init)
            return firstExecutable(inDirectories: directories)
        }

        if let match = firstExecutable(inPathList: environment["PATH"]) {
            return match
        }

        if let match = firstExecutable(inDirectories: fallbackDirectories(for: environment)) {
            return match
        }

        let shellPath = loginShellPathProvider.map { $0() }
            ?? CLIFormatterService.defaultLoginShellPath(environment: environment)
        return firstExecutable(inPathList: shellPath)
    }
}

final class ProcessDataBox: @unchecked Sendable {
    var data = Data()
}

final class ProcessOutputBox: @unchecked Sendable {
    var stdout = Data()
    var stderr = Data()
}
