# Goal 1 results — first real-host run (ORCH notes, 2026-11-28)

Build `20261128-124542`, installed via `scripts/install.sh`. Log: `~/Desktop/goal1.txt` (from 2026-11-28 23:38:49). Copy in `.agents/evidence/goal1-host.log`.

## User report
"The screen saver works, saw the square and in full screen. However … on my main display (ultrawide), the animation wasn't smooth but a little slower in frame rate."

## Observed in legacyScreenSaver (macOS 27.2.1)
- **Preview (System Settings):** host pid 17588 created preview views with `frame={{0,0},{0,0}} isPreview=true` (2 instances, seq 0/1), so they were classed as degenerate at init and **never drew** → the preview is blank. *The frame is zero at init and set later.* (Matches known-issues Q1 / Aerial #1396.)
- System Settings also created a full-size (3440×1440, isPreview=false) instance in pid 17589 that was never started, then torn down (windowNil) and **deinit** (matches FB18697726 "two instances on preview").
- **Full screen** (`open -a ScreenSaverEngine.app`): one process (pid 17589), **one instance per display** inited 2 ms apart, both active, no lameduck. `displayKey=3:1080x1920` (HP V24i, 60 Hz, target 30) and `2:3440x1440` (S34C65xU, 100 Hz, target 25).
- **Measured fps:** HP 30.0 ×5; S34C65xU **18.8, 18.5, 17.5, 21.1, 16.9** against target 25. User-visible stutter. The same pattern appeared in the B2 harness with 2 displays in one process (16.5–20.9); 1 display alone gave about 29.
- **Stop sequence** (mouse moved, no lock since the delay is 60 s):
  - `com.apple.screensaver.willstop` **is delivered on 27.2.1**. R1 could not find the string locally; this is runtime proof.
  - Order: willstop → (both instances) super.stopAnimation + teardown(willstop) → didstop → screenIsUnlocked (object=`501`, the uid) → windowNil teardown → **deinit both** → host process exited on its own (no legacyScreenSaver afterwards).
- No `WARNING no screen`, no unparsable/lameduck decisions.
