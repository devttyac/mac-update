import Foundation
import MacUpdateCore

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ context: String = "") throws {
    if actual != expected {
        let prefix = context.isEmpty ? "" : "\(context): "
        throw TestFailure(description: "\(prefix)expected \(expected), got \(actual)")
    }
}

func assertTrue(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw TestFailure(description: message)
    }
}

struct MockCommandRunner: CommandRunning, Sendable {
    let handler: @Sendable (String, [String], [String: String]?) async throws -> CommandOutput

    func run(
        executable: String,
        arguments: [String],
        environment: [String: String]?
    ) async throws -> CommandOutput {
        try await handler(executable, arguments, environment)
    }
}

@main
struct CheckersTestsRunner {
    static func main() async {
        let tests: [(String, @Sendable () async throws -> Void)] = [
            ("parseBrewOutdatedJSONFormulaeAndCasks", testParseBrewOutdatedJSONFormulaeAndCasks),
            ("parseBrewOutdatedJSONEmpty", testParseBrewOutdatedJSONEmpty),
            ("parseNpmOutdatedJSONMultipleAndMissingCurrent", testParseNpmOutdatedJSONMultipleAndMissingCurrent),
            ("parseNpmOutdatedJSONEmpty", testParseNpmOutdatedJSONEmpty),
            ("parseSoftwareUpdateOutput", testParseSoftwareUpdateOutput),
            ("parseSoftwareUpdateOutputNoUpdates", testParseSoftwareUpdateOutputNoUpdates),
            ("parseMasOutdatedOutput", testParseMasOutdatedOutput),
            ("parseMasOutdatedWithParentheses", testParseMasOutdatedWithParentheses),
            ("notificationDeduplicatorStateTransitions", testNotificationDeduplicatorStateTransitions),
            ("notificationDeduplicatorPreservesFailedManagers", testNotificationDeduplicatorPreservesFailedManagers),
            ("resolvedSearchPathsPrecedence", testResolvedSearchPathsPrecedence),
            ("parsePnpmOutdatedJSON", testParsePnpmOutdatedJSON),
            ("parsePnpmOutdatedJSONEmpty", testParsePnpmOutdatedJSONEmpty),
            ("npmCheckerExit1EmptyStdoutWithStderrFails", testNpmCheckerExit1EmptyStdoutWithStderrFails),
            ("npmCheckerErrorJSONFailsCleanly", testNpmCheckerErrorJSONFailsCleanly),
            ("npmParserSkipsMissingLatest", testNpmParserSkipsMissingLatest),
            ("findExecutableRejectsDirectories", testFindExecutableRejectsDirectories)
        ]

        var passed = 0
        var failed = 0

        for (name, testFn) in tests {
            do {
                try await testFn()
                print("PASS \(name)")
                passed += 1
            } catch {
                print("FAIL \(name): \(error)")
                failed += 1
            }
        }

        print("Summary: \(passed)/\(tests.count) tests passed")
        if failed > 0 {
            exit(1)
        }
    }

    @Sendable
    static func testParseBrewOutdatedJSONFormulaeAndCasks() throws {
        let json = """
        {
          "formulae": [
            {
              "name": "git",
              "installed_versions": ["2.46.0"],
              "current_version": "2.47.0",
              "pinned": false,
              "pinned_version": null
            },
            {
              "name": "python@3.12",
              "installed_versions": ["3.12.6"],
              "current_version": "3.12.7",
              "pinned": true,
              "pinned_version": "3.12.6"
            }
          ],
          "casks": [
            {
              "name": "firefox",
              "installed_versions": ["130.0"],
              "current_version": "131.0"
            }
          ]
        }
        """

        let packages = try BrewChecker.parseBrewOutdatedJSON(Data(json.utf8))
        try assertEqual(packages.count, 2, "count")
        try assertEqual(packages[0], OutdatedPackage(
            manager: .homebrewFormula,
            name: "git",
            currentVersion: "2.46.0",
            latestVersion: "2.47.0"
        ), "formula")
        try assertEqual(packages[1], OutdatedPackage(
            manager: .homebrewCask,
            name: "firefox",
            currentVersion: "130.0",
            latestVersion: "131.0"
        ), "cask")
    }

    @Sendable
    static func testParseBrewOutdatedJSONEmpty() throws {
        let json = #"{"formulae": [], "casks": []}"#
        let packages = try BrewChecker.parseBrewOutdatedJSON(Data(json.utf8))
        try assertTrue(packages.isEmpty, "expected empty brew outdated result")
    }

    @Sendable
    static func testParseNpmOutdatedJSONMultipleAndMissingCurrent() throws {
        let json = """
        {
          "typescript": {
            "current": "5.5.4",
            "wanted": "5.6.3",
            "latest": "5.7.2"
          },
          "npm": {
            "wanted": "10.9.0",
            "latest": "10.9.0"
          }
        }
        """

        let packages = try NpmChecker.parseNpmOutdatedJSON(Data(json.utf8))
        try assertEqual(packages.count, 2, "count")
        try assertEqual(packages[0], OutdatedPackage(
            manager: .npmGlobal,
            name: "npm",
            currentVersion: "missing",
            latestVersion: "10.9.0"
        ), "npm")
        try assertEqual(packages[1], OutdatedPackage(
            manager: .npmGlobal,
            name: "typescript",
            currentVersion: "5.5.4",
            latestVersion: "5.7.2"
        ), "typescript")
    }

