<p align="center">
  <img src="docs/media/icon.png" width="96" height="96" alt="Patchbeam icon: two light rays converging into a green plus sign">
</p>

<h1 align="center">Patchbeam</h1>
<p align="center"><b>From broken to verified, without breaking your flow.</b></p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-0D1016?logo=apple&logoColor=white">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-arm64-8C93FF">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-59D5A3"></a>
  <a href="https://github.com/sheehanlloyd/Patchbeam/actions/workflows/ci.yml"><img alt="CI status" src="https://github.com/sheehanlloyd/Patchbeam/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/sheehanlloyd/Patchbeam/releases"><img alt="Latest release" src="https://img.shields.io/github/v/release/sheehanlloyd/Patchbeam?include_prereleases&label=release"></a>
</p>

<p align="center">
  <img src="docs/media/hero.gif" width="860" alt="The real Patchbeam panel at 5x speed: intake with a failing Python traceback, the scripted DemoAgent editing calculator.py in a separate worktree, the Git diff, a host-run check going from exit 1 to exit 0, and an explicit apply.">
</p>

Patchbeam is a small native Mac app that lives in your MacBook's notch. Paste a failing test, and it runs your coding agent in a **separate Git worktree**, runs **your** check command itself, and shows the real exit code and diff. Nothing touches your branch until you click Apply.

<p align="center">
  <a href="https://github.com/sheehanlloyd/Patchbeam/releases"><b>Download</b></a> ·
  <a href="docs/media/Patchbeam-Demo.mp4"><b>Watch the real demo (53 s)</b></a> ·
  <a href="#build-from-source"><b>Build from source</b></a>
</p>

---

## Why Patchbeam

`test_total_adds_tax` just failed: `AssertionError: 27.0 != 33.0`. You could stop what you're doing, open a chat, paste, wait, copy code back, and re-run the tests yourself. Or you press <kbd>⌃⌥Space</kbd>, paste the traceback, and keep working. A minute later the notch says **Selected checks passed** and shows a one-line diff, the command it ran, and `exit 1 → exit 0`. You decide whether to apply it.

## See it work

<img src="docs/media/08-review-proof.png" width="420" align="right" alt="Proof tab: After (patch) Selected checks passed, exit 0, 3 tests ran, 3 passed; Before (base) Check failed, exit 1, 2 passed, 1 failed.">

[`Patchbeam-Demo.mp4`](docs/media/Patchbeam-Demo.mp4) (53 s, real time) is a complete run of the app on this repo's bundled `broken-python` fixture. Chapter times come from the app state recorded for each frame ([chapters.txt](docs/media/chapters.txt)):

- **0:00** Dormant island, then glance
- **0:07** Intake: traceback, freshly generated fixture repo, DemoAgent, check approval
- **0:12** Worktree created, baseline check **fails (exit 1)**, agent edits `calculator.py`
- **0:16** Patchbeam runs the check: **exit 0**, *Selected checks passed*
- **0:23** Changes: the Git diff
- **0:28** Proof: after (exit 0, 3 passed) next to before (exit 1)
- **0:34** Explicit apply confirmation → **0:39** applied to the working tree, nothing committed

<br clear="right">

### With a real agent

The same flow with **real Claude Code 2.1.322** doing the edit, in real time. Patchbeam still runs the check itself. Full quality: [`Patchbeam-Agent-Run.mp4`](docs/media/Patchbeam-Agent-Run.mp4) (38 s, recorded 12 November 2026).

<p align="center">
  <img src="docs/media/agent-run.gif" width="760" alt="Live Claude Code run in the Patchbeam panel, in real time: the check fails with exit 1, Claude Code edits calculator.py in a worktree, the check passes with exit 0, and the patch is applied.">
</p>

### How it holds up

Measured on 27 December 2026 on a MacBook Pro (M4 Pro, macOS 26.5.1), release build. Each repair starts from a fresh broken repo and uses real Git and real tests with the scripted DemoAgent, so these times leave out any model.

| Simulated repair | Passed | Median time | Range |
|---|---|---|---|
| Fix works first time | 10 of 10 | 1.33 s | 1.30–1.64 s |
| First fix is wrong, one retry | 10 of 10 | 2.20 s | 2.13–2.55 s |
| Agent asks for permission | 10 of 10 | 1.50 s | 1.47–1.81 s |

