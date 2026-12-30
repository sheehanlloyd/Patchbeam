# Changelog

## Unreleased

### Added
- Change the global shortcut in Settings. Keys already used by macOS or another app are refused with a reason.
- Start at login, off by default.
- Choose how long finished repairs are kept. Unreviewed work is never cleared.
- A notice when the agent has sent nothing for three minutes.
- Increase Contrast support, following macOS or switched on for Patchbeam alone.
- Live Claude Code recording and measured results in the README; the demo was recorded again.
- Start a repair from the link to a failed GitHub Actions run, using your own `gh`.
- Export a repair's evidence as Markdown or JSON, and export app details for bug reports.
- Choose your project in the welcome guide.
- Open in Editor goes to the first changed line in Cursor, VS Code and Zed.
- A release workflow that builds the DMG on GitHub and saves a draft release.
- A queue for repairs: reorder, remove, pause and resume. Nothing starts by itself after a restart.
- Compare two attempts at one problem side by side. Only one can be applied.
- A `patchbeam` terminal tool with `capture`, `open` and `status`.
- Read error text from a window or screen, on your Mac.
- Hide the panel while another app is full screen, off by default.

### Fixed
- If an apply can't be confirmed, Patchbeam now says your files may have changed.
- Approval for one repository's check command no longer carries over when you switch to another repository.
- The steps for opening the unsigned app now match macOS 15.

## 0.1.0 — unreleased development preview (2026-11-12)

### Added
- Native notch panel (NSPanel + SwiftUI) with dormant, glance, intake and cockpit states, driven by a tested `NotchGeometryEngine`. Floating capsule on non-notched displays.
- Diagnostic intake: paste, drop or choose a log; sanitization; secret redaction; title inference.
- Repository binding with dirty-tree and unborn-HEAD handling; app-owned Git worktrees on `patchbeam/<id>` branches.
- Host-owned verification: approved argv, no shell, exit code, logs, red-before baseline, and fingerprint-bound proof that's revoked when files change.
- Review: Activity, Git diff and Proof views; fail-closed Apply to the working tree (never commits); Discard and Keep; one bounded retry.
- Claude Code adapter (stream-json; scoped to Read/Edit/Write; approvals deferred to Claude Code) and a scripted, clearly labeled DemoAgent.
- Crash/restart reconciliation, SQLite persistence with migrations, Delete All Local History.
- `patchbeam-cli` (headless demo, provider probe, live run), build/test/package/release scripts, CI.
- Authentic demo media recorded from the running app (`scripts/record-demo.sh`), plus a live Claude Code clip (`LIVE=1`).
- Live Claude Code 2.1.322 repair verified on the fixture (CLI and GUI).

### Known limitations
See [docs/QUALITY_REPORT.md](docs/QUALITY_REPORT.md#known-limitations).
