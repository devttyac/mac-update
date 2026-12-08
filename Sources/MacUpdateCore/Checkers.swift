import Foundation

public enum TextSanitizer {
    public static func clean(_ raw: String, maxLength: Int = 200) -> String {
        // Strip ANSI escape sequences first.
        let withoutAnsi = raw.replacingOccurrences(
            of: #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#,
            with: "",
            options: .regularExpression
        )

        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(min(withoutAnsi.unicodeScalars.count, maxLength))

        var previousWasSpace = false
        for scalar in withoutAnsi.unicodeScalars {
            // Drop bidi override/isolate controls and ASCII control characters.
            if (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value) {
                continue
            }
            if scalar == "\n" || scalar == "\r" || scalar == "\t" {
                if !previousWasSpace && !scalars.isEmpty {
                    scalars.append(" ")
                    previousWasSpace = true
                }
                continue
            }
            if CharacterSet.controlCharacters.contains(scalar) {
                continue
            }
            scalars.append(scalar)
            previousWasSpace = (scalar == " ")
        }

        let collapsed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(max(0, maxLength - 1))) + "…"
    }
}

public protocol PackageChecker: Sendable {
    var label: String { get }
    func check() async -> CheckerReport
}

public struct BrewChecker: PackageChecker, Sendable {
    public let label = "Homebrew"
    private let managers: Set<PackageManagerKind> = [.homebrewFormula, .homebrewCask]
    private let runner: any CommandRunning
    private let executablePathProvider: @Sendable () -> String?

    public init(
        runner: any CommandRunning = ShellCommandRunner(timeoutSeconds: 120),
        executablePathProvider: @escaping @Sendable () -> String? = {
            ShellCommandRunner.findExecutable("brew", in: ShellCommandRunner.systemSearchPaths())
        }
    ) {
        self.runner = runner
        self.executablePathProvider = executablePathProvider
    }

    public func check() async -> CheckerReport {
        guard let brewPath = executablePathProvider() else {
            return CheckerReport(managerLabel: label, managers: managers, status: .unavailable)
        }

        let sysPath = ShellCommandRunner.systemSearchPaths().joined(separator: ":")
        do {
            let updateResult = try await runner.run(
                executable: brewPath,
                arguments: ["update", "--quiet"],
                environment: ["PATH": sysPath]
            )
            if updateResult.exitCode != 0 {
                let message = TextSanitizer.clean(updateResult.stderr)
                return CheckerReport(
                    managerLabel: label,
                    managers: managers,
                    status: .failed(message.isEmpty ? "brew update failed with exit code \(updateResult.exitCode)" : message)
                )
            }

            let outdatedResult = try await runner.run(
                executable: brewPath,
                arguments: ["outdated", "--json=v2"],
                environment: [
                    "PATH": sysPath,
                    "HOMEBREW_NO_AUTO_UPDATE": "1"
                ]
            )
            guard outdatedResult.exitCode == 0 else {
                let message = TextSanitizer.clean(outdatedResult.stderr)
                return CheckerReport(
                    managerLabel: label,
                    managers: managers,
                    status: .failed(message.isEmpty ? "brew outdated failed with exit code \(outdatedResult.exitCode)" : message)
                )
            }

            let packages = try Self.parseBrewOutdatedJSON(Data(outdatedResult.stdout.utf8))
            return CheckerReport(managerLabel: label, managers: managers, status: .ok(packages))
        } catch {
            return CheckerReport(managerLabel: label, managers: managers, status: .failed(TextSanitizer.clean(error.localizedDescription)))
        }
    }

    private struct BrewOutdatedResponse: Decodable {
        struct Formula: Decodable {
            let name: String
            let installedVersions: [String]?
            let currentVersion: String
            let pinned: Bool?

            enum CodingKeys: String, CodingKey {
                case name
                case installedVersions = "installed_versions"
                case currentVersion = "current_version"
                case pinned
            }
        }

        struct Cask: Decodable {
            let name: String
            let installedVersions: [String]?
            let currentVersion: String

            enum CodingKeys: String, CodingKey {
                case name
                case installedVersions = "installed_versions"
                case currentVersion = "current_version"
            }
        }

        let formulae: [Formula]?
        let casks: [Cask]?
    }

    public static func parseBrewOutdatedJSON(_ data: Data) throws -> [OutdatedPackage] {
        let trimmed = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return []
        }

        let decoded = try JSONDecoder().decode(BrewOutdatedResponse.self, from: data)
        var results: [OutdatedPackage] = []

        for formula in decoded.formulae ?? [] {
            if formula.pinned == true { continue }
            let installedList = formula.installedVersions ?? []
            let installed = installedList.isEmpty ? "unknown" : installedList.joined(separator: ", ")
            results.append(OutdatedPackage(
                manager: .homebrewFormula,
                name: TextSanitizer.clean(formula.name, maxLength: 100),
                currentVersion: TextSanitizer.clean(installed, maxLength: 64),
                latestVersion: TextSanitizer.clean(formula.currentVersion, maxLength: 64)
            ))
        }