The three sets ran at the same time. The app's panel was up 63–107 ms after launch code started (5 launches). Left idle for 40 s it used about 0.01 s of CPU time and 56 MB of memory. The test suite has 210 tests, all passing. More detail is in the [quality report](docs/QUALITY_REPORT.md).

### About the recordings

Every frame is Patchbeam's own panel window, rendered by the running app while it did the real work (real Git, real `python3 -m unittest`, real apply). Captions come from the app state recorded for each frame. The agent in the main video is the **scripted DemoAgent (no model)**. The agent clip is labeled as a live Claude Code run. Each video names its agent on every frame. How the media is made, and what it doesn't show, is in [ADR-0003](docs/adr/0003-self-rendered-media.md).

## What makes it different

| From error | Isolated agent | Real proof | You decide |
|---|---|---|---|
| Paste a traceback or drop a `.log` on the notch. ANSI noise is stripped and likely secrets are flagged before anything is sent. | The agent works in an app-owned `git worktree` on a `patchbeam/<id>` branch. Your files and uncommitted edits are untouched. | Patchbeam runs your approved check without a shell. **Selected checks passed** appears only for exit 0 on the exact patch you're looking at. Edit a file and the badge is revoked. | **Apply** writes to your working tree only after checking the base commit and dirty files. It never commits, pushes or merges. |
| <img src="docs/media/03-intake-demo.png" width="200" alt="Intake panel with traceback, repository and check approval"> | <img src="docs/media/05-running.png" width="200" alt="Cockpit while the agent runs, showing worktree and baseline events"> | <img src="docs/media/07-review-changes.png" width="200" alt="Changes tab with the one-line Git diff"> | <img src="docs/media/09-apply-confirm.png" width="200" alt="Apply confirmation: working tree only, nothing committed"> |

## Quick start

**Fastest honest path: build from source (about 2 minutes on an M-series Mac with Xcode installed).**

```bash
git clone https://github.com/sheehanlloyd/Patchbeam.git
cd Patchbeam
./scripts/bootstrap.sh --check
./scripts/build.sh release
open build/Release/Patchbeam.app
```

Then open the menu bar icon and choose **Try the Demo Repair (no model)**, or press <kbd>⌃⌥Space</kbd>.

