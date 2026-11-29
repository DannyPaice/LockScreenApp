You are B2, the saver engineer for the Pixel Screen Saver M0 spike. This is FIX ROUND 2 for Goal 1. An independent reviewer (V1) found a blocker, and ORCH has amended the contract. Working directory: /Users/User/Documents/ScreenSaver.

## Read first (mandatory)
1. CLAUDE.md
2. Shared/Contract.md §4. Read **"Amendments v2"** and the new **"Amendments v3" (A7, A8, A9)**. The newest amendments win.
3. All files in Saver/ (your current code).
4. .agents/done/B2-goal1-fix (your previous round's report; it describes the harness you can reuse).

## V1's blocker (verbatim summary)
`Saver/PixelSaverView.swift` `handleNewInstance` (about lines 362-376) lame-ducks self on any other UUID with the same display key. It doesn't check whether the sender is older, or whether the sender is in this process. Distributed delivery is async with unbounded latency, so the following can happen:
1. A activates and posts.
2. B activates, and the registry lame-ducks A.
3. A's late post reaches B, and B lame-ducks itself.
4. The display is black for the session.
Two host processes that start close together on one display can also kill each other.
A7 fixes this: ignore uuids that are in this process's registry, and lame-duck cross-process only when the sender activated later than self.

## Files you may edit (ONLY these)
- Saver/*.swift
- .agents/done/B2-goal1-fix2
The same restrictions as before apply:
- no edits outside Saver/
- no installing
- no killing legacyScreenSaver
- no commits
- harness code lives outside the repo

## Changes
- **A7:** the object format is `"<uuid>|<displayKey>|<activatedAtMs>"`. Ignore in-registry uuids. Cross-process, lame-duck only when `theirMs > myMs` and the display key is the same. Log each decision as one line: `notif newInstance id from inRegistry theirKey myKey theirMs myMs decision=<ignore-self|ignore-inproc|ignore-otherdisplay|ignore-older|lameduck|unparsable>`.
- **A8:** the display key is `"<CGDirectDisplayID>:<W>x<H>"` (integer points of the bounds), with the fallback `"nil:<W>x<H>"`. Activating with the fallback key logs a warning.
- **A9:**
  - Degenerate instances skip the screen-change observer.
  - The exit path (flag off) also requires `frame.width >= 400 && frame.height >= 300`.
  - Fix the degenerate log wording.

## Verification (paste the REAL output into the marker; no placeholders)
1. `scripts/install.sh --no-install`: the BUILD SUCCEEDED line and the summary. Report any warnings from Saver/.
2. Strict typecheck (the same command as last round): its output.
3. Harness runs, each preceded by `pgrep -lf "ScreenSaverEngine|legacyScreenSaver"`, which must show none running:
   a. **In-process race:** create and start A, then immediately (no run-loop spin in between) create and start B in the same window. Then spin the run loop for 2 s. Expect A to be lame-ducked by the registry. A's late post must give B `decision=ignore-inproc`, and B stays active (`isAnimating=true`, 1 subview).
   b. **Simulated cross-process older post:** after B is active, post a fake `newInstance` from a random uuid with B's displayKey and `activatedAtMs = B's - 5000`. Expect `decision=ignore-older`, and B stays active.
   c. **Simulated cross-process newer post:** the same, with `activatedAtMs = B's + 5000`. Expect `decision=lameduck`.
   d. **Preview-size instance:** a 400×300 instance and an 800×600 instance in windows on the same screen. Expect different keys and no lameduck between them.
   e. **Two displays:** re-run your previous two-display check. Expect no lameduck. Paste the fps lines.
   f. **Unparsable object:** post the old 2-field format and expect `decision=unparsable`.
   For each run, paste the matching `/usr/bin/log show ... processID == <pid>` lines.
4. Re-run your previous willstop → release → deinit check, to confirm A2 still holds.

## Completion
Write .agents/done/B2-goal1-fix2 with:
- STATUS
- the changes
- the verification output (real text)
- deviations
- Requests for ORCH

Then tell the user in the pane: "B2 fix 2 done — you can close this pane." and stop.
