import AppKit
import Foundation
import MacUpdateCore

enum TerminalLauncherError: Error, LocalizedError {
    case scriptCreationFailed

    var errorDescription: String? {
        switch self {
        case .scriptCreationFailed:
            return "Could not create temporary upgrade script."
        }
    }
}

enum UpgradeTarget {
    case all(hasTopgrade: Bool, activeManagers: Set<PackageManagerKind>)
    case homebrew
    case manager(PackageManagerKind)

    var title: String {
        switch self {
        case .all:
            return "MacUpdate — Update All Packages"
        case .homebrew:
            return "MacUpdate — Update Homebrew"
        case .manager(let kind):
            return "MacUpdate — Update \(kind.displayName)"
        }
    }

    var commands: [String] {
        switch self {
        case .all(let hasTopgrade, let activeManagers):
            if hasTopgrade {
                return ["topgrade"]
            }
            var steps: [String] = []
            if activeManagers.contains(.homebrewFormula) || activeManagers.contains(.homebrewCask) {
                steps.append("brew update && brew upgrade")
            }
            if activeManagers.contains(.npmGlobal) {
                steps.append("npm update -g")
            }
            if activeManagers.contains(.pnpmGlobal) {
                steps.append("pnpm update -g")
            }
            if activeManagers.contains(.macOS) {
                steps.append("sudo softwareupdate -i -a")
            }
            if activeManagers.contains(.mas) {
                steps.append("mas upgrade")
            }
            return steps.isEmpty ? ["brew update && brew upgrade"] : steps

        case .homebrew, .manager(.homebrewFormula), .manager(.homebrewCask):
            return ["brew update && brew upgrade"]
        case .manager(.npmGlobal):
            return ["npm update -g"]
        case .manager(.pnpmGlobal):
            return ["pnpm update -g"]
        case .manager(.macOS):
            return ["sudo softwareupdate -i -a"]
        case .manager(.mas):
            return ["mas upgrade"]
        }
    }
}

@MainActor
enum TerminalLauncher {
    static func runInTerminal(_ target: UpgradeTarget) async throws {
        let appTempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("io.github.devttyac.mac-update", isDirectory: true)
        try FileManager.default.createDirectory(
            at: appTempDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let scriptURL = appTempDir.appendingPathComponent("macupdate-\(UUID().uuidString).command")
        let scriptContent = buildScript(title: target.title, commands: target.commands)
        let created = FileManager.default.createFile(
            atPath: scriptURL.path,
            contents: Data(scriptContent.utf8),
            attributes: [.posixPermissions: 0o700]
        )
        guard created else {
            throw TerminalLauncherError.scriptCreationFailed
        }

        let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        _ = try await NSWorkspace.shared.open([scriptURL], withApplicationAt: terminalURL, configuration: config)
    }

    private static func singleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func buildScript(title: String, commands: [String]) -> String {
        let displayCommands = commands.joined(separator: "; ")
        let executionBlock = commands.map { cmd in
            """
            \(cmd)
            STEP_STATUS=$?
            if [ $STEP_STATUS -ne 0 ]; then
              EXIT_CODE=$STEP_STATUS
            fi
            """
        }.joined(separator: "\n")

        return """
        #!/bin/zsh -l
        trap 'command rm -f -- "$0"' EXIT

        [ -f "$HOME/.zshrc" ] && source "$HOME/.zshrc" >/dev/null 2>&1 || true

        if [ -d "$HOME/Library/pnpm" ]; then
          export PNPM_HOME="${PNPM_HOME:-$HOME/Library/pnpm}"
          case ":$PATH:" in
            *":$PNPM_HOME:"*) ;;
            *) export PATH="$PNPM_HOME:$PATH" ;;
          esac
        fi
        if [ -d "$HOME/Library/pnpm/bin" ]; then
          case ":$PATH:" in
            *":$HOME/Library/pnpm/bin:"*) ;;
            *) export PATH="$HOME/Library/pnpm/bin:$PATH" ;;
          esac
        fi
        if [ -s "$HOME/.nvm/nvm.sh" ]; then
          export NVM_DIR="$HOME/.nvm"
          source "$NVM_DIR/nvm.sh" >/dev/null 2>&1 || true
        fi

        # Append fallback system/Homebrew paths after user version managers.
        export PATH="$PATH:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin"

        clear
        printf '%s\\n' '========================================'
        printf ' %s\\n' \(singleQuoted(title))
        printf '%s\\n' '========================================'
        printf 'Running: %s\\n\\n' \(singleQuoted(displayCommands))

        EXIT_CODE=0
        \(executionBlock)

        echo ""
        if [ $EXIT_CODE -eq 0 ]; then
          echo "Done. Re-check from the MacUpdate menu bar icon to refresh status."
        else
          echo "Command exited with status $EXIT_CODE."
        fi
        echo ""
        read -r "?Press Enter to close this window..."
        """
    }
}
