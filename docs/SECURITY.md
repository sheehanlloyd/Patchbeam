# Security model

## Trust model
- **Pasted logs are untrusted.** They can contain secrets, prompt injection, escape sequences or huge payloads. Patchbeam strips ANSI/OSC/C1/bidi controls, caps size (keeping head and tail), flags likely secrets for one-click redaction, and passes the text to the agent inside a fenced `<diagnostic>` block marked as untrusted data.
- **CI logs are untrusted too.** **From… → CI Run Link…** runs your own `gh`, only for a link you pasted and only when you press Fetch. Only `https://github.com/…/actions/runs/…` links are accepted, and each part is validated before it goes into a fixed argv (no shell, prompts off, timeout, capped output). The result gets the same stripping, trimming and secret flagging as a pasted log, and never starts a repair by itself.
- **Text read from a window is untrusted too.** Another app decides what is on screen. The picture is taken only after you pick the content in the system picker, is kept in memory, and is read on this Mac. The text gets the same stripping, trimming and secret flagging as a paste, and never starts a repair by itself. Recognition makes mistakes, including in secrets, so the scanner can miss one it would have caught in pasted text. Check the text before you start.
- **Repositories are untrusted.** Every Git call passes `-c core.hooksPath=/dev/null -c core.fsmonitor=false` (plus `--no-ext-diff --no-textconv` for diffs), so no repository-controlled code runs during inspection, worktree creation, diffing or apply.
- **Check commands run repository code.** The user must approve the exact argv. Approval is cleared whenever the command changes. It runs without a shell, in the worktree, with a minimal environment, a timeout and capped output.
- **A worktree is not a sandbox.** It isolates Git checkout state only. The agent's own runtime (Claude Code) can read other files or use the network under its own policy. Patchbeam narrows that policy (`--tools Read,Edit,Write`, `--restricted`, no MCP, no settings sources) but can't enforce it.

## Terminal helper
`patchbeam` talks to the running app over a Unix socket. There is no network listener.

- The socket is in an owner-only (0700) folder in Patchbeam's data folder, with mode 0600. Both ends check the other's user ID before anything is sent. A linked or foreign-owned folder or socket is refused.
- There are three operations: capture text, open the panel, list repairs. None can run a command, start, approve, apply or discard anything, or make the app read a file. The tool reads the file itself and sends the text, which is treated like a paste.
- If you hid the panel from the menu bar item, a terminal command doesn't bring it back.
- Messages carry a version, are decoded strictly, and are limited to 1 MiB. Stalled clients time out and only a few connections are served at once.
- **Limit:** any program running as you can use the socket. It could put misleading text in the intake (with `--replace`, over your own), pick a repository there, or read repair titles and repository names. It still can't start a repair or approve a check, so read the box before you do. A repository you approved a check for before comes back with that approval, as it does when you pick it in the app.

## Threats and mitigations (PRD §14.3)

| Threat | Mitigation in this build | Residual risk |
|---|---|---|
| Prompt injection in logs/repo | Fenced untrusted diagnostic; no shell tool for the agent; host-owned verification | The model may still be misled into a bad edit; you review the diff |
| Malicious check script | Explicit approval of exact argv; no shell; timeout; process group kill | The script has your user's permissions |
| Secret leakage | Local scanner + Redact button; minimal env (no `ANTHROPIC_*` or other vars forwarded); `.env` and ignored files aren't in the worktree | Git-tracked secrets are in the worktree; scanner is fallible |
| Symlink/path escape | `realpath`-based containment before creating/removing worktrees and resolving check executables | TOCTOU between check and use |
| Patch applied over user edits | HEAD must equal base; touched paths must be clean; `git apply --check`; working tree only; reverse-check after | Manual merge may be needed |
| Approval race / replay | One pending request; responses only while pending; expiry auto-denies; replay throws `approvalStale` | Provider semantics vary |
| Fake success | `reviewReadyVerified` requires a passing host verification for the exact patch fingerprint | Passing tests don't prove correctness |
| Supply chain | No third-party Swift packages; system SQLite; CI actions pinned by SHA | Unsigned preview builds aren't notarized |

## Not implemented in v1
Telemetry, auto-update. Neither of these attack surfaces exists in this build.
