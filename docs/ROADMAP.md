# Roadmap

The main flow works today: paste a failing test, get a fix in a separate worktree, see the real check result, and decide whether to apply it. This is what comes next. What has been tested so far is in the [quality report](QUALITY_REPORT.md).

## Next

- [ ] **Diagnostics export.** Save app and system details to a file for bug reports, with no logs, code, secrets or home folder paths in it.
- [ ] **Repository step in the welcome guide.** Pick a repo during setup, or skip it. The first repair starts with it filled in.
- [ ] **Open at the right line.** Open in Editor jumps to the first changed line in Cursor, VS Code and Zed.
- [ ] **UI tests.** Cover first run, starting and stopping a repair, the proof card and keyboard use.
- [ ] **Release workflow.** Build the DMG and checksum on GitHub, and sign them once there's a certificate.

## Bigger features

- [ ] **Codex as a second agent.** Choose Codex or Claude Code for a repair.
- [ ] **Repair queue.** Line up several broken tests. The notch shows which one needs attention, and nothing starts by itself after a restart.
- [ ] **Compare two fixes.** Two attempts at the same bug, side by side, each with its own proof. Only one can be applied.
- [ ] **Terminal helper.** `patchbeam capture`, `patchbeam open` and `patchbeam status`, over a local socket that only the same user can reach and that can't run commands.
- [ ] **CI log import.** Start a repair from the link to a failed GitHub Actions run.
- [ ] **Screenshot to text.** Turn an error on screen into text, on the Mac itself, and edit it before anything is sent.
- [ ] **Evidence export.** Save a repair's diff, commands, exit codes and test results as Markdown or JSON.
- [ ] **Automatic privacy mode.** Hide the panel during screen sharing and in full-screen apps, where macOS makes that reliable.

## Before a trusted release

- [ ] Apple Developer ID signing and notarizing
- [ ] Manual checks: external display, full screen and Spaces, VoiceOver, Increase Contrast, Reduce Motion, mouse and trackpad
- [ ] Changing the shortcut and start at login, tried by hand
- [ ] Install on a fresh Mac account
- [ ] Claude Code run on a larger project
- [ ] New preview build, 0.2.0

The full manual list is in the [release checklist](RELEASE_CHECKLIST.md), and the spec is in [PRD.md](PRD.md).
