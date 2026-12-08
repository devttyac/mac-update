import Darwin
import Foundation

public enum CommandRunnerError: Error, LocalizedError, Sendable, Equatable {
    case timedOut(executable: String, seconds: Int)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case let .timedOut(executable, seconds):
            let name = URL(fileURLWithPath: executable).lastPathComponent
            return "\(name) timed out after \(seconds)s"
        case .cancelled:
            return "Command was cancelled"
        }
    }
}

public struct CommandOutput: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol CommandRunning: Sendable {
    func run(executable: String, arguments: [String], environment: [String: String]?) async throws -> CommandOutput
}

public extension CommandRunning {
    func run(executable: String, arguments: [String]) async throws -> CommandOutput {
        try await run(executable: executable, arguments: arguments, environment: nil)
    }
}

public struct ShellCommandRunner: CommandRunning, Sendable {
    private static let runnerQueue = DispatchQueue(
        label: "io.github.devttyac.mac-update.runner",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private static let maxOutputBytes = 4 * 1024 * 1024
    private static let readChunkSize = 65_536
    private static let allowedExactEnvKeys: Set<String> = [
        "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "TERM",
        "PNPM_HOME", "NVM_DIR",
        "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "ALL_PROXY",
        "http_proxy", "https_proxy", "no_proxy", "all_proxy"
    ]

    private let timeoutSeconds: Int

    public init(timeoutSeconds: Int = 90) {
        self.timeoutSeconds = timeoutSeconds
    }

    public func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil
    ) async throws -> CommandOutput {
        let timeout = timeoutSeconds

        final class DataBox: @unchecked Sendable {
            var data = Data()
        }

        final class ExecutionState: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<CommandOutput, Error>?
            private var process: Process?
            private var timeoutItem: DispatchWorkItem?
            private var killItem: DispatchWorkItem?
            private var terminalError: Error?

            func attach(
                continuation: CheckedContinuation<CommandOutput, Error>,
                process: Process,
                timeoutItem: DispatchWorkItem
            ) {
                lock.lock()
                self.continuation = continuation
                self.process = process
                self.timeoutItem = timeoutItem
                lock.unlock()
            }

            func finishNormally(out: Data, err: Data, status: Int32) {
                lock.lock()
                timeoutItem?.cancel()
                killItem?.cancel()
                timeoutItem = nil
                killItem = nil
                let cont = continuation
                continuation = nil
                let errOverride = terminalError
                lock.unlock()

                if let errOverride {
                    cont?.resume(throwing: errOverride)
                } else {
                    let stdout = String(data: out, encoding: .utf8) ?? ""
                    let stderr = String(data: err, encoding: .utf8) ?? ""
                    cont?.resume(returning: CommandOutput(exitCode: status, stdout: stdout, stderr: stderr))
                }
            }

            func fail(with error: Error) {
                lock.lock()
                timeoutItem?.cancel()
                killItem?.cancel()
                timeoutItem = nil
                killItem = nil
                let cont = continuation
                continuation = nil
                lock.unlock()

                cont?.resume(throwing: error)
            }

            func abort(with error: Error) {
                lock.lock()
                if terminalError == nil {
                    terminalError = error
                }
                timeoutItem?.cancel()
                timeoutItem = nil
                let proc = process
                let cont = continuation
                continuation = nil

                var scheduledKill: DispatchWorkItem?
                if let proc, proc.isRunning, killItem == nil {
                    let pid = proc.processIdentifier
                    let work = DispatchWorkItem {
                        if proc.isRunning {
                            _ = Darwin.kill(pid, SIGKILL)
                        }
                    }
                    killItem = work
                    scheduledKill = work
                }
                lock.unlock()

                if let proc, proc.isRunning {
                    proc.terminate()
                }
                if let scheduledKill {
                    ShellCommandRunner.runnerQueue.asyncAfter(deadline: .now() + .seconds(2), execute: scheduledKill)
                }
                cont?.resume(throwing: error)
            }
        }

        let state = ExecutionState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.runnerQueue.async {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executable)
                    process.arguments = arguments

                    var env = Self.sanitizedEnvironment()
                    if let environment {
                        for (key, value) in environment {
                            env[key] = value
                        }
                    }
                    if env["PATH"] == nil {
                        let searchPath = Self.resolvedSearchPaths().joined(separator: ":")
                        env["PATH"] = searchPath
                    }
                    process.environment = env

                    let stdoutPipe = Pipe()
                    let stderrPipe = Pipe()
                    process.standardOutput = stdoutPipe
                    process.standardError = stderrPipe

                    let timeoutItem = DispatchWorkItem {
                        state.abort(with: CommandRunnerError.timedOut(executable: executable, seconds: timeout))
                    }
                    state.attach(continuation: continuation, process: process, timeoutItem: timeoutItem)

                    let group = DispatchGroup()
                    let outBox = DataBox()
                    let errBox = DataBox()
                    let outHandle = stdoutPipe.fileHandleForReading
                    let errHandle = stderrPipe.fileHandleForReading

                    group.enter()
                    process.terminationHandler = { _ in
                        group.leave()
                    }

                    do {
                        try process.run()
                    } catch {
                        process.terminationHandler = nil
                        group.leave()
                        state.fail(with: error)
                        return
                    }

                    Self.runnerQueue.asyncAfter(deadline: .now() + .seconds(timeout), execute: timeoutItem)

                    group.enter()
                    Self.runnerQueue.async {
                        outBox.data = Self.readCapped(from: outHandle)
                        group.leave()
                    }

