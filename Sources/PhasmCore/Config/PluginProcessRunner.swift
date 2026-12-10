import Darwin
import Foundation

public enum PluginProcessStream: String, Sendable, Equatable {
    case stdout
    case stderr
}

public struct PluginProcessResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum PluginProcessError: Error, LocalizedError, Sendable, Equatable {
    case executableNotFound(command: String)
    case timedOut(seconds: TimeInterval)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let command):
            return "Executable \"\(command)\" was not found."
        case .timedOut(let seconds):
            let formatted = seconds.rounded() == seconds ? "\(Int(seconds))" : String(format: "%.1f", seconds)
            return "Command timed out after \(formatted)s."
        case .launchFailed(let message):
            return "Failed to launch process: \(message)"
        }
    }
}

public final class PluginProcessRunner: @unchecked Sendable {
    public static let defaultFlushInterval: TimeInterval = 0.035
    public static let defaultMaxBufferBytes: Int = 32 * 1024

    private let lock = NSLock()
    private var activeProcesses: [String: ManagedStreamProcess] = [:]

    public init() {}

    deinit {
        killAll()
    }

    public static func resolveExecutable(
        command: String,
        cwd: URL?,
        pluginDirectory: URL?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let resolvedCommand: String
        if let pluginDirectory {
            resolvedCommand = PhasmPluginLoader.resolveRelativeExecutablePath(
                command,
                relativeTo: pluginDirectory
            )
        } else {
            resolvedCommand = command
        }

        let baseDir = cwd
            ?? pluginDirectory
            ?? FileManager.default.homeDirectoryForCurrentUser

        return CLIFormatterService.resolveExecutable(
            command: resolvedCommand,
            workspaceRoot: baseDir,
            environment: environment
        )
    }

    public static func buildEnvironment(
        base: [String: String],
        overrides: [String: String],
        executableDirectory: String,
        pluginDirectory: URL?
    ) -> [String: String] {
        var env = base
        if let pluginDirectory {
            env["PHASM_PLUGIN_DIR"] = pluginDirectory.standardizedFileURL.path
        }
        for (key, value) in overrides {
            env[key] = value
        }

        let existingEntries = (env["PATH"] ?? "")
            .split(separator: ":", omittingEmptySubsequences: true)
            .map(String.init)
        var seen = Set(existingEntries)
        var merged = existingEntries

        for dir in [executableDirectory] + ExecutableLookup.fallbackDirectories(for: env) {
            if !dir.isEmpty && seen.insert(dir).inserted {
                merged.append(dir)
            }
        }
        env["PATH"] = merged.joined(separator: ":")
        return env
    }

