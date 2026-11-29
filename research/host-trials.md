# host-trials.md — unattended host pacing trials (ORCH, 2026-11-29 ~01:00, user asleep)

Build `20261128-145730` (B2 fix 4: runtime pacing switch). Script: `scripts/agents/host-trial.sh`. Raw logs: `.agents/evidence/trials/trial-*.log`.

## Result: `dl` (NSView.displayLink → SKRenderer → CAMetalLayer) works in the real host
Both displays in one legacyScreenSaver process, pacing file `~/.pixelsaver/pacing` = `dl`:

| Display | heartbeats (10 s windows) | presented fps | presented jitter | drawableWaitMax |
|---|---|---|---|---|
| S34C65xU 100 Hz (main) | 24.9, 25.0, 25.0, 25.0, 25.0 | 24.7 → 25.0 | 0–4.4 ms | ≤1.8 ms |
| HP V24i 60 Hz | 29.8, 30.1, 30.0, 30.0, 29.9 | 29.7 → 30.0 | 0–5.3 ms | ≤1.7 ms |

No start freeze (V6 build: 0.5 fps / 1.1 s stalls / 0.0 fps on the ultrawide), no drawable stalls, 0–1 dropped frames per 10 s.
Occlusion diagnostics read `occlusionVisible=false occlusionRaw=8192` the whole time on BOTH displays even while rendering fine → occlusionState is not meaningful inside legacyScreenSaver; the lock-shield/occlusion hypothesis for the SKView freeze is unproven.
Visual confirmation by the user is still pending (user asleep).

## Goal 3 evidence (early)
`pacing file path=/Users/User/.pixelsaver/pacing readable=true errno=0 value=dl source=realHome` inside legacyScreenSaver →
**the sandboxed host can read a file in a real-home dotfolder (`~/.pixelsaver/`)**, consistent with the `/` read-only entitlement (sandbox-facts §2).

## Trials v0 / v6 / v30: did not run (invalid)
- `caffeinate -u` (declare user activity) did **not** dismiss the saver (no willstop).
- Fallback `killall legacyScreenSaver` killed the host but **left ScreenSaverEngine running**; later `open -a ScreenSaverEngine` only re-activated that stuck engine → views attached at the end of each run but `startAnimation` was never called.
- `killall ScreenSaverEngine` afterwards: by then the 60 s password delay had passed → **screen locked** (`CGSSessionScreenIsLocked=Yes`), and every new engine logs
  `SACScreenSaverIsRunning: isRunning = 1` / `main -- Screen Saver Already Running; Exiting.`
  → the session agent believes a saver is still running. This is the "macOS refuses to launch the saver" state from known-issues Q1.
- **Lesson:** never kill saver processes in automated tests; there is no clean programmatic dismiss found yet. Recovery expected via user unlock (UNVERIFIED), else log out / restart.
