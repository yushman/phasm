import Foundation

public enum CLIFormatterError: Error, LocalizedError, Sendable, Equatable {
    case executableNotFound(command: String)
    case nonZeroExit(code: Int32, stderr: String)
    case timedOut(seconds: TimeInterval)
    case invalidOutput
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let command):
            return "Formatter executable \"\(command)\" was not found."
        case .nonZeroExit(let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Formatter exited with code \(code)."
            }
            return trimmed
        case .timedOut(let seconds):
            let formatted = seconds.rounded() == seconds ? "\(Int(seconds))" : String(format: "%.1f", seconds)
            return "Formatter timed out after \(formatted)s."
        case .invalidOutput:
            return "Formatter produced non-UTF-8 output."
        case .launchFailed(let message):
            return "Failed to launch formatter: \(message)"
        }
    }
}

public enum CLIFormatterService {
    public static let defaultTimeoutSeconds: TimeInterval = 10

    public static func expandArguments(
        _ args: [String],
        fileURL: URL,
        workspaceRoot: URL
    ) -> [String] {
        let filePath = fileURL.standardizedFileURL.path
        let rootPath = workspaceRoot.standardizedFileURL.path
        let relativePath = FileTreeOperations.formatCopyPath(
            fileURL,
            style: .relativePath,
            rootURL: workspaceRoot
        )

        return args.map { arg in
            arg
                .replacingOccurrences(of: "{file}", with: filePath)
                .replacingOccurrences(of: "{path}", with: filePath)
                .replacingOccurrences(of: "{relative_path}", with: relativePath)
                .replacingOccurrences(of: "{root}", with: rootPath)
        }
    }

    public static func resolveExecutable(
        command: String,
        workspaceRoot: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutableFile: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        loginShellPathProvider: (() -> String?)? = nil
    ) -> URL? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let expanded = (trimmed as NSString).expandingTildeInPath
        if expanded.contains("/") {
            let candidateURL: URL
            if expanded.hasPrefix("/") {
                candidateURL = URL(fileURLWithPath: expanded).standardizedFileURL
            } else {
                candidateURL = workspaceRoot.standardizedFileURL
                    .appendingPathComponent(expanded)
                    .standardizedFileURL
            }
            return isExecutableFile(candidateURL.path) ? candidateURL : nil
        }