    public func exec(
        command: String,
        args: [String] = [],
        cwd: URL? = nil,
        env: [String: String] = [:],
        pluginDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = 30,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws -> PluginProcessResult {
        try Task.checkCancellation()

        var lookupEnv = baseEnvironment
        for (key, value) in env {
            lookupEnv[key] = value
        }

        guard let executableURL = Self.resolveExecutable(
            command: command,
            cwd: cwd,
            pluginDirectory: pluginDirectory,
            environment: lookupEnv
        ) else {
            throw PluginProcessError.executableNotFound(command: command)
        }

        let processEnv = Self.buildEnvironment(
            base: baseEnvironment,
            overrides: env,
            executableDirectory: executableURL.deletingLastPathComponent().path,
            pluginDirectory: pluginDirectory
        )
        let workingDir = cwd ?? pluginDirectory
        let state = OneShotProcessState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard state.setContinuation(continuation) else { return }

                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process()
                    process.executableURL = executableURL
                    process.arguments = args
                    if let workingDir {
                        process.currentDirectoryURL = workingDir
                    }
                    process.environment = processEnv

                    let stdoutPipe = Pipe()
                    let stderrPipe = Pipe()
                    process.standardOutput = stdoutPipe
                    process.standardError = stderrPipe
                    process.standardInput = FileHandle.nullDevice

                    guard state.attachProcess(process) else { return }

                    let stdoutBox = ProcessDataBox()
                    let stderrBox = ProcessDataBox()
                    let readGroup = DispatchGroup()

                    process.terminationHandler = { terminatedProcess in
                        readGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                            guard let cont = state.takeContinuation() else { return }
                            let stdout = Self.decodeUTF8Lossy(stdoutBox.data)
                            let stderr = Self.decodeUTF8Lossy(stderrBox.data)
                            cont.resume(returning: PluginProcessResult(
                                exitCode: terminatedProcess.terminationStatus,
                                stdout: stdout,
                                stderr: stderr
                            ))
                        }
                    }

                    readGroup.enter()
                    readGroup.enter()

                    do {
                        try process.run()
                    } catch {
                        readGroup.leave()
                        readGroup.leave()
                        if let cont = state.takeContinuation() {
                            cont.resume(throwing: PluginProcessError.launchFailed(error.localizedDescription))
                        }
                        return
                    }

                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()

                    if state.isCancelled {
                        Self.terminateProcess(process)
                    }

                    DispatchQueue.global(qos: .utility).async {
                        stdoutBox.data = Self.readAllSafely(from: stdoutPipe.fileHandleForReading)
                        readGroup.leave()
                    }

                    DispatchQueue.global(qos: .utility).async {
                        stderrBox.data = Self.readAllSafely(from: stderrPipe.fileHandleForReading)
                        readGroup.leave()
                    }

                    if timeoutSeconds > 0 {
                        let workItem = DispatchWorkItem {
                            guard let cont = state.takeContinuation() else { return }
                            Self.terminateProcess(process)
                            cont.resume(throwing: PluginProcessError.timedOut(seconds: timeoutSeconds))
                        }
                        state.setTimeoutWorkItem(workItem)
                        DispatchQueue.global(qos: .utility).asyncAfter(
                            deadline: .now() + timeoutSeconds,
                            execute: workItem
                        )
                    }
                }
            }
        } onCancel: {
            state.cancel()
        }
    }

    @discardableResult
    public func spawn(
        processID: String = UUID().uuidString,
        command: String,
        args: [String] = [],
        cwd: URL? = nil,
        env: [String: String] = [:],
        pluginDirectory: URL? = nil,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        flushInterval: TimeInterval = defaultFlushInterval,
        maxBufferBytes: Int = defaultMaxBufferBytes,
        onOutput: @escaping @Sendable (PluginProcessStream, String) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) async throws -> String {
        try Task.checkCancellation()

        let pid: String = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let launchedID = try self.spawnSync(
                        processID: processID,
                        command: command,
                        args: args,
                        cwd: cwd,
                        env: env,
                        pluginDirectory: pluginDirectory,
                        baseEnvironment: baseEnvironment,
                        flushInterval: flushInterval,
                        maxBufferBytes: maxBufferBytes,
                        onOutput: onOutput,
                        onExit: onExit
                    )
                    continuation.resume(returning: launchedID)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        if Task.isCancelled {
            kill(processID: pid)
            throw CancellationError()
        }

        return pid
    }

    private func spawnSync(
        processID: String,
        command: String,
        args: [String],
        cwd: URL?,
        env: [String: String],
        pluginDirectory: URL?,
        baseEnvironment: [String: String],
        flushInterval: TimeInterval,
        maxBufferBytes: Int,
        onOutput: @escaping @Sendable (PluginProcessStream, String) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws -> String {
        var lookupEnv = baseEnvironment
        for (key, value) in env {
            lookupEnv[key] = value
        }

        guard let executableURL = Self.resolveExecutable(
            command: command,
            cwd: cwd,
            pluginDirectory: pluginDirectory,
            environment: lookupEnv
        ) else {
            throw PluginProcessError.executableNotFound(command: command)
        }

        let processEnv = Self.buildEnvironment(
            base: baseEnvironment,
            overrides: env,
            executableDirectory: executableURL.deletingLastPathComponent().path,
            pluginDirectory: pluginDirectory
        )
        let workingDir = cwd ?? pluginDirectory

        let managed = ManagedStreamProcess(
            processID: processID,
            executableURL: executableURL,
            arguments: args,
            currentDirectoryURL: workingDir,
            environment: processEnv,
            flushInterval: flushInterval,
            maxBufferBytes: maxBufferBytes,
            onOutput: onOutput,
            onExit: { [weak self] process, exitCode in
                self?.removeProcess(id: processID, process: process)
                onExit(exitCode)
            }
        )

        lock.lock()
        let previous = activeProcesses.removeValue(forKey: processID)
        activeProcesses[processID] = managed
        lock.unlock()

        previous?.kill()

        do {
            try managed.start()
        } catch {
            removeProcess(id: processID, process: managed)
            throw PluginProcessError.launchFailed(error.localizedDescription)
        }

        return processID
    }

    public func kill(processID: String) {
        lock.lock()
        let managed = activeProcesses.removeValue(forKey: processID)
        lock.unlock()
        managed?.kill()
    }

    public func killAll() {
        lock.lock()
        let all = Array(activeProcesses.values)
        activeProcesses.removeAll()
        lock.unlock()
        for managed in all {
            managed.kill()
        }
    }

    private func removeProcess(id: String, process: ManagedStreamProcess) {
        lock.lock()
        if activeProcesses[id] === process {
            activeProcesses.removeValue(forKey: id)
        }
        lock.unlock()
    }

    fileprivate static func decodeUTF8Lossy<C: Collection>(_ bytes: C) -> String where C.Element == UInt8 {
        // swiftlint:disable:next optional_data_string_conversion
        String(decoding: bytes, as: UTF8.self)
    }

    private static func readAllSafely(from handle: FileHandle) -> Data {
        var result = Data()
        while true {
            guard let chunk = try? handle.read(upToCount: 65_536), !chunk.isEmpty else {
                break
            }
            result.append(chunk)
        }
        try? handle.close()
        return result
    }

    fileprivate static func terminateProcess(_ process: Process) {
        let pid = process.processIdentifier
        guard pid > 0 else { return }
        if getpgid(pid) == pid {
            Darwin.kill(-pid, SIGTERM)
        } else if process.isRunning {
            process.terminate()
        }

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            guard process.isRunning else { return }
            let currentPID = process.processIdentifier
            guard currentPID == pid else { return }
            if getpgid(currentPID) == currentPID {
                Darwin.kill(-currentPID, SIGKILL)
            } else {
                Darwin.kill(currentPID, SIGKILL)
            }
        }
    }
}

