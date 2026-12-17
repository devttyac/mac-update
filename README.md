<div align="center">

<img src="assets/AppIcon-1024.png" alt="MacUpdate app icon" width="64" height="64">

# MacUpdate

Monitor Homebrew, npm, pnpm, macOS, and App Store updates from your menu bar and launch guided Terminal upgrades on demand.

[![MIT License](https://img.shields.io/badge/license-MIT-blue.svg?style=flat-square)](LICENSE)
[![macOS 14+ · Swift 6](https://img.shields.io/badge/macOS_14%2B-Swift_6-000000.svg?style=flat-square)](#quick-start)

[Quick Start](#quick-start) · [Architecture](#architecture) · [Security](SECURITY.md) · [Contributing](#contributing)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/ui-popover-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="assets/ui-popover-light.svg">
  <img alt="MacUpdate macOS menu bar strip with teal open-hexagon count badge and centered 350pt SwiftUI popover showing 6 available updates across Homebrew Formulae, npm, pnpm, macOS System, and Mac App Store, with Update All in Terminal and 4h check interval controls" src="assets/ui-popover-light.svg" width="840">
</picture>

</div>

## Why MacUpdate?

Checking Homebrew, global Node tools, macOS system updates, and Mac App Store apps requires five separate commands. Standard background scripts also miss packages installed inside user-managed Node runtimes and repeat desktop alerts across scheduled runs. MacUpdate consolidates update discovery into one menu bar popover and opens macOS Terminal for upgrades only when you trigger them.

## Highlights

<table>
  <tr>
    <td width="50%"><strong>Five Package Sources in One View</strong><br>Scans Homebrew formulae/casks, npm, pnpm, macOS updates, and the App Store in parallel, skipping missing tools.</td>
    <td width="50%"><strong>User-Managed Node Detection</strong><br>Resolves global packages inside nvm, volta, fnm, asdf, and pnpm directories ahead of system paths.</td>
  </tr>
  <tr>
    <td width="50%"><strong>Deduplicated Desktop Alerts</strong><br>Notifies once per newly discovered package version and preserves alert state across transient tool failures.</td>
    <td width="50%"><strong>Ephemeral Terminal Upgrades</strong><br>Runs interactive upgrades in Terminal.app from a temporary self-deleting script without storing credentials.</td>
  </tr>
</table>

## Quick Start

**Prerequisites:** macOS 14.0 or later and Swift 6.0 or later (Apple Command Line Tools are sufficient; full Xcode is not required).

1. **Clone the repository:**

```bash
git clone https://github.com/devttyac/mac-update.git && cd mac-update
```

2. **Build and install the menu bar bundle:**

```bash
./scripts/build-app.sh --install
```

3. **Launch MacUpdate:**

```bash
open /Applications/MacUpdate.app
```

MacUpdate launches in the menu bar with no Dock icon, waits one second before its first scan, and displays either an up-to-date checkmark or an adaptive teal icon with the pending update count.

- **Persistent code signing (optional):** `./scripts/build-app.sh` defaults to ad-hoc signing (`CODESIGN_IDENTITY="-"`). Pass a persistent signing identity to preserve macOS notification and Login Item permissions across rebuilds:

```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh --install
```

- **Test suite verification:** `Package.swift` defines `MacUpdateTests` as an executable target under `Tests/MacUpdateCoreTests`. Run `swift run MacUpdateTests` to execute the suite.
- **Unbundled execution note:** Running `swift run MacUpdate` outside an `.app` bundle disables `UNUserNotificationCenter` alerts and `SMAppService.mainApp` Login Item registration.

## Architecture

```mermaid
graph LR
  accDescr: MacUpdate routes scheduled and manual checks from the SwiftUI MenuBarExtra UI through UpdateCoordinator and ShellCommandRunner to five package manager CLIs, sanitizes untrusted output, deduplicates notifications, and executes upgrades in Terminal.app via 0700 temporary scripts.

  subgraph UI["macOS Menu Bar UI"]
    MenuBar["MenuBarExtra and StatusIcon"]
    Popover["MenuContentView and ViewModel"]
    Notify["NotificationService and Deduplicator"]
  end

  subgraph Core["Sandboxed Check Core"]
    Coord["UpdateCoordinator TaskGroup"]
    Checkers["5 Package Checkers"]
    Runner["ShellCommandRunner and TextSanitizer"]
  end

  subgraph OS["External OS Boundary"]
    CLIs["Package Manager CLIs"]
    Term["Terminal.app Upgrade Script"]
  end

  Popover -->|checkNow| Coord
  Coord -->|parallel async| Checkers
  Checkers -->|allowlisted env| Runner
  Runner -->|timeout and 4MB cap| CLIs
  CLIs -->|sanitized snapshot| Popover
  Popover -->|icon state| MenuBar
  Popover -->|newly outdated| Notify
  Popover -->|0700 command script| Term
```
*Figure: Two-zone trust boundary separating SwiftUI state and sandboxed output parsing (`ShellCommandRunner` + `TextSanitizer`) from external package CLIs and user-triggered `Terminal.app` execution.*

MacUpdate builds under Swift 6.0 for macOS 14+ with zero third-party SwiftPM dependencies across two products: `MacUpdateCore` and `MacUpdate`.

1. **Lifecycle and scheduling:** `MacUpdateApp` presents a SwiftUI `MenuBarExtra` window backed by `UpdateViewModel`, which loads saved intervals, reads Login Item status when bundled, and triggers periodic scans.
2. **Concurrent discovery:** `UpdateCoordinator.checkAll()` executes all five `PackageChecker` implementations concurrently under `withTaskGroup` and assembles an `UpdateSnapshot`.
3. **Status rendering:** `StatusIconRenderer` draws the 18×18 menu bar icon and `MenuContentView` lists outdated packages grouped by manager inside a 350pt popover.
4. **Deduplicated alerts:** `NotificationDeduplicator` tracks `manager|name|latestVersion` fingerprints—retaining entries for any manager in `failedManagers`—before `NotificationService` posts banners.
5. **Interactive upgrade handoff:** `TerminalLauncher` generates an ephemeral `.command` script (using `topgrade` when present on system search paths, or sequential manager commands) and opens `Terminal.app`.

<details>
<summary>Engineering safeguards, configuration, and Node PATH precedence</summary>

| Control / Setting | Implementation | Behavior |
|---|---|---|
| Environment allowlist | `ShellCommandRunner.sanitizedEnvironment` | Strips inherited variables except `HOME`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `LANG`, `TERM`, `PNPM_HOME`, `NVM_DIR`, proxy keys, `LC_*`, and `HOMEBREW_*`. |
| Timeout and cancellation | `ShellCommandRunner` (`90s` / `120s`) | Sends `SIGTERM`, waits `2s`, escalates to `SIGKILL`, propagates Swift task cancellation, and caps `stdout`/`stderr` at `4 MiB` per stream. |
| Output sanitization | `TextSanitizer.clean` | Strips ANSI escapes, Unicode bidi override/isolate controls (`U+202A–U+202E`, `U+2066–U+2069`), and ASCII control characters before UI or notification display. |
| Ephemeral upgrade scripts | `TerminalLauncher.runInTerminal` | Creates a `0o700` `io.github.devttyac.mac-update` directory and `0o700` `.command` script with `trap 'command rm -f -- "$0"' EXIT`. |
| Check cadence | `MacUpdate.checkIntervalHours` | Persisted in `UserDefaults` across `1`, `4`, `12`, and `24` hours (defaults to `4`). |
| Login Item registration | `SMAppService.mainApp` | Registers or unregisters Launch at Login natively for bundled `.app` builds without custom LaunchAgent plists. |

**Package checkers and commands:**

| Checker | Discovery Command | Timeout | Notes |
|---|---|---|---|
| `BrewChecker` | `brew update --quiet` then `brew outdated --json=v2` | `120s` | Sets `HOMEBREW_NO_AUTO_UPDATE=1` during inspection and skips pinned formulae. |
| `NpmChecker` | `npm outdated -g --depth=0 --json` | `90s` | Accepts exit codes `0` and `1`; inspects stderr and JSON error envelopes for failures. |
| `PnpmChecker` | `pnpm outdated -g --format json` | `90s` | Falls back to `~/Library/pnpm` for `PNPM_HOME` when unset. |
| `SoftwareUpdateChecker` | `/usr/sbin/softwareupdate --list` | `120s` | Uses minimal system `PATH`; upgrades run via `sudo softwareupdate -i -a` in `Terminal.app`. |
| `MasChecker` | `mas outdated` | `90s` | Parses `<id> <name> (<current> -> <latest>)` safely when app titles contain parentheses. |

**Node search path precedence (`ShellCommandRunner.nodeSearchPaths`):** `~/.nvm` (`alias/default` or highest semver under `~/.nvm/versions/node`), `~/.volta/bin`, `~/.fnm/current/bin`, `~/.asdf/shims`, `~/Library/pnpm/bin`, `~/Library/pnpm`, `~/.local/bin`, then system directories (`/opt/homebrew/bin`, `/opt/homebrew/sbin`, `/usr/local/bin`, `/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`).

</details>

## Contributing

1. Fork the repository and create a feature branch (`git checkout -b feat/your-change`).
2. Run `swift run MacUpdateTests` and verify `./scripts/build-app.sh` completes cleanly.
3. Open a pull request describing the change and affected components.

## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 Aaron Chan.

## Security

See [SECURITY.md](SECURITY.md) for supported versions, vulnerability reporting instructions, and scope boundaries.

<!-- readme-craft:style=product-gallery palette=neutral-surface layout=centered-gallery diagram=mermaid-subgraph -->