                    group.enter()
                    Self.runnerQueue.async {
                        errBox.data = Self.readCapped(from: errHandle)
                        group.leave()
                    }

                    group.notify(queue: Self.runnerQueue) {
                        state.finishNormally(
                            out: outBox.data,
                            err: errBox.data,
                            status: process.terminationStatus
                        )
                    }
                }
            }
        } onCancel: {
            state.abort(with: CommandRunnerError.cancelled)
        }
    }

    private static func readCapped(from handle: FileHandle) -> Data {
        var buffer = Data()
        while true {
            guard let chunk = try? handle.read(upToCount: readChunkSize), !chunk.isEmpty else {
                break
            }
            if buffer.count < maxOutputBytes {
                let remaining = maxOutputBytes - buffer.count
                if chunk.count <= remaining {
                    buffer.append(chunk)
                } else {
                    buffer.append(chunk.prefix(remaining))
                }
            }
        }
        return buffer
    }

    public static func sanitizedEnvironment(
        source: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var filtered: [String: String] = [:]
        for (key, value) in source {
            if allowedExactEnvKeys.contains(key) || key.hasPrefix("LC_") || key.hasPrefix("HOMEBREW_") {
                filtered[key] = value
            }
        }
        return filtered
    }

    public static func systemSearchPaths() -> [String] {
        [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
    }

    public static func nodeSearchPaths(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [String] {
        var paths: [String] = []

        if let nvmNodeBin = preferredNvmNodeBin(homeDirectory: homeDirectory, fileManager: fileManager) {
            paths.append(nvmNodeBin)
        }

        paths.append(contentsOf: [
            homeDirectory.appendingPathComponent(".volta/bin").path,
            homeDirectory.appendingPathComponent(".fnm/current/bin").path,
            homeDirectory.appendingPathComponent(".asdf/shims").path,
            homeDirectory.appendingPathComponent("Library/pnpm/bin").path,
            homeDirectory.appendingPathComponent("Library/pnpm").path,
            homeDirectory.appendingPathComponent(".local/bin").path
        ])
        paths.append(contentsOf: systemSearchPaths())

        return paths
    }

    public static func resolvedSearchPaths(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [String] {
        nodeSearchPaths(homeDirectory: homeDirectory, fileManager: fileManager)
    }

    public static func preferredNvmNodeBin(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> String? {
        let nvmDir = homeDirectory.appendingPathComponent(".nvm/versions/node")
        guard let entries = try? fileManager.contentsOfDirectory(
            at: nvmDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        // Respect ~/.nvm/alias/default when it names a concrete version or major prefix.
        let aliasURL = homeDirectory.appendingPathComponent(".nvm/alias/default")
        if let rawAlias = try? String(contentsOf: aliasURL, encoding: .utf8) {
            let alias = rawAlias.trimmingCharacters(in: .whitespacesAndNewlines)
            if !alias.isEmpty {
                let normalizedAlias = alias.hasPrefix("v") ? alias : "v\(alias)"
                let matching = entries
                    .filter { entry in
                        let name = entry.lastPathComponent
                        return name == normalizedAlias || name.hasPrefix("\(normalizedAlias).")
                    }
                    .sorted { compareSemverTags($0.lastPathComponent, $1.lastPathComponent) == .orderedDescending }
                for entry in matching {
                    let binPath = entry.appendingPathComponent("bin").path
                    if fileManager.fileExists(atPath: binPath) {
                        return binPath
                    }
                }
            }
        }

        let sorted = entries.sorted { lhs, rhs in
            compareSemverTags(lhs.lastPathComponent, rhs.lastPathComponent) == .orderedDescending
        }

        for entry in sorted {
            let binPath = entry.appendingPathComponent("bin").path
            if fileManager.fileExists(atPath: binPath) {
                return binPath
            }
        }
        return nil
    }

    public static func findExecutable(
        _ name: String,
        in paths: [String] = resolvedSearchPaths(),
        fileManager: FileManager = .default
    ) -> String? {
        if name.hasPrefix("/") {
            return isRegularExecutable(atPath: name, fileManager: fileManager) ? name : nil
        }
        for directory in paths {
            let candidate = URL(fileURLWithPath: directory).appendingPathComponent(name).path
            if isRegularExecutable(atPath: candidate, fileManager: fileManager) {
                return candidate
            }
        }
        return nil
    }

    private static func isRegularExecutable(atPath path: String, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }
        return fileManager.isExecutableFile(atPath: path)
    }

    public static func compareSemverTags(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftParsed = parseSemver(lhs)
        let rightParsed = parseSemver(rhs)

        let maxCount = max(leftParsed.numbers.count, rightParsed.numbers.count)
        for index in 0..<maxCount {
            let left = index < leftParsed.numbers.count ? leftParsed.numbers[index] : 0
            let right = index < rightParsed.numbers.count ? rightParsed.numbers[index] : 0
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
        }

        // Stable release (isPrerelease == false) outranks pre-release of the same version.
        if leftParsed.isPrerelease != rightParsed.isPrerelease {
            return leftParsed.isPrerelease ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    private static func parseSemver(_ raw: String) -> (numbers: [Int], isPrerelease: Bool) {
        let stripped = raw.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let parts = stripped.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numeric = parts[0].split(separator: ".").map { Int($0) ?? 0 }
        let isPrerelease = parts.count > 1
        return (numeric, isPrerelease)
    }
}