private final class OneShotProcessState: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var cancelled = false
    private var process: Process?
    private var timeoutWorkItem: DispatchWorkItem?
    private var continuation: CheckedContinuation<PluginProcessResult, Error>?

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func setContinuation(_ continuation: CheckedContinuation<PluginProcessResult, Error>) -> Bool {
        lock.lock()
        if cancelled || finished {
            finished = true
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    func attachProcess(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled, !finished else { return false }
        self.process = process
        return true
    }

    func setTimeoutWorkItem(_ workItem: DispatchWorkItem) {
        lock.lock()
        defer { lock.unlock() }
        if finished || cancelled {
            workItem.cancel()
        } else {
            timeoutWorkItem = workItem
        }
    }

    func takeContinuation() -> CheckedContinuation<PluginProcessResult, Error>? {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return nil }
        finished = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        let cont = continuation
        continuation = nil
        return cont
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let proc = process
        var cont: CheckedContinuation<PluginProcessResult, Error>?
        if !finished {
            finished = true
            timeoutWorkItem?.cancel()
            timeoutWorkItem = nil
            cont = continuation
            continuation = nil
        }
        lock.unlock()

        if let proc {
            PluginProcessRunner.terminateProcess(proc)
        }
        cont?.resume(throwing: CancellationError())
    }
}

private final class ManagedStreamProcess: @unchecked Sendable {
    private static let exitPipeGraceInterval: TimeInterval = 0.25

    private let processID: String
    private let process = Process()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let flushInterval: TimeInterval
    private let maxBufferBytes: Int
    private let onOutput: @Sendable (PluginProcessStream, String) -> Void
    private let onExit: @Sendable (ManagedStreamProcess, Int32) -> Void

    private let callbackQueue: DispatchQueue
    private let lock = NSLock()
    private var isKilled = false

    // Accessed exclusively on callbackQueue
    private var stdoutSource: DispatchSourceRead?
    private var stderrSource: DispatchSourceRead?
    private var stdoutEOF = false
    private var stderrEOF = false
    private var didTerminate = false
    private var terminatedExitCode: Int32 = 0
    private var hasNotifiedExit = false
    private var chunks: [(stream: PluginProcessStream, data: Data)] = []
    private var bufferedBytes = 0
    private var utf8CarryOver: [PluginProcessStream: Data] = [:]
    private var flushWorkItem: DispatchWorkItem?
    private var exitGraceWorkItem: DispatchWorkItem?