    @Sendable
    static func testParseNpmOutdatedJSONEmpty() throws {
        try assertTrue(try NpmChecker.parseNpmOutdatedJSON(Data("{}".utf8)).isEmpty, "expected empty for {}")
        try assertTrue(try NpmChecker.parseNpmOutdatedJSON(Data("".utf8)).isEmpty, "expected empty for empty string")
    }

    @Sendable
    static func testParseSoftwareUpdateOutput() throws {
        let output = """
        Software Update Tool

        Finding available software
        Software Update found the following new or updated software:
        * Label: macOS Sequoia 15.1-24B83
        \tTitle: macOS Sequoia 15.1, Version: 15.1, Size: 3456789K, Recommended: YES, Action: restart,
        * Label: Command Line Tools for Xcode-16.1
        \tTitle: Command Line Tools for Xcode, Version: 16.1, Size: 765432K, Recommended: YES,
        """

        let packages = SoftwareUpdateChecker.parseSoftwareUpdateOutput(output)
        try assertEqual(packages.count, 2, "count")
        try assertEqual(packages[0], OutdatedPackage(
            manager: .macOS,
            name: "macOS Sequoia 15.1",
            currentVersion: "installed",
            latestVersion: "15.1"
        ), "macOS")
        try assertEqual(packages[1], OutdatedPackage(
            manager: .macOS,
            name: "Command Line Tools for Xcode",
            currentVersion: "installed",
            latestVersion: "16.1"
        ), "CLT")
    }

    @Sendable
    static func testParseSoftwareUpdateOutputNoUpdates() throws {
        let output = """
        Software Update Tool

        Finding available software
        No new software available.
        """
        try assertTrue(SoftwareUpdateChecker.parseSoftwareUpdateOutput(output).isEmpty, "expected no software updates")
    }

    @Sendable
    static func testParseMasOutdatedOutput() throws {
        let output = """
        497799835 Xcode (15.4 -> 16.0)
        409183694 Keynote (14.1 -> 14.2)
        """

        let packages = MasChecker.parseMasOutdatedOutput(output)
        try assertEqual(packages.count, 2, "count")
        try assertEqual(packages[0], OutdatedPackage(
            manager: .mas,
            name: "Xcode",
            currentVersion: "15.4",
            latestVersion: "16.0"
        ), "Xcode")
        try assertEqual(packages[1], OutdatedPackage(
            manager: .mas,
            name: "Keynote",
            currentVersion: "14.1",
            latestVersion: "14.2"
        ), "Keynote")
        try assertTrue(MasChecker.parseMasOutdatedOutput("").isEmpty, "expected empty for blank mas output")
    }

    @Sendable
    static func testParseMasOutdatedWithParentheses() throws {
        let output = "123456789 Goodnotes 6 (Notes & PDF) (6.3.1 -> 6.4.0)"
        let packages = MasChecker.parseMasOutdatedOutput(output)
        try assertEqual(packages.count, 1, "count")
        try assertEqual(packages[0], OutdatedPackage(
            manager: .mas,
            name: "Goodnotes 6 (Notes & PDF)",
            currentVersion: "6.3.1",
            latestVersion: "6.4.0"
        ), "Goodnotes")
    }

    @Sendable
    static func testNotificationDeduplicatorStateTransitions() throws {
        var deduplicator = NotificationDeduplicator()
        let git = OutdatedPackage(manager: .homebrewFormula, name: "git", currentVersion: "2.46.0", latestVersion: "2.47.0")
        let node = OutdatedPackage(manager: .npmGlobal, name: "npm", currentVersion: "10.8.0", latestVersion: "10.9.0")

        try assertEqual(deduplicator.newPackagesToNotify(from: [git]), [git], "first alert")
        try assertTrue(deduplicator.newPackagesToNotify(from: [git]).isEmpty, "repeat check should not re-alert")
        try assertEqual(deduplicator.newPackagesToNotify(from: [git, node]), [node], "new package only")
        try assertTrue(deduplicator.newPackagesToNotify(from: []).isEmpty, "clearing to empty")
        try assertEqual(deduplicator.newPackagesToNotify(from: [git]), [git], "reappear after clear")
    }

    @Sendable
    static func testNotificationDeduplicatorPreservesFailedManagers() throws {
        var deduplicator = NotificationDeduplicator()
        let git = OutdatedPackage(manager: .homebrewFormula, name: "git", currentVersion: "2.46.0", latestVersion: "2.47.0")
        let npm = OutdatedPackage(manager: .npmGlobal, name: "npm", currentVersion: "10.8.0", latestVersion: "10.9.0")

        _ = deduplicator.newPackagesToNotify(from: [git, npm])
        // Simulate transient Homebrew failure where git is absent from current packages.
        let onFailure = deduplicator.newPackagesToNotify(from: [npm], failedManagers: [.homebrewFormula, .homebrewCask])
        try assertTrue(onFailure.isEmpty, "no new alert while brew failed")

        // When Homebrew recovers with the same git update, do not re-alert.
        let onRecovery = deduplicator.newPackagesToNotify(from: [git, npm])
        try assertTrue(onRecovery.isEmpty, "git fingerprint should have been preserved across transient failure")
    }

