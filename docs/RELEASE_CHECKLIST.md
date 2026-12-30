# Release checklist

Mark an item only with evidence (a command's output, a file, or a CI run link). Current status lives in [QUALITY_REPORT.md](QUALITY_REPORT.md).

## Every release
- [ ] `./scripts/bootstrap.sh --check` passes on the release machine
- [ ] `./scripts/test.sh` passes (record the count)
- [ ] `./scripts/fixture-demo.sh --headless` passes for `fix`, `wrongFixThenFix`, `approval`
- [ ] CI is green on the release commit
- [ ] `./scripts/record-demo.sh` re-recorded; the MP4 was watched end to end; stills reviewed
- [ ] `./scripts/check-docs.sh` passes; README commands re-run verbatim
- [ ] `CHANGELOG.md` and `VERSION` updated

## Trusted public release (blocked until credentials exist)
- [ ] Developer ID Application certificate in the keychain (`DEVELOPER_ID_APPLICATION`)
- [ ] `xcrun notarytool store-credentials` profile (`NOTARY_PROFILE`)
- [ ] `./scripts/release.sh` → `codesign --verify`, `notarytool … --wait` accepted, `stapler validate`, `spctl --assess` accepted
- [ ] SHA-256 published next to the DMG

## Unsigned preview (current path)
- [ ] `./scripts/release.sh` without credentials → `dist/Patchbeam-<v>-arm64-unsigned-preview.dmg` + `.sha256`
- [ ] Release notes say **unsigned, not notarized**, and give the Privacy & Security → Open Anyway steps (never “disable Gatekeeper”)

## Releasing from GitHub Actions
The `Release` workflow (`.github/workflows/release.yml`) builds the DMG and its checksum on GitHub.

**Trial run.** On GitHub, open Actions → Release → Run workflow. It runs the tests and demos, then attaches the DMG and `.sha256` to the run as `release-dmg`. Nothing is published, and signing secrets aren't used.

**Set up once.** In Settings → Environments, create an environment named `release` before pushing the first tag (otherwise GitHub creates it with no protection). Add yourself as a required reviewer, and limit it to tags matching `v*`.

**Secrets (only for a signed release).** Add all six to the `release` environment, or none of them. With some but not all, the run fails.

| Secret | What goes in it |
| --- | --- |
| `DEVELOPER_ID_CERTIFICATE_P12` | Your Developer ID Application certificate and private key, exported as `.p12`, then base64 (`base64 -i cert.p12 \| pbcopy`) |
| `DEVELOPER_ID_CERTIFICATE_PASSWORD` | The password you set when exporting the `.p12` (not empty) |
| `DEVELOPER_ID_APPLICATION` | The certificate's full name, e.g. `Developer ID Application: Name (TEAMID)` |
| `NOTARY_APPLE_ID` | The Apple ID used for notarizing |
| `NOTARY_TEAM_ID` | Your 10-character team ID |
| `NOTARY_APP_PASSWORD` | An app-specific password for that Apple ID |

**Before the first signed release,** change the About tab in Settings, which always says "unsigned development preview".

**Publish.**
1. Set `VERSION` and `CHANGELOG.md`, and merge to `main`.
2. Tag that commit and push the tag: `git tag v0.1.0 && git push origin v0.1.0`. The tag must be `v` plus `VERSION`, optionally with a suffix such as `v0.1.0-preview`.
3. Approve the run if the environment asks.
4. The run saves a **draft** release. Under Releases, download the DMG, try it, edit the notes, then click Publish.

Without secrets the draft is an unsigned preview marked as a pre-release. The workflow never replaces an existing release; to redo one, delete the draft first and re-run the job.

## Hardware and environment checks (manual)
- [ ] Notched MacBook (Air and/or Pro): dormant island flush with the camera housing, nothing under the cutout
- [ ] External non-notched display: floating capsule below the menu bar; unplugging while expanded re-homes
- [ ] Full-screen app and Spaces: panel visibility as documented; Hide toggle works
- [ ] VoiceOver walkthrough: open, start, stop, review, apply, deny
- [ ] Reduce Motion and Increase Contrast enabled
- [ ] Clean macOS user account or VM: install from DMG, first launch, onboarding, demo
- [ ] Live Claude Code run on the fixture (`patchbeam-cli run … --yes`) after `claude auth login`
- [ ] Optional desktop recording: grant Screen Recording to your terminal, then run `./scripts/record-desktop.sh`
