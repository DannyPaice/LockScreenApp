You are B2, the saver engineer for the Pixel Screen Saver M0 spike. **Goal 3: read the shared JSON and show it.** Working directory: /Users/User/Documents/ScreenSaver. The user is asleep and nobody will answer questions. Make conservative choices, document them, and keep going. Your final message is your report.

## Read first
1. CLAUDE.md
2. Shared/Contract.md:
   - §2: the JSON schema and decoding
   - §3: the path rule. Try EVERY candidate; log id, path, readable, errno from `open(O_RDONLY)` and decode success; display the first candidate that decoded.
   - §4: heartbeat drives the 5 s poll
   - all amendments, plus the ORCH note at the end of this brief
3. Shared/SharedState.swift. Read it only; you may not edit it. It has `SharedState.makeDecoder()` and `SharedPaths.candidates`.
4. Saver/*.swift, your code. BounceScene already reserves a second label (`setSharedText`). Check that it works on BOTH render paths, SKView and `dl`/SKRenderer.
5. .agents/done/B3-goal3 (how the app writes). The three files currently exist with message "hello from B3".
6. .agents/evidence/trials/*.log, if present: host evidence on whether `~/.pixelsaver/pacing` was readable in legacyScreenSaver (`pacing file … readable=`).

## Implement
- `Saver/SharedReader.swift`:
  - `func readAll() -> [CandidateResult]`. For each candidate it does:
    - `open(path, O_RDONLY)`, recording errno
    - read via `FileManager.default.contents(atPath:)` or `Data(contentsOf:)`
    - decode with `SharedState.makeDecoder()`
  - Each result has id, path, readable, errno, decoded, message, updatedAt and an error string.
  - Log one line per candidate, category `shared`:
    `shared read id=<cid> path=<p> readable=<b> errno=<n> decoded=<b> message=<m> updatedAt=<iso> err=<e>`
  - Then log one summary line: `shared summary first=<cid|none> okIds=<a,b,..> host=<bundle id>`.
- Call it on activation and then every 5 s from the heartbeat. Only active instances do this, and it must cost nothing when inactive.
  - Log the per-candidate lines on the first read, and again only when a result changes. That stops the log from flooding every 5 s.
  - Log the summary every time it changes.
- On-screen second label, on both render paths:
  - `shared: "<message>" · <updatedAt, local time HH:mm:ss> · via <cid>`
  - or `shared: none (see log)`
  - Keep it readable at full screen, using the same font approach as the build label.
- Don't write anything from the saver. Read only.

## Files you may edit (ONLY these)
- Saver/*.swift
- .agents/done/B2-goal3

Don't edit Shared/, App/, project.yml, scripts/, research/ or docs. Don't install, don't kill host processes, don't start the screen saver, and don't commit. Don't modify or delete the state files.

## Verification (real output only)
1. `scripts/install.sh --no-install` and the strict typecheck (plain and with -D DEBUG). Both clean.
2. Harness, out of host. Show the per-candidate lines and the summary, for both `pacing=v0` and `pacing=dl`. Use the DEBUG `PIXELSAVER_PACING_FILE` override to point at a temp pacing file; don't create ~/.pixelsaver/pacing.
   - The 3 files exist → `first=appSupport`, and all three show decoded=true.
   - Then rewrite the 3 files with the app's automation mode, `build/Build/Products/Debug/PixelSaverApp.app/Contents/MacOS/PixelSaverApp --write "harness update"`, while the harness runs. Within about 5 s the summary and label update (show the change-triggered log lines).
   - Simulate a missing candidate by pointing nothing at it. You can't move the user's files, so prove the "none" path with a DEBUG-only override env `PIXELSAVER_SHARED_DIR_OVERRIDE` that swaps the candidate list to temp paths. Document it, and gate it to DEBUG like the pacing override.
   - Restore at the end: run `PixelSaverApp --write "hello from B3"` so the files hold the expected message for the host test.
3. Regressions: willstop → release → deinit on both paths, and same-display lame-duck. Confirm the 5 s poll is invalidated with the heartbeat.
4. CPU: confirm the poll adds nothing measurable (one sample with and one without).

## ORCH note
The default pacing variant may change from v0 after the host trials. Don't hard-code assumptions about which path is default; the label must work on both.

## Completion
Write .agents/done/B2-goal3 with:
- STATUS
- the changes
- the verification output
- the exact host-test expectations (the grep lines ORCH should look for)
- deviations
- Requests for ORCH

Then end with a concise summary.