        for cask in decoded.casks ?? [] {
            let installedList = cask.installedVersions ?? []
            let installed = installedList.isEmpty ? "unknown" : installedList.joined(separator: ", ")
            results.append(OutdatedPackage(
                manager: .homebrewCask,
                name: TextSanitizer.clean(cask.name, maxLength: 100),
                currentVersion: TextSanitizer.clean(installed, maxLength: 64),
                latestVersion: TextSanitizer.clean(cask.currentVersion, maxLength: 64)
            ))
        }

        return results
    }
}

public struct NpmChecker: PackageChecker, Sendable {
    public let label = "npm (Global)"
    private let managers: Set<PackageManagerKind> = [.npmGlobal]
    private let runner: any CommandRunning
    private let executablePathProvider: @Sendable () -> String?

    public init(
        runner: any CommandRunning = ShellCommandRunner(),
        executablePathProvider: @escaping @Sendable () -> String? = {
            ShellCommandRunner.findExecutable("npm", in: ShellCommandRunner.nodeSearchPaths())
        }
    ) {
        self.runner = runner
        self.executablePathProvider = executablePathProvider
    }

    public func check() async -> CheckerReport {
        guard let npmPath = executablePathProvider() else {
            return CheckerReport(managerLabel: label, managers: managers, status: .unavailable)
        }

        let nodePath = ShellCommandRunner.nodeSearchPaths().joined(separator: ":")
        do {
            let result = try await runner.run(
                executable: npmPath,
                arguments: ["outdated", "-g", "--depth=0", "--json"],
                environment: ["PATH": nodePath]
            )
            // npm outdated exits 0 when up to date, and 1 when outdated packages exist OR on error.
            guard result.exitCode == 0 || result.exitCode == 1 else {
                let message = TextSanitizer.clean(result.stderr)
                return CheckerReport(
                    managerLabel: label,
                    managers: managers,
                    status: .failed(message.isEmpty ? "npm outdated failed with exit code \(result.exitCode)" : message)
                )
            }

            let trimmedOut = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedErr = TextSanitizer.clean(result.stderr)
            if result.exitCode == 1 && trimmedOut.isEmpty && !trimmedErr.isEmpty {
                return CheckerReport(managerLabel: label, managers: managers, status: .failed(trimmedErr))
            }

            let packages = try Self.parseNpmOutdatedJSON(Data(result.stdout.utf8))
            return CheckerReport(managerLabel: label, managers: managers, status: .ok(packages))
        } catch {
            return CheckerReport(managerLabel: label, managers: managers, status: .failed(TextSanitizer.clean(error.localizedDescription)))
        }
    }

    public static func parseNpmOutdatedJSON(_ data: Data) throws -> [OutdatedPackage] {
        try NodeOutdatedParser.parse(data, manager: .npmGlobal)
    }
}

private enum NodeOutdatedError: Error, LocalizedError {
    case registryError(String)

    var errorDescription: String? {
        switch self {
        case let .registryError(message):
            return message
        }
    }
}

private enum NodeOutdatedParser {
    private struct Entry: Decodable {
        let current: String?
        let latest: String?
    }

    private struct ErrorEnvelope: Decodable {
        struct Detail: Decodable {
            let code: String?
            let summary: String?
            let message: String?
        }

        let error: Detail?
    }

    static func parse(_ data: Data, manager: PackageManagerKind) throws -> [OutdatedPackage] {
        let trimmed = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == "{}" {
            return []
        }

        if let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data),
           let err = envelope.error {
            let msg = err.summary ?? err.message ?? err.code ?? "Registry error"
            throw NodeOutdatedError.registryError(TextSanitizer.clean(msg))
        }

