# Security Policy

## Supported Versions

Security fixes apply to the latest state of the `main` branch (`v0.1.0`, targeting macOS 14+ and Swift 6.0+).

| Version / Branch | Supported |
|---|---|
| `main` (latest / `v0.1.0`) | Yes |
| Older commits | No |

---

## Reporting a Vulnerability

Report security vulnerabilities privately through **GitHub Private Vulnerability Reporting** (`Security` -> `Advisories` -> `Report a vulnerability`). Do not open public issues for security defects.

- **Synthetic test vectors only:** Reproduce issues using synthetic package-manager output strings or local mock data. Never include real personal machine logs, usernames, Apple IDs, or sensitive environment tokens.
- Include the affected Swift component or script (`ShellCommandRunner`, `TextSanitizer`, `TerminalLauncher`, `scripts/build-app.sh`), exact reproduction steps, and observed versus expected behavior.

---

## In-Scope Security Issues

- `ShellCommandRunner` environment allowlist (`sanitizedEnvironment`), `PATH` resolution, timeout escalation, or pipe-cap (`4 MiB`) bypasses when invoking external package managers.
- `TextSanitizer.clean` control-character, ANSI escape, or Unicode bidirectional override bypasses in package names or versions displayed in the menu bar UI or notifications.
- `TerminalLauncher` script-generation, quoting, or ephemeral `0o700` `.command` temporary directory/file permission vulnerabilities.
- Bundle-signing or `Info.plist` injection flaws in `scripts/build-app.sh`.

---

## Out of Scope

- Upstream vulnerabilities in Homebrew, npm, pnpm, `mas`, `topgrade`, or Apple's `/usr/sbin/softwareupdate` outside MacUpdate's invocation and output-parsing code.
- Attacks originating from an already-compromised local administrator or `root` session on the host Mac.
- Loss of notification or Login Item permissions caused by ad-hoc code signing (`CODESIGN_IDENTITY="-"`) across rebuilds.