        return ExecutableLookup.findExecutable(
            named: expanded,
            environment: environment,
            isExecutableFile: isExecutableFile,
            loginShellPathProvider: loginShellPathProvider
        )
    }

    public static func format(
        text: String,
        fileURL: URL,
        workspaceRoot: URL,
        formatter: FormatterPreset,
        timeout: TimeInterval = defaultTimeoutSeconds,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws -> String {
        let standardizedRoot = workspaceRoot.standardizedFileURL
        let standardizedFile = fileURL.standardizedFileURL

        guard let executableURL = resolveExecutable(
            command: formatter.command,
            workspaceRoot: standardizedRoot,
            environment: environment
        ) else {
            throw CLIFormatterError.executableNotFound(command: formatter.command)
        }

        let arguments = expandArguments(
            formatter.args,
            fileURL: standardizedFile,
            workspaceRoot: standardizedRoot
        )
        let processEnvironment = enrichedEnvironment(
            base: environment,
            executableDirectory: executableURL.deletingLastPathComponent().path
        )

        return try await runProcess(
            executableURL: executableURL,
            arguments: arguments,
            currentDirectoryURL: standardizedRoot,
            environment: processEnvironment,
            input: text,
            timeout: timeout
        )
    }

    private static func enrichedEnvironment(
        base: [String: String],
        executableDirectory: String
    ) -> [String: String] {
        var env = base
        let existingEntries = (env["PATH"] ?? "")
            .split(separator: ":", omittingEmptySubsequences: true)
            .map(String.init)
        var seen = Set(existingEntries)
        var merged = existingEntries

        for dir in [executableDirectory] + ExecutableLookup.fallbackDirectories(for: base) {
            if !dir.isEmpty && seen.insert(dir).inserted {
                merged.append(dir)
            }
        }
        env["PATH"] = merged.joined(separator: ":")
        return env
    }

    private final class LoginShellPathCache: @unchecked Sendable {
        struct Key: Hashable {
            let shellPath: String
            let home: String?
            let path: String?
        }

        private let lock = NSLock()
        private var storage: [Key: String?] = [:]

        func value(for key: Key) -> (found: Bool, value: String?) {
            lock.lock()
            defer { lock.unlock() }
            if let entry = storage[key] {
                return (true, entry)
            }
            return (false, nil)
        }

        func setValue(_ value: String?, for key: Key) {
            lock.lock()
            storage[key] = value
            lock.unlock()
        }
    }

    private static let loginShellPathCache = LoginShellPathCache()

    static func defaultLoginShellPath(
        environment: [String: String],
        timeout: TimeInterval = 2.0
    ) -> String? {
        let configuredShell = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 }
        let shellPath: String
        if let configuredShell, FileManager.default.isExecutableFile(atPath: configuredShell) {
            shellPath = configuredShell
        } else {
            shellPath = "/bin/zsh"
        }

        let cacheKey = LoginShellPathCache.Key(
            shellPath: shellPath,
            home: environment["HOME"],
            path: environment["PATH"]
        )
        let cached = loginShellPathCache.value(for: cacheKey)
        if cached.found {
            return cached.value
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: shellPath)
        process.arguments = ["-lc", "printf %s \"$PATH\""]
        process.environment = environment

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let dataBox = ProcessDataBox()
        let readDone = DispatchSemaphore(value: 0)
        let terminated = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            terminated.signal()
        }

        do {
            try process.run()
        } catch {
            loginShellPathCache.setValue(nil, for: cacheKey)
            return nil
        }

        let readHandle = stdoutPipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            dataBox.data = (try? readHandle.readToEnd()) ?? Data()
            readDone.signal()
        }

        if terminated.wait(timeout: .now() + timeout) == .timedOut {
            if process.isRunning {
                process.terminate()
            }
            try? readHandle.close()
            return nil
        }

        if readDone.wait(timeout: .now() + 0.5) == .timedOut {
            try? readHandle.close()
            return nil
        }

        guard process.terminationStatus == 0 else {
            loginShellPathCache.setValue(nil, for: cacheKey)
            return nil
        }

        let output = String(data: dataBox.data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = (output?.isEmpty == false) ? output : nil
        loginShellPathCache.setValue(resolved, for: cacheKey)
        return resolved
    }

    private final class ProcessState: @unchecked Sendable {
        private let lock = NSLock()
        private var isFinished = false
        private var timeoutWorkItem: DispatchWorkItem?
        let process: Process

        init(process: Process) {
            self.process = process
        }

        func setTimeoutWorkItem(_ workItem: DispatchWorkItem) {
            lock.lock()
            defer { lock.unlock() }
            if isFinished {
                workItem.cancel()
            } else {
                timeoutWorkItem = workItem
            }
        }

        func claimCompletion() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !isFinished else { return false }
            isFinished = true
            timeoutWorkItem?.cancel()
            timeoutWorkItem = nil
            return true
        }

        func terminateIfRunning() {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private static func runProcess(
        executableURL: URL,
        arguments: [String],
        currentDirectoryURL: URL,
        environment: [String: String],
        input: String,
        timeout: TimeInterval
    ) async throws -> String {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectoryURL
        process.environment = environment

        let state = ProcessState(process: process)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let dataBox = ProcessOutputBox()
                let ioGroup = DispatchGroup()

                let timeoutWorkItem = DispatchWorkItem {
                    guard state.claimCompletion() else { return }
                    state.terminateIfRunning()
                    continuation.resume(throwing: CLIFormatterError.timedOut(seconds: timeout))
                }
                state.setTimeoutWorkItem(timeoutWorkItem)

                process.terminationHandler = { finished in
                    ioGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        guard state.claimCompletion() else { return }

                        let exitCode = finished.terminationStatus
                        if exitCode != 0 {
                            let stderr = String(data: dataBox.stderr, encoding: .utf8) ?? ""
                            continuation.resume(
                                throwing: CLIFormatterError.nonZeroExit(code: exitCode, stderr: stderr)
                            )
                            return
                        }

                        guard let formatted = String(data: dataBox.stdout, encoding: .utf8) else {
                            continuation.resume(throwing: CLIFormatterError.invalidOutput)
                            return
                        }

                        continuation.resume(returning: formatted)
                    }
                }

                ioGroup.enter()
                ioGroup.enter()

                do {
                    try process.run()
                } catch {
                    ioGroup.leave()
                    ioGroup.leave()
                    if state.claimCompletion() {
                        continuation.resume(throwing: CLIFormatterError.launchFailed(error.localizedDescription))
                    }
                    return
                }

                if timeout > 0 {
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(
                        deadline: .now() + timeout,
                        execute: timeoutWorkItem
                    )
                }

                DispatchQueue.global(qos: .userInitiated).async {
                    dataBox.stdout = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    ioGroup.leave()
                }

                DispatchQueue.global(qos: .userInitiated).async {
                    dataBox.stderr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    ioGroup.leave()
                }

                let inputData = Data(input.utf8)
                DispatchQueue.global(qos: .userInitiated).async {
                    signal(SIGPIPE, SIG_IGN)
                    let writer = stdinPipe.fileHandleForWriting
                    if !inputData.isEmpty {
                        try? writer.write(contentsOf: inputData)
                    }
                    try? writer.close()
                }
            }
        } onCancel: {
            state.terminateIfRunning()
        }
    }
}