        let decoded = try JSONDecoder().decode([String: Entry].self, from: data)
        return decoded
            .compactMap { name, entry -> OutdatedPackage? in
                guard let latest = entry.latest, !latest.isEmpty else { return nil }
                let current = entry.current ?? "missing"
                if current == latest { return nil }
                return OutdatedPackage(
                    manager: manager,
                    name: TextSanitizer.clean(name, maxLength: 100),
                    currentVersion: TextSanitizer.clean(current, maxLength: 64),
                    latestVersion: TextSanitizer.clean(latest, maxLength: 64)
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

public struct PnpmChecker: PackageChecker, Sendable {
    public let label = "pnpm (Global)"
    private let managers: Set<PackageManagerKind> = [.pnpmGlobal]
    private let runner: any CommandRunning
    private let executablePathProvider: @Sendable () -> String?
    private let homeDirectory: URL

    public init(
        runner: any CommandRunning = ShellCommandRunner(),
        executablePathProvider: @escaping @Sendable () -> String? = {
            ShellCommandRunner.findExecutable("pnpm", in: ShellCommandRunner.nodeSearchPaths())
        },
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.runner = runner
        self.executablePathProvider = executablePathProvider
        self.homeDirectory = homeDirectory
    }

    public func check() async -> CheckerReport {
        guard let pnpmPath = executablePathProvider() else {
            return CheckerReport(managerLabel: label, managers: managers, status: .unavailable)
        }

        var env: [String: String] = [
            "PATH": ShellCommandRunner.nodeSearchPaths(homeDirectory: homeDirectory).joined(separator: ":")
        ]
        if ProcessInfo.processInfo.environment["PNPM_HOME"]?.isEmpty ?? true {
            let pnpmHome = homeDirectory.appendingPathComponent("Library/pnpm")
            if FileManager.default.fileExists(atPath: pnpmHome.path) {
                env["PNPM_HOME"] = pnpmHome.path
            }
        }

        do {
            let result = try await runner.run(
                executable: pnpmPath,
                arguments: ["outdated", "-g", "--format", "json"],
                environment: env
            )
            guard result.exitCode == 0 || result.exitCode == 1 else {
                let message = TextSanitizer.clean(result.stderr)
                return CheckerReport(
                    managerLabel: label,
                    managers: managers,
                    status: .failed(message.isEmpty ? "pnpm outdated failed with exit code \(result.exitCode)" : message)
                )
            }

            let trimmedOut = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedErr = TextSanitizer.clean(result.stderr)
            if result.exitCode == 1 && trimmedOut.isEmpty && !trimmedErr.isEmpty {
                return CheckerReport(managerLabel: label, managers: managers, status: .failed(trimmedErr))
            }

            let packages = try Self.parsePnpmOutdatedJSON(Data(result.stdout.utf8))
            return CheckerReport(managerLabel: label, managers: managers, status: .ok(packages))
        } catch {
            return CheckerReport(managerLabel: label, managers: managers, status: .failed(TextSanitizer.clean(error.localizedDescription)))
        }
    }

    public static func parsePnpmOutdatedJSON(_ data: Data) throws -> [OutdatedPackage] {
        try NodeOutdatedParser.parse(data, manager: .pnpmGlobal)
    }
}

public struct SoftwareUpdateChecker: PackageChecker, Sendable {
    public let label = "macOS System"
    private let managers: Set<PackageManagerKind> = [.macOS]
    private let runner: any CommandRunning
    private let executablePath: String

    public init(
        runner: any CommandRunning = ShellCommandRunner(timeoutSeconds: 120),
        executablePath: String = "/usr/sbin/softwareupdate"
    ) {
        self.runner = runner
        self.executablePath = executablePath
    }

    public func check() async -> CheckerReport {
        do {
            let result = try await runner.run(
                executable: executablePath,
                arguments: ["--list"],
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            )
            guard result.exitCode == 0 else {
                let message = TextSanitizer.clean(result.stderr)
                return CheckerReport(
                    managerLabel: label,
                    managers: managers,
                    status: .failed(message.isEmpty ? "softwareupdate failed with exit code \(result.exitCode)" : message)
                )
            }
            let combined = [result.stdout, result.stderr].joined(separator: "\n")
            let packages = Self.parseSoftwareUpdateOutput(combined)
            return CheckerReport(managerLabel: label, managers: managers, status: .ok(packages))
        } catch {
            return CheckerReport(managerLabel: label, managers: managers, status: .failed(TextSanitizer.clean(error.localizedDescription)))
        }
    }

    public static func parseSoftwareUpdateOutput(_ text: String) -> [OutdatedPackage] {
        let lines = text.components(separatedBy: .newlines)
        var results: [OutdatedPackage] = []
        var index = 0

        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("* Label:") {
                let labelValue = trimmed.dropFirst("* Label:".count).trimmingCharacters(in: .whitespaces)
                var title = labelValue
                var version = "available"

                if index + 1 < lines.count {
                    let nextLine = lines[index + 1].trimmingCharacters(in: .whitespaces)
                    if nextLine.contains("Title:") || nextLine.contains("Version:") {
                        if let parsedTitle = extractField("Title", from: nextLine), !parsedTitle.isEmpty {
                            title = parsedTitle
                        }
                        if let parsedVersion = extractField("Version", from: nextLine), !parsedVersion.isEmpty {
                            version = parsedVersion
                        }
                        index += 1
                    }
                }

                results.append(OutdatedPackage(
                    manager: .macOS,
                    name: TextSanitizer.clean(title, maxLength: 100),
                    currentVersion: "installed",
                    latestVersion: TextSanitizer.clean(version, maxLength: 64)
                ))
            }
            index += 1
        }

        return results
    }

    private static func extractField(_ key: String, from line: String) -> String? {
        let marker = "\(key):"
        guard let startRange = line.range(of: marker) else { return nil }
        let remainder = line[startRange.upperBound...]

        let nextKeys = ["Title:", "Version:", "Size:", "Recommended:", "Action:", "Restart:"]
        var endIndex = remainder.endIndex
        for nextKey in nextKeys where nextKey != marker {
            if let keyRange = remainder.range(of: nextKey), keyRange.lowerBound < endIndex {
                endIndex = keyRange.lowerBound
            }
        }

        let slice = remainder[..<endIndex]
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",")))
        return slice.isEmpty ? nil : slice
    }
}

