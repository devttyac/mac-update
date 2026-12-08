<div align="center">

<img src="assets/AppIcon-1024.png" width="128" alt="MacUpdate app icon" />

# MacUpdate

Native macOS menu bar software update notifier inspired by CachyOS's `cachy-update`.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-00C7B7)

</div>

---

## What It Does

- **Menu Bar Status Indicator**: Displays a clean hexagon-and-checkmark icon when your system is current, and switches to a teal badge with the outdated package count when updates are available.
- **Deduplicated Native Notifications**: Posts macOS notification banners only when newly outdated packages appear, preventing repeat alerts on subsequent background checks.
- **Interactive Terminal Upgrades**: Launches `Terminal.app` with `topgrade` (when installed) or chains the exact package managers that have pending updates. Individual manager upgrade buttons appear when multiple managers have updates.
- **Native Preferences**: Configure background check intervals (`1h`, `4h`, `12h`, `24h`) and toggle **Launch at Login** via `SMAppService`.

## Supported Package Managers

| Manager | Check Command | Upgrade Command | When Not Installed |
|---|---|---|---|
| **Homebrew** (Formulae & Casks) | `brew update --quiet && brew outdated --json=v2` | `brew update && brew upgrade` | Skipped silently |
| **npm** (Global) | `npm outdated -g --depth=0 --json` | `npm update -g` | Skipped silently |
| **pnpm** (Global) | `pnpm outdated -g --format json` | `pnpm update -g` | Skipped silently |
| **macOS System** | `softwareupdate --list` | `sudo softwareupdate -i -a` | Always active |
| **Mac App Store** | `mas outdated` | `mas upgrade` | Skipped silently |

`MacUpdate` resolves user Node version managers (`nvm`, `volta`, `fnm`, `asdf`, `pnpm`) ahead of `/opt/homebrew/bin` so its checks match your interactive shell `PATH`.

## Quick Start

**Requirements:** macOS 14.0+ and Swift 6.0+ (macOS Command Line Tools alone works — full Xcode is not required).

```bash
git clone https://github.com/devttyac/mac-update.git
cd mac-update
./scripts/build-app.sh --install
open /Applications/MacUpdate.app
```

*(By default `build-app.sh` uses ad-hoc signing; pass `CODESIGN_IDENTITY="Developer ID Application: ..."` to sign with a persistent identity so macOS notification and Login Item permissions persist across rebuilds.)*

## Running Tests

`MacUpdateTests` runs directly via Swift Package Manager using Command Line Tools without requiring `XCTest` or Xcode:

```bash
swift run MacUpdateTests
```

## Architecture

```text
mac-update/
├── Package.swift
├── Sources/
│   ├── MacUpdateCore/          # Models, CommandRunner, Checkers, NotificationDeduplicator
│   └── MacUpdate/              # SwiftUI MenuBarExtra app, StatusIcon, TerminalLauncher, NotificationService
├── Tests/
│   └── MacUpdateCoreTests/     # Parser, PATH precedence, and deduplication tests
├── assets/
│   └── AppIcon-1024.png        # Source 1024x1024 app icon
└── scripts/
    └── build-app.sh            # Release build, .icns generation, Info.plist, ad-hoc codesign, --install
```

## Contributing

Issues and pull requests are welcome. Before opening a PR, run `swift run MacUpdateTests` and `./scripts/build-app.sh` to verify tests and app bundle signing pass.

## License

[MIT](LICENSE)
