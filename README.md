<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.svg">
  <img alt="MacUpdate — Native macOS Menu Bar Update Notifier supporting Homebrew, npm, pnpm, macOS, and App Store on macOS 14+ with Swift 6" src="assets/hero-light.svg" width="840">
</picture>

# MacUpdate

**MacUpdate is a native macOS menu bar utility for developers and power users that monitors Homebrew, npm, pnpm, macOS system, and Mac App Store updates in one place. It checks all five sources in parallel with zero third-party dependencies and launches guided terminal upgrades on demand.**

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000.svg)](#quick-start)
[![Swift 6.0](https://img.shields.io/badge/Swift-6.0-F05138.svg)](#architecture)
[![MIT License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[Quick Start](#quick-start) · [Key Features](#key-features) · [Architecture](#architecture) · [FAQ](#faq) · [Contributing](#contributing)

</div>

---

## Why MacUpdate?

macOS developers manage software across separate toolchains—Homebrew, Node package managers, Apple's system updater, and the Mac App Store—each with its own CLI and update cadence. Checking them manually requires repetitive terminal commands and leaves outdated packages unnoticed between sessions.

Inspired by CachyOS's `cachy-update`, MacUpdate consolidates update discovery into a lightweight SwiftUI menu bar app (`io.github.devttyac.mac-update`). It executes background checks under strict subprocess timeouts and environment isolation, deduplicates native macOS notifications, and hands off interactive upgrades to `Terminal.app` without storing elevated credentials.

---

## Quick Start

**Prerequisites:** macOS 14.0+ and Swift 6.0+ (macOS Command Line Tools are sufficient; full Xcode is not required).

Build, install, and launch MacUpdate in three steps:

```bash
# 1. Clone the repository
git clone https://github.com/devttyac/mac-update.git && cd mac-update

# 2. Build and install /Applications/MacUpdate.app
./scripts/build-app.sh --install

# 3. Launch the menu bar app
open /Applications/MacUpdate.app
```

**Expected result:** `MacUpdate.app` launches as a menu bar utility with no Dock icon, runs its first update check after 1 second, and displays either a monochrome checkmark (all packages current) or an adaptive teal icon with the pending update count.

- **Persistent code signing (optional):** By default, `./scripts/build-app.sh` ad-hoc signs the bundle (`CODESIGN_IDENTITY="-"`). Pass a persistent signing identity to preserve macOS notification and Login Item permissions across rebuilds:
  ```bash
  CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh --install
  ```
- **Verify with the test suite:** Run `swift run MacUpdateTests` to execute the built-in test runner. Expected output:
  ```text
  Summary: 17/17 tests passed
  ```
- **Unbundled execution note:** Running `swift run MacUpdate` directly launches the binary without an `.app` bundle, which disables native macOS notifications and Launch at Login.

---

## Key Features

| Feature | What It Does | Why It Matters |
|---|---|---|
| **Native Menu Bar UI** | Runs as an `LSUIElement` SwiftUI `MenuBarExtra` with a custom CoreGraphics open-hexagon status icon (monochrome template checkmark when current; adaptive dark/light teal icon with upward arrow and monospaced count when updates exist; SF Symbols for checking and error states). | Stays out of the Dock and adapts to macOS light and dark menu bars with zero third-party UI frameworks. |
| **Parallel Multi-Manager Checks** | Queries five package managers across six categories concurrently via Swift `withTaskGroup` and silently skips uninstalled optional CLIs. | Keeps refresh latency bounded by the slowest installed tool rather than the sum of all managers. |
| **Shell-Matched Node PATH** | Resolves `nvm` (`~/.nvm/alias/default`), `volta`, `fnm`, `asdf`, `Library/pnpm/bin`, `Library/pnpm`, and `.local/bin` ahead of `/opt/homebrew/bin`. | Matches the Node and pnpm binaries used in interactive shells, avoiding false mismatch reports from Homebrew shims. |
| **Hardened Subprocess Runner** | Enforces a strict environment allowlist, 90s/120s timeouts (`SIGTERM` -> 2s `SIGKILL`), Swift task cancellation, a 4 MiB per-pipe output cap, and `TextSanitizer` stripping of ANSI, bidi, and control characters. | Prevents hung CLIs, environment leakage, memory spikes, and terminal escape injection in menu text. |
| **Deduplicated Native Alerts** | Tracks outdated packages by `manager|name|latestVersion` fingerprints via `UNNotificationRequest` (with a foreground delegate) and preserves fingerprints for failed managers across transient errors. | Alerts once per new update and eliminates duplicate notification storms after temporary network failures. |
| **Safe Terminal Handoff** | Generates an atomic `0o700` `.command` script in a `0o700` per-app temporary directory with an `EXIT` trap for self-deletion, then opens `Terminal.app`. Runs `topgrade` if found in system search paths or chains active managers sequentially, with per-manager upgrade buttons when more than one group has updates. | Keeps interactive prompts (`sudo softwareupdate -i -a`) transparent in your terminal and leaves no stale scripts behind. |
| **Native Preferences** | Configures check intervals (`1h`, `4h` default, `12h`, `24h`) in `UserDefaults` and toggles Launch at Login through `SMAppService.mainApp`. | Integrates with standard macOS lifecycle APIs without custom LaunchAgent plists. |

### Supported Package Managers

| Manager | Categories | Discovery Command | Timeout | Notes |
|---|---|---|---|---|
| **Homebrew** | Formulae, Casks | `brew update --quiet` then `brew outdated --json=v2` | 120s | Runs with `HOMEBREW_NO_AUTO_UPDATE=1`; skips pinned formulae. |
| **npm** | Global packages | `npm outdated -g --depth=0 --json` | 90s | Disambiguates exit code `1` (outdated vs. error) and parses JSON error envelopes. |
| **pnpm** | Global packages | `pnpm outdated -g --format json` | 90s | Respects `PNPM_HOME` with fallback to `~/Library/pnpm`. |
| **macOS System** | OS & security updates | `/usr/sbin/softwareupdate --list` | 120s | Upgrades run via `sudo softwareupdate -i -a` in `Terminal.app`. |
| **Mac App Store** | App Store apps | `mas outdated` | 90s | Uses a linear-time parser that tolerates parentheses in app titles. |

MacUpdate silently skips optional CLIs (`brew`, `npm`, `pnpm`, `mas`) when they are absent from the resolved `PATH`.

---

## Architecture

```mermaid
graph LR
  accDescr: MacUpdateApp and its timer trigger UpdateCoordinator, which runs 5 concurrent checkers to build an UpdateSnapshot that drives the Menu Bar UI, deduplicated alerts, and Terminal.app launcher.
  App["MacUpdateApp / Timer"] --> Coord["UpdateCoordinator"]
  Coord --> Checkers["5 Concurrent Checkers"]
  Checkers --> Snapshot["UpdateSnapshot"]
  Snapshot --> MenuBar["Menu Bar UI"]
  Snapshot --> Alerts["Deduplicated Alerts"]
  Snapshot --> Terminal["Terminal.app Launcher"]
```

*Scheduled timers and manual refreshes trigger `UpdateCoordinator` to run five concurrent checkers, publishing an `UpdateSnapshot` to the menu bar UI, deduplicated alerts, and `Terminal.app` launcher.*

MacUpdate (`v0.1.0`) compiles with Swift 6.0 using Apple system frameworks only and zero third-party SwiftPM dependencies. Data flows through five stages:

1. **Lifecycle & Scheduling (`MacUpdateApp` -> `UpdateViewModel`):** On launch, `MacUpdateApp` initializes `UpdateViewModel`, loads the persisted check interval (`MacUpdate.checkIntervalHours`), reads `SMAppService.mainApp.status`, triggers an initial check after 1 second, and starts the periodic timer.
2. **Concurrent Discovery (`UpdateCoordinator` -> `ShellCommandRunner`):** `UpdateViewModel.checkNow()` runs `detectTopgrade()` and invokes `UpdateCoordinator.checkAll()`, dispatching all five `PackageChecker` implementations concurrently under `withTaskGroup` through `ShellCommandRunner`.
3. **Snapshot & Rendering (`UpdateSnapshot` -> `StatusIconRenderer` / `MenuContentView`):** Normalized package results assemble into an `UpdateSnapshot`, which updates the custom CoreGraphics menu bar icon via `StatusIconRenderer` and populates the 350pt `MenuContentView` popover.
4. **Deduplicated Notifications (`NotificationDeduplicator` -> `NotificationService`):** `NotificationDeduplicator` compares current `manager|name|latestVersion` fingerprints against prior state—retaining fingerprints for managers that hit transient errors—and `NotificationService` posts native `UNNotificationRequest` banners for newly discovered updates.
5. **Interactive Upgrade Handoff (`TerminalLauncher`):** When the user selects Upgrade All or a per-manager action, `TerminalLauncher` writes an atomic `0o700` `.command` script with an `EXIT` self-deletion trap into a `0o700` per-app temporary directory and launches `Terminal.app` via `NSWorkspace.shared.open`.

<details>
<summary>Configuration, CLI flags, environment allowlist, and PATH precedence</summary>

#### Build Script (`scripts/build-app.sh`)

| Flag / Variable | Default | Purpose |
|---|---|---|
| `--install` | *(off)* | Copies the built `MacUpdate.app` bundle into `/Applications/MacUpdate.app`. |
| `--help`, `-h` | — | Prints build script usage and exits. |
| `CODESIGN_IDENTITY` | `-` (ad-hoc) | Signing identity passed to `codesign`. Use a persistent identity to retain macOS notification and Login Item permissions across rebuilds. |

#### Persisted Preferences (`UserDefaults`)

| Key | Default | Allowed Values | Purpose |
|---|---|---|---|
| `MacUpdate.checkIntervalHours` | `4` (`4h`) | `1`, `4`, `12`, `24` | Background update check cadence in hours. |

#### Subprocess Environment Allowlist (`ShellCommandRunner`)

`ShellCommandRunner` strips all inherited environment variables except the following allowlist:

- **Session & locale:** `HOME`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `LANG`, `TERM`, `LC_*`
- **Package managers:** `PNPM_HOME`, `NVM_DIR`, `HOMEBREW_*` (plus `HOMEBREW_NO_AUTO_UPDATE=1` during Homebrew outdated checks)
- **Proxy settings:** `HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY`, `ALL_PROXY`, `http_proxy`, `https_proxy`, `no_proxy`, `all_proxy`

#### Subprocess Safety Limits

| Control | Setting | Behavior |
|---|---|---|
| Command timeout | `90s` (`npm`, `pnpm`, `mas`) / `120s` (`brew`, `softwareupdate`) | Sends `SIGTERM`, waits `2s`, then escalates to `SIGKILL`. |
| Task cancellation | Swift structured concurrency | Propagates cancellation directly to running child processes. |
| Pipe memory cap | `4 MiB` per pipe | Bounds `stdout` and `stderr` collection to prevent unbounded memory growth. |
| Output sanitization | `TextSanitizer` | Strips ANSI escape codes, bidirectional overrides, and control characters before UI rendering. |

#### Node Version Manager `PATH` Precedence

To match interactive shell environments when launched from Finder or Login Items, MacUpdate prepends tool directories ahead of `/opt/homebrew/bin` in this order:

1. `nvm` active default (`~/.nvm/alias/default`)
2. `volta`
3. `fnm`
4. `asdf`
5. `Library/pnpm/bin` and `Library/pnpm` (or `PNPM_HOME`)
6. `.local/bin`
7. System paths including `/opt/homebrew/bin`

</details>

---

## FAQ

<details>
<summary>Do I need full Xcode installed to build MacUpdate?</summary>

No. macOS 14.0+ and Swift 6.0+ from Apple's Command Line Tools are sufficient to run `./scripts/build-app.sh --install` and `swift run MacUpdateTests`.

</details>

<details>
<summary>Why do macOS notifications or Launch at Login reset after I rebuild the app?</summary>

`./scripts/build-app.sh` uses ad-hoc signing (`CODESIGN_IDENTITY="-"`) by default, which changes the bundle's code signature on each build. Supply a persistent signing identity (`CODESIGN_IDENTITY="Developer ID Application: ..." ./scripts/build-app.sh --install`) so macOS retains notification and Login Item permissions across rebuilds.

</details>

<details>
<summary>How does MacUpdate detect <code>topgrade</code>?</summary>

`detectTopgrade()` searches `systemSearchPaths()` only and does not scan `~/.cargo/bin`. If `topgrade` is installed in a standard system path (such as Homebrew's `bin` directory), MacUpdate uses it for the Upgrade All flow; otherwise it chains active managers sequentially in `Terminal.app`.

</details>

<details>
<summary>Why are notifications and Launch at Login unavailable when running <code>swift run MacUpdate</code>?</summary>

Running `swift run MacUpdate` executes the bare Swift binary outside an `.app` bundle. macOS requires a bundled application (`MacUpdate.app`) with bundle identifier `io.github.devttyac.mac-update` for native notifications and `SMAppService.mainApp` Login Item registration. Build and launch the bundle with `./scripts/build-app.sh --install` and `open /Applications/MacUpdate.app`.

</details>

---

## Contributing

1. Fork the repository and create a feature branch (`git checkout -b feat/your-change`).
2. Run the verification suite (`swift run MacUpdateTests`) and verify the app bundle builds cleanly (`./scripts/build-app.sh`).
3. Open a pull request describing the change, affected modules, and observed test output.

## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 Aaron Chan.