public struct MasChecker: PackageChecker, Sendable {
    public let label = "Mac App Store"
    private let managers: Set<PackageManagerKind> = [.mas]
    private let runner: any CommandRunning
    private let executablePathProvider: @Sendable () -> String?

    public init(
        runner: any CommandRunning = ShellCommandRunner(),
        executablePathProvider: @escaping @Sendable () -> String? = {
            ShellCommandRunner.findExecutable("mas", in: ShellCommandRunner.systemSearchPaths())
        }
    ) {
        self.runner = runner
        self.executablePathProvider = executablePathProvider
    }

    public func check() async -> CheckerReport {
        guard let masPath = executablePathProvider() else {
            return CheckerReport(managerLabel: label, managers: managers, status: .unavailable)
        }

        let sysPath = ShellCommandRunner.systemSearchPaths().joined(separator: ":")
        do {
            let result = try await runner.run(
                executable: masPath,
                arguments: ["outdated"],
                environment: ["PATH": sysPath]
            )
            guard result.exitCode == 0 else {
                let message = TextSanitizer.clean(result.stderr)
                return CheckerReport(
                    managerLabel: label,
                    managers: managers,
                    status: .failed(message.isEmpty ? "mas outdated failed with exit code \(result.exitCode)" : message)
                )
            }
            let packages = Self.parseMasOutdatedOutput(result.stdout)
            return CheckerReport(managerLabel: label, managers: managers, status: .ok(packages))
        } catch {
            return CheckerReport(managerLabel: label, managers: managers, status: .failed(TextSanitizer.clean(error.localizedDescription)))
        }
    }

    // Linear-time parsing of "<id> <name> (<current> -> <latest>)" that tolerates parentheses in app names.
    public static func parseMasOutdatedOutput(_ text: String) -> [OutdatedPackage] {
        text
            .components(separatedBy: .newlines)
            .compactMap { rawLine -> OutdatedPackage? in
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty, line.hasSuffix(")") else { return nil }

                guard let firstSpace = line.firstIndex(where: { $0.isWhitespace }) else { return nil }
                let idPart = line[..<firstSpace]
                guard !idPart.isEmpty, idPart.allSatisfy(\.isNumber) else { return nil }

                let afterID = line[firstSpace...].drop(while: { $0.isWhitespace })
                guard let openParen = afterID.range(of: " (", options: .backwards) else { return nil }

                let name = String(afterID[..<openParen.lowerBound]).trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return nil }

                let versionInterior = afterID[openParen.upperBound..<afterID.index(before: afterID.endIndex)]
                guard let arrowRange = versionInterior.range(of: " -> ") else { return nil }

                let currentVersion = String(versionInterior[..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let latestVersion = String(versionInterior[arrowRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                guard !currentVersion.isEmpty, !latestVersion.isEmpty else { return nil }

                return OutdatedPackage(
                    manager: .mas,
                    name: TextSanitizer.clean(name, maxLength: 100),
                    currentVersion: TextSanitizer.clean(currentVersion, maxLength: 64),
                    latestVersion: TextSanitizer.clean(latestVersion, maxLength: 64)
                )
            }
    }
}

public struct UpdateCoordinator: Sendable {
    private let checkers: [any PackageChecker]

    public init(checkers: [any PackageChecker] = [
        BrewChecker(),
        NpmChecker(),
        PnpmChecker(),
        SoftwareUpdateChecker(),
        MasChecker()
    ]) {
        self.checkers = checkers
    }

    public func checkAll() async -> UpdateSnapshot {
        let reports = await withTaskGroup(of: (Int, CheckerReport).self, returning: [CheckerReport].self) { group in
            for (index, checker) in checkers.enumerated() {
                group.addTask {
                    (index, await checker.check())
                }
            }

            var ordered = Array<CheckerReport?>(repeating: nil, count: checkers.count)
            for await (index, report) in group {
                ordered[index] = report
            }
            return ordered.compactMap { $0 }
        }

        return UpdateSnapshot(checkedAt: Date(), reports: reports)
    }
}