**Prebuilt app:** grab the DMG from [Releases](https://github.com/sheehanlloyd/Patchbeam/releases). See [Installation](#installation) for the first-launch step.

## System requirements

| | Tested | Notes |
|---|---|---|
| macOS | macOS 26.5; CI on macOS 15 | Requires macOS 15 or later |
| Hardware | MacBook Pro 14" (Mac16,8), Apple silicon, built-in notch | No notch? You get a floating capsule below the menu bar |
| Toolchain | Xcode 26.6 / Swift 6.3.3; CI on Xcode 16 | Swift 6 language mode |
| Git | 2.51.0 | Any recent Git with `worktree` |
| Python | 3.14.7 | Only for the bundled fixture (standard library only) |
| Agent (optional) | Claude Code 2.1.322 | See [Provider support](#provider-support) |

## Installation

### From the DMG
1. Download `Patchbeam-0.1.0-arm64-unsigned-preview.dmg` and its `.sha256` from [Releases](https://github.com/sheehanlloyd/Patchbeam/releases).
2. Verify it: `shasum -a 256 -c Patchbeam-0.1.0-arm64-unsigned-preview.dmg.sha256`
3. Open the DMG and drag **Patchbeam** into **Applications**.
4. Open Patchbeam. macOS blocks it the first time, so go to System Settings → Privacy & Security and click **Open Anyway**. Release builds are ad-hoc signed rather than notarized, so macOS asks once. There's no need to turn Gatekeeper off.

### Build from source
```bash
./scripts/build.sh release        # → build/Release/Patchbeam.app (+ build/Release/patchbeam-cli)
open build/Release/Patchbeam.app
```
Use `./scripts/build.sh debug` for `build/Debug/Patchbeam.app`. Set `PATCHBEAM_HOME=/some/dir` to keep Patchbeam's data somewhere other than `~/Library/Application Support/Patchbeam`.

## First fix tutorial

1. See the bug for yourself, headless and fully offline:
   ```bash
   ./scripts/fixture-demo.sh --headless
   ```
   This creates a fresh repo from `Tests/Fixtures/broken-python` in a temp folder, shows `python3 -m unittest -v` **exiting 1**, repairs it in a worktree with the scripted DemoAgent, shows **exit 0**, checks that the source is still broken, then applies and confirms that `HEAD` didn't move and nothing was staged. It ends with `RESULT: PASS`.
2. In the app: menu bar icon → **Try the Demo Repair (no model)**. Patchbeam creates a fixture repo in its own folder and fills in Intake.
3. Tick **Approve running `python3 -m unittest -v` in the worktree**, then click **Start Repair** (<kbd>⌘↩</kbd>).
4. Watch Activity, then look at **Changes** and **Proof**. Click **Apply to My Branch…** and confirm.
5. For your own project, choose a repository, type its check command, approve it, and pick **Claude Code** as the agent.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| <kbd>⌃⌥Space</kbd> | Open/close Patchbeam (global; change it in Settings → General) |
| <kbd>⌘↩</kbd> | Primary action (Start Repair, Apply…, Retry) |
| <kbd>⌘.</kbd> | Stop the running agent |
| <kbd>⌘1</kbd> / <kbd>⌘2</kbd> / <kbd>⌘3</kbd> | Activity / Changes / Proof |
| <kbd>⌘N</kbd> | New repair |
| <kbd>⇧⌘V</kbd> | Paste the clipboard into Intake |
| <kbd>Esc</kbd> | Close the frontmost transient thing (confirmation, message, intake, panel). It never stops an agent. |

Drag and drop has a keyboard alternative (**Paste**, **Choose Log…**). If macOS or another app already uses the shortcut, Settings → General says so and you can pick another there. The menu bar item always works.

## Settings worth knowing

<img src="docs/media/settings-general.png" width="420" align="right" alt="General settings: global shortcut with a Change button, hover to glance, reduce motion, increase contrast, open in editor, and start at login switched off.">

- **Global shortcut:** click **Change…** and press the keys you want.
- **Start at login:** off unless you turn it on.
- **Increase contrast:** follows macOS, or turn it on for Patchbeam alone.
- **Hide in full screen:** hides the panel while another app is full screen (Display tab, off by default). macOS doesn't tell apps when the screen is shared, so use **Hide Notch Panel** in the menu bar item before you share.
- **Keep finished repairs:** forever, or 7, 30 or 90 days (Privacy tab). Repairs you haven't reviewed are never cleared.

<br clear="right">

<p align="center">
  <img src="docs/media/contrast.png" width="760" alt="The Proof tab side by side: normal contrast on the left, and increased contrast on the right with brighter small text and clearer borders.">
</p>

## More than one repair

**Line them up.** While a repair is running, **Start Repair** becomes **Add to Queue**. Repairs run one at a time, and you can reorder, remove, pause and resume them. If one fails, the next still starts. After a restart the queue waits until you press **Resume Queue**.

**Compare two attempts.** Tick **Compare two attempts** under Advanced to run the same problem twice, in two worktrees from the same commit. Each attempt has its own diff and its own check result, and only one can be applied. With Claude Code this is two runs, and the budget applies to each.

<p align="center">
  <img src="docs/media/compare.png" width="760" alt="Two attempts at one problem side by side, each with its status, check result, change count and diff. Both are labeled as the scripted demo with no model used.">
</p>

## From the terminal

The app includes a small `patchbeam` tool. It only talks to the running app on your Mac, and it can't start, approve or apply a repair.

```bash
alias patchbeam=/Applications/Patchbeam.app/Contents/Helpers/patchbeam
python3 -m unittest 2>&1 | patchbeam capture   # put the output in Intake
patchbeam open                                 # show the panel
patchbeam status                               # list repairs and their state
```

## Privacy and safety

- **A worktree isn't a sandbox.** It isolates Git state, not files or network. Claude Code runs under its own account and policy. Patchbeam narrows it to `Read,Edit,Write` tools with `--restricted` and no MCP, but can't enforce your provider's behavior.
- **You see what's sent.** The provider receives the diagnostic you reviewed in Intake and can read files in the worktree. The DemoAgent sends nothing.
- **Nothing silent.** No auto-commit, push, merge or PR. No telemetry. No Accessibility or Full Disk Access permissions. Repository hooks are disabled for every Git command Patchbeam runs.
- Details: [docs/SECURITY.md](docs/SECURITY.md) · [docs/PRIVACY.md](docs/PRIVACY.md)

## Provider support

| Provider | Run | Stream | Approve | Resume | Tested version | Status |
|---|---|---|---|---|---|---|
| **Claude Code** (headless `stream-json`) | ✓ | ✓ | In Claude Code | ✗ | 2.1.322 | Verified end to end in the app and the CLI: baseline exit 1 → Claude Code edits `calculator.py` → host check exit 0 → applied (about $0.05 a run). Contract-tested against real captured streams. |
| DemoAgent (scripted, no model) | ✓ | ✓ | ✓ (scripted request) | ✗ | built-in | Offline demo on the bundled fixture. Always labeled “Demo — no model used.” |

Providers plug in through the `AgentAdapter` protocol ([ARCHITECTURE.md](docs/ARCHITECTURE.md)). Approvals stay in Claude Code's own terminal, and Patchbeam limits the agent to file read/edit tools.

Live provider smoke test (after `claude auth login`; spends from your provider account, capped by `--budget`; about $0.05 on the fixture):
```bash
./scripts/build.sh release
build/Release/patchbeam-cli fixture --into /tmp/pb-live         # pristine broken repo + a real traceback.log
build/Release/patchbeam-cli run --provider claude-code --repo /tmp/pb-live/broken-python-demo \
  --diagnostic-file /tmp/pb-live/traceback.log --check "python3 -m unittest -v" --budget 0.50 --yes
```
`run` prints its plan first and does nothing without `--yes`. It never applies unless you also pass `--apply` and the checks passed.

## Architecture

```mermaid
flowchart LR
  UI["Notch panel<br/>SwiftUI + AppKit"] -->|intent| O["RepairOrchestrator<br/>state machine + SQLite"]
  O --> W["App-owned Git worktree"]
  O --> A["Agent adapter<br/>Claude Code · DemoAgent"]
  A -->|edits| W
  O --> V["Host verifier<br/>argv, exit code, fingerprint"]
  V -->|runs check in| W
  O -->|events, proof| UI
  O -->|"Apply (you confirm)"| R["Your working tree"]
```
The SwiftUI panel sends intent to the orchestrator. The orchestrator creates a worktree, runs the agent there, runs your check itself, and reports events and proof back to the panel. Only a confirmed Apply touches your working tree. Full details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Building and testing from source

```bash
./scripts/bootstrap.sh --check        # prerequisites; installs nothing
./scripts/test.sh                     # 210 tests: unit, Git integration, golden path, provider contracts
./scripts/fixture-demo.sh --headless  # also: --scenario wrongFixThenFix | approval
./scripts/build.sh release            # app bundle + CLI
./scripts/record-demo.sh              # re-record docs/media from the real app
./scripts/release.sh                  # DMG + checksum; signs and notarizes when Developer ID credentials are set
```
CI runs the same commands on `macos-15` for every push and PR. Problems? See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## FAQ

**My Mac has no notch.** Patchbeam shows a small floating capsule centered below the menu bar. It never draws a fake notch.

**What does it cost?** Patchbeam is free (MIT). Real repairs use your own provider account. Each run is capped with `--max-budget-usd` (default $1.00, Settings → Agents).

**Can I start from a failed CI run?** Yes. Choose **From… → CI Run Link…**, paste the link to a failed GitHub Actions run and press Fetch. It uses your own GitHub CLI (`gh`), so that needs to be installed and signed in.

**Can I start from an error I can only see on screen?** Yes. Choose **From… → A Window or Screen…** and pick it. The text is read on your Mac and the picture isn't kept. It can contain mistakes, so check it before you start.

**Can I use Cursor, VS Code or Zed?** Yes, for review. **Open in Editor** opens the worktree in Cursor, VS Code, Zed or Xcode (whichever is installed, or the one you pick), at the first changed line where the editor supports it. For the repair itself, Patchbeam drives Claude Code.

**How do I remove all data?** Settings → Privacy → Delete All Local History, or delete `~/Library/Application Support/Patchbeam`. See [PRIVACY.md](docs/PRIVACY.md).

**Which permissions does it need?** None for repairs. Reading text from a window uses the macOS picker, and macOS may ask for Screen Recording for that.

**Does it work offline?** The DemoAgent path is fully offline. Real agents need their provider.

**Why no auto-merge or auto-commit?** Passing the selected checks doesn't prove a fix is right. You review the diff and decide.

## Contributing, security, license

[CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) · [CHANGELOG.md](CHANGELOG.md) · [MIT License](LICENSE) · [Roadmap](docs/ROADMAP.md) · Quality status: [docs/QUALITY_REPORT.md](docs/QUALITY_REPORT.md)

Patchbeam is an independent project. Claude Code is a product of Anthropic and is used here only through its documented CLI.
