<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.svg">
  <img alt="MacUpdate banner: native macOS 14+ Swift 6 menu bar app monitoring Homebrew, npm, pnpm, macOS, and App Store updates" src="assets/hero-light.svg" width="840">
</picture>

# MacUpdate

**MacUpdate monitors Homebrew, npm, pnpm, macOS system, and Mac App Store updates from your menu bar and launches guided Terminal upgrades on demand. Built for macOS developers, it consolidates five update checks into one zero-dependency native app without storing elevated credentials.**

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000.svg)](#quick-start)
[![Swift 6.0](https://img.shields.io/badge/Swift-6.0-F05138.svg)](#architecture)
[![Version 0.1.0](https://img.shields.io/badge/version-0.1.0-informational.svg)](#quick-start)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[Quick Start](#quick-start) · [Architecture](#architecture) · [Security](SECURITY.md) · [Contributing](#contributing)

</div>

---

## Why MacUpdate?

macOS developers spend time running five separate update commands across Homebrew, Node package managers, Apple's system updater, and the Mac App Store. Standard background checks also miss global tools installed inside user-managed Node runtimes such as nvm, volta, fnm, and asdf.

Instead of polling five CLI tools by hand or storing elevated credentials inside an opaque background updater, you review every pending update from a single menu bar popover. MacUpdate alerts you once per new package version and opens interactive Terminal upgrade scripts only when you choose to run them.

---

## Key Features

| Feature | What It Does | Why It Matters |
|---|---|---|
| **Menu Bar Status** | Runs quietly in your macOS menu bar with a checkmark when current and a live update count when packages wait. | Keeps update visibility at a glance without cluttering your Dock. |
| **Parallel Ecosystem Checks** | Queries Homebrew formulae and casks, npm, pnpm, macOS system updates, and Mac App Store apps concurrently, skipping tools you have not installed. | Completes full scans quickly without failing on unused package managers. |
| **Node Runtime Awareness** | Resolves user-managed Node environments including nvm, volta, fnm, and asdf ahead of system defaults. | Reports the exact global packages active in your interactive shell. |
| **Deduplicated Desktop Alerts** | Notifies you once per newly available package version and suppresses repeat alerts after temporary network or tool errors. | Prevents notification storms across scheduled background checks. |
| **Guided Terminal Upgrades** | Opens macOS Terminal with an interactive upgrade script for all outdated ecosystems or an individual manager, never saving passwords. | Keeps system password prompts transparent and removes temporary scripts after exit. |
| **Configurable Schedule** | Supports one-hour, four-hour, twelve-hour, or twenty-four-hour check intervals and native Launch at Login from the popover. | Adapts background polling to your workflow using native macOS controls. |

---

## Quick Start

**Prerequisites:** macOS 14.0 or later and Swift 6.0 or later (Apple Command Line Tools are sufficient; full Xcode is not required).

Build, install, and launch MacUpdate in three steps:

```bash
# 1. Clone the repository
git clone https://github.com/devttyac/mac-update.git && cd mac-update

# 2. Build and install /Applications/MacUpdate.app
./scripts/build-app.sh --install

# 3. Launch the menu bar app
open /Applications/MacUpdate.app
```

**Expected result:** `MacUpdate.app` launches in your menu bar with no Dock icon, runs its first check after one second, and displays either a monochrome checkmark or an adaptive teal icon with the pending update count.

- **Persistent code signing (optional):** By default, `./scripts/build-app.sh` ad-hoc signs the bundle (`CODESIGN_IDENTITY="-"`). Pass a persistent signing identity to preserve macOS notification and Login Item permissions across rebuilds:

```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh --install
```

- **Verify with the test suite:** `Package.swift` defines `MacUpdateTests` as an `.executableTarget` running 17 built-in tests:

```bash
swift run MacUpdateTests
```

Expected output:

```text
Summary: 17/17 tests passed
```

- **Unbundled execution note:** Running `swift run MacUpdate` launches the bare binary without an `.app` bundle, which disables native macOS notifications and Launch at Login.

---

## Architecture

```mermaid
graph LR
  accDescr: Menu bar popover and scheduled check timer trigger the parallel checker engine across Homebrew, softwareupdate, mas, and Node path discovery for npm and pnpm, feeding deduplicated macOS notifications and an upgrade script generator that launches interactive Terminal.app.
  Popover["Menu Bar Popover"] --> Engine["Parallel Checker Engine"]
  Timer["Scheduled Check Timer"] --> Engine
  Engine -->|withTaskGroup| Sys["Homebrew, softwareupdate, mas"]
  Engine -->|withTaskGroup| Node["Node Path Discovery"]
  Node -->|nvm / volta / fnm / asdf| JS["npm and pnpm"]
  Sys --> Notify["Deduplicated macOS Notifications"]
  JS --> Notify
  Sys --> Script["Upgrade Script Generator"]
  JS --> Script
  Script --> Term["Interactive Terminal.app"]
```

*MacUpdate checks native and Node-based package managers in parallel, deduplicates macOS notifications, and launches a guided upgrade script in Terminal.app.*

MacUpdate (`v0.1.0`) compiles under Swift 6.0 for macOS 14+ using Apple system frameworks only and zero third-party SwiftPM dependencies. Data flows through five stages:

1. **Lifecycle and Scheduling (`MacUpdateApp` to `UpdateViewModel`):** `MacUpdateApp` defines a SwiftUI `MenuBarExtra` window. On launch, `UpdateViewModel` loads the persisted interval from `UserDefaults`, reads `SMAppService.mainApp` status when bundled, waits one second before the first check, and runs a periodic timer.
2. **Concurrent Discovery (`UpdateCoordinator` to `ShellCommandRunner`):** `UpdateViewModel.checkNow()` checks `ShellCommandRunner.systemSearchPaths()` for `topgrade` and invokes `UpdateCoordinator.checkAll()`, dispatching all five `PackageChecker` implementations concurrently under `withTaskGroup`.
3. **Snapshot and Rendering (`UpdateSnapshot` to `StatusIconRenderer` and `MenuContentView`):** Normalized package results assemble into an `UpdateSnapshot`. `StatusIconRenderer` draws an 18x18 CoreGraphics open-hexagon menu bar icon (template checkmark when current; adaptive dark/light teal icon with upward arrow and monospaced count when updates exist) and populates the 350pt `MenuContentView` popover.
4. **Deduplicated Notifications (`NotificationDeduplicator` to `NotificationService`):** `NotificationDeduplicator` compares `manager|name|latestVersion` fingerprints against prior state—preserving fingerprints for managers in `failedManagers` across transient errors—before `NotificationService` posts native `UNNotificationRequest` banners via `UNUserNotificationCenter`.
5. **Interactive Upgrade Handoff (`TerminalLauncher`):** When you trigger Upgrade All or a per-manager action, `TerminalLauncher` writes an atomic `0o700` `.command` script inside a `0o700` per-app temporary directory and launches `/System/Applications/Utilities/Terminal.app` via `NSWorkspace.shared.open`.

<details>
<summary>Checkers, settings, build flags, and Node PATH precedence</summary>

#### Supported Package Checkers

| Manager | Categories | Discovery Command | Timeout | Behavior |
|---|---|---|---|---|
| **Homebrew** (`BrewChecker`) | Formulae, Casks | `brew update --quiet` then `brew outdated --json=v2` | `120s` | Sets `HOMEBREW_NO_AUTO_UPDATE=1` during outdated inspection and skips pinned formulae. |
| **npm** (`NpmChecker`) | Global packages | `npm outdated -g --depth=0 --json` | `90s` | Accepts exit codes `0` and `1` (disambiguates errors via empty `stdout` and JSON error envelopes). |
| **pnpm** (`PnpmChecker`) | Global packages | `pnpm outdated -g --format json` | `90s` | Preserves `PNPM_HOME` or falls back to `~/Library/pnpm` when present. |
| **macOS System** (`SoftwareUpdateChecker`) | OS & security updates | `/usr/sbin/softwareupdate --list` | `120s` | Runs with minimal system `PATH`; upgrades run via `sudo softwareupdate -i -a` in `Terminal.app`. |
| **Mac App Store** (`MasChecker`) | App Store apps | `mas outdated` | `90s` | Uses a linear-time parser that tolerates parentheses inside app titles. |

MacUpdate silently skips optional CLIs (`brew`, `npm`, `pnpm`, `mas`) when they are absent from the resolved search paths.

#### Build Script (`scripts/build-app.sh`)

| Flag / Variable | Default | Purpose |
|---|---|---|
| `--install` | *(off)* | Copies the built `MacUpdate.app` bundle to `/Applications/MacUpdate.app`. |
| `--help`, `-h` | — | Prints build script usage and exits. |
| `CODESIGN_IDENTITY` | `-` (ad-hoc) | Signing identity passed to `codesign`. Built `Info.plist` sets `io.github.devttyac.mac-update` and `LSUIElement = true`. |

#### Persisted Preferences

| Key / API | Default | Values / Scope | Purpose |
|---|---|---|---|
| `MacUpdate.checkIntervalHours` (`UserDefaults`) | `4` (`4h`) | `1`, `4`, `12`, `24` | Background update check cadence in hours. |
| `SMAppService.mainApp` | *(system status)* | Bundled `.app` only | Registers or unregisters Launch at Login without custom LaunchAgent plists. |

#### Node Version Manager `PATH` Precedence

`ShellCommandRunner.nodeSearchPaths` prepends user tool directories ahead of `/opt/homebrew/bin` and system directories in this order:

1. `nvm` active default (`~/.nvm/alias/default`) or highest semver directory under `~/.nvm/versions/node`
2. `~/.volta/bin`
3. `~/.fnm/current/bin`
4. `~/.asdf/shims`
5. `~/Library/pnpm/bin` and `~/Library/pnpm`
6. `~/.local/bin`
7. System paths (`/opt/homebrew/bin`, `/opt/homebrew/sbin`, `/usr/local/bin`, `/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`)

</details>

<details>
<summary>Engineering safeguards and subprocess isolation</summary>

#### Environment Allowlist (`ShellCommandRunner.sanitizedEnvironment`)

`ShellCommandRunner` strips all inherited process environment variables except:

- **Session and locale:** `HOME`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `LANG`, `TERM`, `LC_*`
- **Package managers:** `PNPM_HOME`, `NVM_DIR`, `HOMEBREW_*`
- **Proxy configuration:** `HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY`, `ALL_PROXY`, `http_proxy`, `https_proxy`, `no_proxy`, `all_proxy`

#### Subprocess, UI, and Script Controls

| Control | Implementation | Behavior |
|---|---|---|
| Timeout escalation | `ShellCommandRunner` (`90s` / `120s`) | Sends `SIGTERM`, waits `2s`, then escalates to `SIGKILL`. |
| Task cancellation | `withTaskCancellationHandler` | Propagates Swift structured concurrency cancellation directly to running child processes. |
| Pipe memory cap | `readCapped` (`4 MiB` per pipe) | Reads `stdout` and `stderr` in `65,536`-byte chunks up to `4 MiB` per stream. |
| Output sanitization | `TextSanitizer.clean` | Strips ANSI escapes, Unicode bidi override/isolate controls, and ASCII control characters before rendering. |
| Ephemeral upgrade scripts | `TerminalLauncher.runInTerminal` | Writes `0o700` `.command` scripts inside a `0o700` `io.github.devttyac.mac-update` temp directory with `trap 'command rm -f -- "$0"' EXIT`. |

</details>

---

## FAQ

<details>
<summary>Do I need full Xcode installed to build MacUpdate?</summary>

No. macOS 14.0+ and Swift 6.0+ from Apple's Command Line Tools are sufficient to run `./scripts/build-app.sh --install` and `swift run MacUpdateTests`.

</details>

<details>
<summary>Why do notifications or Launch at Login reset after rebuilding?</summary>

`./scripts/build-app.sh` defaults to ad-hoc code signing (`CODESIGN_IDENTITY="-"`), which changes the bundle signature on every rebuild. Pass a persistent signing identity (`CODESIGN_IDENTITY="Developer ID Application: ..." ./scripts/build-app.sh --install`) so macOS retains permissions across rebuilds.

</details>

<details>
<summary>How does MacUpdate detect topgrade?</summary>

`UpdateViewModel.detectTopgrade()` checks `ShellCommandRunner.systemSearchPaths()` only and does not scan `~/.cargo/bin`. When `topgrade` exists in a system search path, Upgrade All runs `topgrade`; otherwise `TerminalLauncher` runs active package manager commands sequentially.

</details>

---

## Contributing

1. Fork the repository and create a feature branch (`git checkout -b feat/your-change`).
2. Run `swift run MacUpdateTests` (`17/17 tests passed`) and verify `./scripts/build-app.sh` succeeds.
3. Open a pull request describing the change, affected modules, and observed test output.

## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 Aaron Chan.

## Security

For supported versions, vulnerability reporting instructions, and scope boundaries, read [SECURITY.md](SECURITY.md).