    @Sendable
    static func testResolvedSearchPathsPrecedence() throws {
        let fm = FileManager.default
        let testId = "macupdate-test-\(UUID().uuidString)"
        let tempHome = fm.temporaryDirectory.appendingPathComponent(testId)
        let nvmBin = tempHome.appendingPathComponent(".nvm/versions/node/v24.14.1/bin")
        try fm.createDirectory(at: nvmBin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempHome) }

        let paths = ShellCommandRunner.resolvedSearchPaths(homeDirectory: tempHome, fileManager: fm)
        guard let nvmIndex = paths.firstIndex(where: { $0.hasSuffix("/\(testId)/.nvm/versions/node/v24.14.1/bin") }) else {
            throw TestFailure(description: "expected nvm bin path ending in /\(testId)/.nvm/versions/node/v24.14.1/bin in \(paths)")
        }
        guard let brewIndex = paths.firstIndex(of: "/opt/homebrew/bin") else {
            throw TestFailure(description: "expected /opt/homebrew/bin in resolvedSearchPaths")
        }
        try assertTrue(nvmIndex < brewIndex, "expected nvm (\(nvmIndex)) to precede /opt/homebrew/bin (\(brewIndex))")
    }

    @Sendable
    static func testParsePnpmOutdatedJSON() throws {
        let json = """
        {
          "turbo": {
            "current": "2.3.0",
            "latest": "2.4.1",
            "wanted": "2.4.1"
          }
        }
        """
        let packages = try PnpmChecker.parsePnpmOutdatedJSON(Data(json.utf8))
        try assertEqual(packages.count, 1, "count")
        try assertEqual(packages[0], OutdatedPackage(
            manager: .pnpmGlobal,
            name: "turbo",
            currentVersion: "2.3.0",
            latestVersion: "2.4.1"
        ), "turbo")
    }

    @Sendable
    static func testParsePnpmOutdatedJSONEmpty() throws {
        try assertTrue(try PnpmChecker.parsePnpmOutdatedJSON(Data("{}".utf8)).isEmpty, "expected empty for {}")
        try assertTrue(try PnpmChecker.parsePnpmOutdatedJSON(Data("".utf8)).isEmpty, "expected empty for empty string")
    }

    @Sendable
    static func testNpmCheckerExit1EmptyStdoutWithStderrFails() async throws {
        let runner = MockCommandRunner { _, _, _ in
            CommandOutput(exitCode: 1, stdout: "", stderr: "npm error ENOTFOUND registry.npmjs.org")
        }
        let checker = NpmChecker(runner: runner, executablePathProvider: { "/usr/local/bin/npm" })
        let report = await checker.check()
        if case let .failed(message) = report.status {
            try assertTrue(message.contains("ENOTFOUND"), "expected ENOTFOUND in failure message, got: \(message)")
        } else {
            throw TestFailure(description: "expected .failed status, got \(report.status)")
        }
    }

    @Sendable
    static func testNpmCheckerErrorJSONFailsCleanly() async throws {
        let errorJSON = #"{"error":{"code":"ENOTFOUND","summary":"request to https://registry.npmjs.org/npm failed"}}"#
        let runner = MockCommandRunner { _, _, _ in
            CommandOutput(exitCode: 1, stdout: errorJSON, stderr: "")
        }
        let checker = NpmChecker(runner: runner, executablePathProvider: { "/usr/local/bin/npm" })
        let report = await checker.check()
        if case let .failed(message) = report.status {
            try assertTrue(message.contains("registry.npmjs.org"), "expected summary in failure message, got: \(message)")
        } else {
            throw TestFailure(description: "expected .failed status, got \(report.status)")
        }
    }

    @Sendable
    static func testNpmParserSkipsMissingLatest() throws {
        let json = """
        {
          "linked-pkg": {
            "current": "1.0.0"
          },
          "typescript": {
            "current": "5.5.0",
            "latest": "5.7.0"
          }
        }
        """
        let packages = try NpmChecker.parseNpmOutdatedJSON(Data(json.utf8))
        try assertEqual(packages.count, 1, "count")
        try assertEqual(packages[0].name, "typescript", "expected linked-pkg skipped")
    }

    @Sendable
    static func testFindExecutableRejectsDirectories() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("macupdate-dir-test-\(UUID().uuidString)")
        let fakeToolDir = tempDir.appendingPathComponent("brew")
        try fm.createDirectory(at: fakeToolDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let found = ShellCommandRunner.findExecutable("brew", in: [tempDir.path], fileManager: fm)
        try assertTrue(found == nil, "findExecutable must not match directories")
    }
}
