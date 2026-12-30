# Roadmap

The main flow works today: paste a failing test, get a fix in a separate worktree, see the real check result, and decide whether to apply it. This is what comes next. What has been tested so far is in the [quality report](QUALITY_REPORT.md).

## Next

- [ ] **UI tests.** Cover first run, starting and stopping a repair, the proof card and keyboard use.

## Bigger features

- [ ] **Codex as a second agent.** Choose Codex or Claude Code for a repair.

## Before a trusted release

- [ ] First trial run of the release workflow on GitHub
- [ ] Apple Developer ID signing and notarizing
- [ ] Manual checks: external display, full screen and Spaces, opening at the right line in Cursor, VS Code and Zed, VoiceOver, Increase Contrast, Reduce Motion, mouse and trackpad
- [ ] Reading text from a real window, picked by hand, and whether macOS asks for Screen Recording
- [ ] Two attempts and a queue with Claude Code, not just the demo agent
- [ ] Changing the shortcut and start at login, tried by hand
- [ ] Install on a fresh Mac account
- [ ] Claude Code run on a larger project
- [ ] New preview build, 0.2.0

The full manual list is in the [release checklist](RELEASE_CHECKLIST.md), and the spec is in [PRD.md](PRD.md).