    init(
        processID: String,
        executableURL: URL,
        arguments: [String],
        currentDirectoryURL: URL?,
        environment: [String: String],
        flushInterval: TimeInterval,
        maxBufferBytes: Int,
        onOutput: @escaping @Sendable (PluginProcessStream, String) -> Void,
        onExit: @escaping @Sendable (ManagedStreamProcess, Int32) -> Void
    ) {
        self.processID = processID
        self.flushInterval = max(0.005, flushInterval)
        self.maxBufferBytes = max(1024, maxBufferBytes)
        self.onOutput = onOutput
        self.onExit = onExit
        self.callbackQueue = DispatchQueue(label: "com.phasm.plugin-process.\(processID)", qos: .userInitiated)

        process.executableURL = executableURL
        process.arguments = arguments
        if let currentDirectoryURL {
            process.currentDirectoryURL = currentDirectoryURL
        }
        process.environment = environment
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice
    }

    private var killed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isKilled
    }

    func start() throws {
        try callbackQueue.sync {
            process.terminationHandler = { terminatedProcess in
                self.handleTermination(exitCode: terminatedProcess.terminationStatus)
            }

            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                throw error
            }

            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()

            stdoutSource = makeReadSource(pipe: stdoutPipe, stream: .stdout)
            stderrSource = makeReadSource(pipe: stderrPipe, stream: .stderr)
            stdoutSource?.resume()
            stderrSource?.resume()
        }
    }

    func kill() {
        lock.lock()
        let alreadyKilled = isKilled
        isKilled = true
        lock.unlock()

        guard !alreadyKilled else { return }

        PluginProcessRunner.terminateProcess(process)

        callbackQueue.async {
            self.flushWorkItem?.cancel()
            self.flushWorkItem = nil
            self.exitGraceWorkItem?.cancel()
            self.exitGraceWorkItem = nil
            self.chunks.removeAll()
            self.bufferedBytes = 0
            self.utf8CarryOver.removeAll()
            self.cancelSourcesOnQueue()
            self.maybeFinalizeExitOnQueue()
        }
    }

    private func makeReadSource(pipe: Pipe, stream: PluginProcessStream) -> DispatchSourceRead? {
        let fd = Darwin.dup(pipe.fileHandleForReading.fileDescriptor)
        try? pipe.fileHandleForReading.close()
        guard fd >= 0 else {
            markStreamEOFOnQueue(stream)
            return nil
        }

        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: callbackQueue)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.readAvailableBytesOnQueue(fd: fd, stream: stream)
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        return source
    }

    private func readAvailableBytesOnQueue(fd: Int32, stream: PluginProcessStream) {
        if killed {
            markStreamEOFOnQueue(stream)
            return
        }

        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
            if bytesRead > 0 {
                enqueueOnQueue(stream: stream, data: Data(bytes: buffer, count: bytesRead))
            } else if bytesRead == 0 {
                markStreamEOFOnQueue(stream)
                return
            } else {
                let err = errno
                if err == EINTR {
                    continue
                }
                if err == EAGAIN || err == EWOULDBLOCK {
                    return
                }
                markStreamEOFOnQueue(stream)
                return
            }
        }
    }

    private func markStreamEOFOnQueue(_ stream: PluginProcessStream) {
        switch stream {
        case .stdout:
            stdoutEOF = true
            stdoutSource?.cancel()
            stdoutSource = nil
        case .stderr:
            stderrEOF = true
            stderrSource?.cancel()
            stderrSource = nil
        }
        maybeFinalizeExitOnQueue()
    }

    private func cancelSourcesOnQueue() {
        stdoutEOF = true
        stderrEOF = true
        stdoutSource?.cancel()
        stdoutSource = nil
        stderrSource?.cancel()
        stderrSource = nil
    }

    private func enqueueOnQueue(stream: PluginProcessStream, data: Data) {
        guard !data.isEmpty, !killed else { return }

        if let lastIndex = chunks.indices.last, chunks[lastIndex].stream == stream {
            chunks[lastIndex].data.append(data)
        } else {
            chunks.append((stream: stream, data: data))
        }
        bufferedBytes += data.count

        if bufferedBytes >= maxBufferBytes {
            flushBufferedOutputOnQueue(final: false)
        } else if flushWorkItem == nil {
            let workItem = DispatchWorkItem { [weak self] in
                self?.flushBufferedOutputOnQueue(final: false)
            }
            flushWorkItem = workItem
            callbackQueue.asyncAfter(deadline: .now() + flushInterval, execute: workItem)
        }
    }

    private func flushBufferedOutputOnQueue(final: Bool) {
        flushWorkItem?.cancel()
        flushWorkItem = nil

        guard !killed else {
            chunks.removeAll()
            bufferedBytes = 0
            utf8CarryOver.removeAll()
            return
        }

        if !chunks.isEmpty {
            let drained = chunks
            chunks.removeAll(keepingCapacity: true)
            bufferedBytes = 0

            for item in drained {
                let text = decodeChunkOnQueue(stream: item.stream, data: item.data, final: false)
                if !text.isEmpty {
                    onOutput(item.stream, text)
                }
            }
        }

        if final {
            for stream in [PluginProcessStream.stdout, .stderr] {
                if let carry = utf8CarryOver.removeValue(forKey: stream), !carry.isEmpty {
                    let text = PluginProcessRunner.decodeUTF8Lossy(carry)
                    if !text.isEmpty {
                        onOutput(stream, text)
                    }
                }
            }
        }
    }

    private func decodeChunkOnQueue(stream: PluginProcessStream, data: Data, final: Bool) -> String {
        var combined: Data
        if let carry = utf8CarryOver.removeValue(forKey: stream), !carry.isEmpty {
            combined = carry
            combined.append(data)
        } else {
            combined = data
        }

        guard !combined.isEmpty else { return "" }

        if final {
            return PluginProcessRunner.decodeUTF8Lossy(combined)
        }

        let trailingCount = Self.trailingIncompleteUTF8ByteCount(in: combined)
        if trailingCount > 0 {
            let splitIndex = combined.index(combined.endIndex, offsetBy: -trailingCount)
            utf8CarryOver[stream] = Data(combined[splitIndex...])
            let completePrefix = combined[..<splitIndex]
            return completePrefix.isEmpty ? "" : PluginProcessRunner.decodeUTF8Lossy(completePrefix)
        }

        return PluginProcessRunner.decodeUTF8Lossy(combined)
    }

    private static func trailingIncompleteUTF8ByteCount(in data: Data) -> Int {
        let count = data.count
        guard count > 0 else { return 0 }
        let maxLookback = min(3, count)
        for offset in 1...maxLookback {
            let byte = data[data.index(data.endIndex, offsetBy: -offset)]
            if (byte & 0xC0) == 0x80 {
                continue
            }
            let expectedLength: Int
            if (byte & 0xE0) == 0xC0 {
                expectedLength = 2
            } else if (byte & 0xF0) == 0xE0 {
                expectedLength = 3
            } else if (byte & 0xF8) == 0xF0 {
                expectedLength = 4
            } else {
                return 0
            }
            return offset < expectedLength ? offset : 0
        }
        return 0
    }

    private func handleTermination(exitCode: Int32) {
        process.terminationHandler = nil
        callbackQueue.async {
            self.didTerminate = true
            self.terminatedExitCode = exitCode
            self.maybeFinalizeExitOnQueue()
        }
    }

    private func maybeFinalizeExitOnQueue() {
        guard didTerminate, !hasNotifiedExit else { return }

        if killed {
            exitGraceWorkItem?.cancel()
            exitGraceWorkItem = nil
            cancelSourcesOnQueue()
            hasNotifiedExit = true
            onExit(self, terminatedExitCode)
            return
        }

        if stdoutEOF && stderrEOF {
            exitGraceWorkItem?.cancel()
            exitGraceWorkItem = nil
            flushBufferedOutputOnQueue(final: true)
            hasNotifiedExit = true
            onExit(self, terminatedExitCode)
            return
        }

        if exitGraceWorkItem == nil {
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.exitGraceWorkItem = nil
                self.cancelSourcesOnQueue()
                self.maybeFinalizeExitOnQueue()
            }
            exitGraceWorkItem = workItem
            callbackQueue.asyncAfter(deadline: .now() + Self.exitPipeGraceInterval, execute: workItem)
        }
    }
}
