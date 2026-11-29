# TESTING.md: manual test guide (M0 spike)

Run the sections in order. Paste commands into Terminal from the project folder:

```
cd /Users/User/Documents/ScreenSaver
```
✅ verified on this Mac (read-only), 2026-11-28

**Evidence tags.** Each command or UI path has one:

| Tag | Meaning |
|---|---|
| `✅ verified on this Mac (read-only)` | Run on 2026-11-28 (macOS 27.2.1, build 26B131). It proves the command or option works, **not** that you will see the same result during a real saver run. |
| `⚠️ UNVERIFIED — confirm during test` | Not safe for the docs writer to run. If it's wrong, write down what you actually saw. |
| `📄 from research` | From `research/known-issues.md` (question number given). Web sources, not tested here. |

---

## 0. Before you start

**Two terms**
- **`legacyScreenSaver`**: Apple's sandboxed host process that loads third-party savers. Your `.saver` is a plug-in inside it (a bit like a JAR loaded by someone else's JVM). 📄 from research (CLAUDE.md; known-issues Q1)
- **Unified log**: the macOS system log. The saver writes to it under the label ("subsystem") `com.example.pixelsaver`. Always type `/usr/bin/log`, because zsh has its own built-in `log`.

**Displays on this Mac** ✅ verified on this Mac (read-only), 2026-11-28, `system_profiler SPDisplaysDataType`

| Display | Setup | Refresh | Expected saver frame-rate target |
|---|---|---|---|
| S34C65xU (main) | 3440×1440 | 100 Hz | 25 |
| HP V24i | 1080×1920 (rotated, portrait) | 60 Hz | 30 |

**The on-screen label** is in the bottom-left corner. The upper line is `build <stamp> · <id8>` plus the pacing variant (for example `dl`). The lower line (Goal 3) is the shared message. 📄 from the code (`Saver/BounceScene.swift`, B2 markers); on a real display ⚠️ UNVERIFIED for the new build.
- `<stamp>` is when `scripts/install.sh` built the saver. macOS may keep running an **old copy** (📄 from research, Q5). If the stamp on screen differs from the installed one, your result doesn't count: go to section 2.
- **Every install has a new stamp.** Don't copy a stamp from this document: read it from the `Build stamp:` line at the end of the `scripts/install.sh` output. The build with Goal 3 and the `dl` default has a stamp of `20261128-160626` or later. Older ones (for example `20261128-124542`, the first host run) don't have the second label or the `dl` default.
- The stamp is in **UTC**, so it won't match your clock (this Mac shows AEST, 10 hours ahead of UTC). Log times and `--start` use **local** time.
- `<id8>` is a short random ID for one saver instance (one view object). Two displays should show two different IDs.

**Log watcher.** Open a second Terminal window and leave this running (Ctrl-C stops it):

```
/usr/bin/log stream --style compact --predicate 'subsystem == "com.example.pixelsaver"'
```
✅ verified on this Mac (read-only), 2026-11-28 (run with `--timeout 3s`; it started cleanly)

In real runs, the `Process[PID:TID]` column should show `legacyScreenSaver…` ⚠️ UNVERIFIED — confirm during test. Lines from `harness` come from a developer test program, not the real screen saver.

**Your current saver** is `FlipClock_Classic`, with a 600 s (10 min) idle time. ✅ verified on this Mac (read-only), 2026-11-28. Note it so you can switch back afterwards.

```
defaults -currentHost read com.apple.screensaver
```
✅ verified on this Mac (read-only), 2026-11-28

---

## 1. Install / reinstall

```
scripts/install.sh
```
⚠️ UNVERIFIED — confirm during test. Only the build-only form, `scripts/install.sh --no-install`, was run (✅ 2026-11-28). The copy, `xattr` and `killall` steps come from reading the script.

It generates the Xcode project, builds, stamps and signs the saver, copies it to `~/Library/Screen Savers`, and restarts the host. `--app` also builds the container app. `--no-install` only builds.

The output is long. Expect these headings, `** BUILD SUCCEEDED **`, then a summary like this:

```
==> 1. Generate Xcode project (xcodegen)
==> 2. Build PixelSaver.saver (Debug, arm64)
==> 3. Write build stamp
==> 4. Re-sign ad-hoc
==> 5. Install to /Users/User/Library/Screen Savers
==> 7. Summary
Build stamp: <yyyyMMdd-HHmmss, new every install>
Saver bundle: /Users/User/Library/Screen Savers/PixelSaver.saver
  "NSPrincipalClass" => "PixelSaver.PixelSaverView"
  "PixelSaverBuildStamp" => "<the same stamp>"
...
Signature=adhoc
```

(No step 6 without `--app`. "Ad-hoc" signing means signed locally without an Apple developer certificate. The "principal class" is the class the host creates after loading the plug-in.)

**Check the installed stamp** (`plutil -p` prints a settings file):

```
plutil -p "$HOME/Library/Screen Savers/PixelSaver.saver/Contents/Info.plist" | grep -E 'PixelSaverBuildStamp|NSPrincipalClass'
```
✅ verified on this Mac (read-only), 2026-11-28, against the copy in `build/` (the saver wasn't installed yet)

It must match the `Build stamp:` line of your install output. Write it here: `______________`

**Select PixelSaver**
1. Quit System Settings if it's open, then reopen it. ⚠️ UNVERIFIED — confirm during test
2. Go to **Wallpaper** → **Screen Saver…** button. ⚠️ UNVERIFIED on macOS 27 — confirm during test. 📄 from research (Q1): on Tahoe, the Screen Saver pane is a pop-up inside Wallpaper.
3. Choose **PixelSaver** (third-party savers may be under "Other", possibly at the bottom). ⚠️ UNVERIFIED — confirm during test

Optional way to open System Settings:
```
open -n 'x-apple.systempreferences:'
```
⚠️ UNVERIFIED — confirm during test. 📄 from research (Q1): the old `x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension` link no longer works on Tahoe, so don't use it.

**Confirm the selection:**
```
defaults -currentHost read com.apple.screensaver
```
✅ verified on this Mac (read-only), 2026-11-28 (currently shows FlipClock)

Expect `moduleName = PixelSaver;` ⚠️ UNVERIFIED — confirm during test. If it doesn't change but PixelSaver runs, record that.

Actual path you clicked: `______________________________`

---

## 2. Recovery

### The saver doesn't update, or won't launch

**Step 1: restart the host (only when no saver is showing).**
```
killall legacyScreenSaver
```
⚠️ UNVERIFIED — confirm during test. 📄 from research (Q5). "No matching processes" means it wasn't running, which is fine. (`install.sh` also kills `legacyScreenSaver-x86_64`.)

**Step 2: the 5-step clear** (from Apple developer support, "DTS"). 📄 from research (Q5, Apple forums thread 745327). The UI steps, the delete command and the follow-up commands are ⚠️ UNVERIFIED on macOS 27 — confirm during test.
1. In the Screen Saver settings, select a **different** saver.
2. Preview it.
3. Press **Esc**.
4. Delete your saver:
   ```
   rm -rf "$HOME/Library/Screen Savers/PixelSaver.saver"
   ```
5. Quit and relaunch System Settings.

Then run `killall legacyScreenSaver`, then `scripts/install.sh`, select PixelSaver again, and recheck the stamp.

**Step 3: reboot** (last resort). 📄 from research (Q5: old versions can stay cached until reboot). Use Apple menu → Restart.

### "Screen Saver Already Running": new saver starts exit at once

**What it is.** ✅ verified on this Mac, 2026-11-29 (`research/host-trials.md`, unattended trial). Killing saver processes (`killall legacyScreenSaver` or `killall ScreenSaverEngine`) **while a saver is running** left macOS believing a saver was still running. Every new `ScreenSaverEngine` then logged `SACScreenSaverIsRunning: isRunning = 1` and `main -- Screen Saver Already Running; Exiting.`, so new saver starts exit immediately. The session was also locked at that point.

**Rule.** Use `killall legacyScreenSaver` **only when no saver is showing** (this is what `install.sh` does). Never kill the host or the engine to dismiss a running saver: move the mouse instead. The only dismiss we found that doesn't work is `caffeinate -u` (it didn't dismiss the saver, ✅ same trial).

**Check whether you're in this state** (read-only; both ✅ run on this Mac, 2026-11-29):
```
ioreg -n Root -d1 | grep -o '"CGSSessionScreenIsLocked"=[A-Za-z]*'
```
`=Yes` means the session is locked. (The command printed `=Yes` during the trial. What it prints when unlocked is ⚠️ UNVERIFIED, probably `=No` or nothing.)
```
/usr/bin/log show --last 5m --style compact --predicate 'process == "ScreenSaverEngine"' | grep -i "already running"
```
Lines containing `Screen Saver Already Running; Exiting.` mean you're in the stuck state. (The command ran; it found no such lines now.)

**Recovery, in this order:**
1. Unlock the session with your password. ⚠️ UNVERIFIED that this clears it.
2. If saver starts still exit at once: **log out and back in**. ⚠️ UNVERIFIED
3. If that fails: **restart the Mac**. ⚠️ UNVERIFIED

### The screen goes black or freezes

Note the time and which display first. Then try these in order. All are ⚠️ UNVERIFIED — confirm during test:
1. Move the mouse, press Esc or Space, and wait 10 s.
2. If a password box may be hidden, type your password and press Return. Only do this if you're sure the screen is locked or black, so you aren't typing into a chat or document.
3. Press **Ctrl-Cmd-Q** (lock screen), then unlock.
4. If you can reach a Terminal **and the saver is no longer showing**: `killall legacyScreenSaver`. Don't use it while a saver is on screen (see the box above).
5. Hold the power button to force a shutdown (last resort; unsaved work is lost).

📄 from research (Q1): on Tahoe, piled-up instances can make macOS refuse to start third-party savers (black screen until restart). If it happens, record it. It's an important finding. Save your work before testing.

### Quarantine (only if macOS blocks the saver as untrusted)

"Quarantine" is a hidden file tag macOS adds to downloads. A locally built saver shouldn't have it (📄 from research, Q6, which marks this as inferred).

List tags (no `com.apple.quarantine` line is good):
```
xattr -lr "$HOME/Library/Screen Savers/PixelSaver.saver"
```
✅ verified on this Mac (read-only), 2026-11-28 (syntax run against the FlipClock saver)

Clear them (`install.sh` already does this):
```
xattr -cr "$HOME/Library/Screen Savers/PixelSaver.saver"
```
⚠️ UNVERIFIED — confirm during test. 📄 from research (Q6)

---

## 3. Goal 1 test: render

### 3-0. The pacing switch (optional)

The saver has several ways to draw frames. The default needs no setup. A one-word text file picks another one, with no rebuild. ✅ the file is read inside the real host (`pacing file path=/Users/User/.pixelsaver/pacing readable=true errno=0 … source=realHome`, `.agents/evidence/trials/trial-dl.log`).

| Token | What it does |
|---|---|
| *(no file, or anything unknown/empty)* | Same as `dl` |
| `dl` (default) | Our own display link drives SpriteKit's `SKRenderer` into a Metal layer, one frame every N-th screen refresh. **25 fps on the 100 Hz display, 30 on the 60 Hz one.** ✅ verified in the host (`research/host-trials.md`, build `20261128-145730`). |
| `dl2` | Same as `dl`, but lets 2 frames be in flight. Only try it if `dl` skips frames on the HP display (see the table below). ⚠️ UNVERIFIED in the host |
| `v0` | Plain SpriteKit `SKView`, per-display rate. This was the first build, and it stuttered on the ultrawide (16.9–21.1 fps against a target of 25, ✅ `research/goal1-results.md`). |
| `v6` | `SKView`, both displays on one shared rate (20 fps). ✅ froze the ultrawide in the host (0.5 fps, `research/host-trials.md`). Don't use. |
| `v30` | `SKView`, 30 on every display. Never measured in the host. |

**Set it** (then start a new saver run; the file is read each time a saver instance starts):
```
mkdir -p ~/.pixelsaver && printf 'dl2\n' > ~/.pixelsaver/pacing
```
**Remove it** (back to the default `dl`):
```
rm ~/.pixelsaver/pacing
```
⚠️ UNVERIFIED — confirm during test (the commands are plain shell; only the file read is verified). `~/.pixelsaver/` also holds `state.json` from Goal 3, so don't delete the folder.

**The label shows the variant**, so you can see what is running. Confirm in the log:
```
/usr/bin/log show --last 10m --style compact --predicate 'subsystem == "com.example.pixelsaver"' | grep -E 'pacing file|renderPath='
```
✅ log format verified in host logs. Check `using=` (what runs) and `source=realHome`. `unknownToken=true` means a typo in the file (it ran `dl`).

**How to read `heartbeat dl`** (one line per display every 10 s):
```
/usr/bin/log show --last 10m --style compact --predicate 'subsystem == "com.example.pixelsaver"' | grep 'heartbeat dl'
```
✅ real host lines are in `.agents/evidence/trials/trial-dl.log`. Fields: `linkTicks` (screen refreshes seen), `rendered` (frames drawn), `presented` / `dropped` (frames that reached the screen / were dropped), `presentedFps`, `presentedJitterMs` (unevenness, lower is better), `skippedNoSlot`, `noDrawable`, `drawableWaitMaxMs`, `inFlight`.

Expected on a healthy run (per 10 s, uncovered):

| Field | 100 Hz (S34C65xU) | 60 Hz (HP V24i) |
|---|---|---|
| `linkTicks` | about 1000 | about 600 |
| `rendered` / `presented` | about 250 | about 300 |
| `presentedFps` | 24.7–25.0 (✅ host) | 29.7–30.0 (✅ host) |
| `skippedNoSlot`, `noDrawable`, `noCommandBuffer` | 0 | 0 |
| `drawableWaitMaxMs` | under 5 | under 5 |
| `inFlight` | 0 or 1 | 0 or 1 |

The builds after `20261128-145730` add fields at the end of the line: `noCommandBuffer`, `presentedHandlerFired` (should be about `rendered`), `maxInFlight`, `slotHoldMeanMs/MaxMs` (how long a frame holds the single slot) and `presentLatencyMeanMs/MaxMs`. 📄 from `.agents/done/B2-goal1-fix5`; ⚠️ UNVERIFIED in the host.

| What you see | Reading |
|---|---|
| `linkTicks` near 0 while the screen looks frozen | The system stopped the display link: the window is treated as hidden. |
| `linkTicks` and `rendered` normal, but `presented` near 0 and `dropped` near `rendered` | Frames are made but not shown (the window is covered, for example by the lock screen shield). Normal while locked. |
| `skippedNoSlot` above 0, `noDrawable` above 0 or `drawableWaitMaxMs` near 1000 | The compositor isn't returning drawables. |
| On the 60 Hz display `skippedNoSlot` above 0 or `presented` under about 295 | With one frame in flight, the presentation delay may cost frames. Compare `slotHoldMaxMs` and `presentLatencyMaxMs` with 33 ms. If they get close, try `dl2`. |
| `inFlight=1` and `presentedHandlerFired=0` for a long time | Rendering is stuck on that display. The other display should keep its fps. |
| All normal and the motion looks smooth from the first second | `dl` works. |

The plain `heartbeat id=…` line (`fps=`, `jitterMs=`) is vsync-quantised under `dl`, so trust `presentedFps` and `presentedJitterMs` instead.

**Record the start time** in the Terminal you'll use for the log check. Keep that window open.
```
G1_START="$(date '+%Y-%m-%d %H:%M:%S')"; echo "$G1_START"
```
✅ verified on this Mac (read-only), 2026-11-28 (this date format works with `--start`)

### 3a. Preview in System Settings

Open the Screen Saver settings with PixelSaver selected and look at the thumbnail. ⚠️ UNVERIFIED — confirm during test

**What we know** (✅ real host logs, `.agents/evidence/goal1-host.log`, `research/goal1-results.md`): System Settings creates the thumbnail's view at **0×0 size** and never starts it, so it can't draw. It also creates a **full-size** instance (3440×1440) that it never starts. So the thumbnail may show nothing, or may show the square drawn by that full-size instance. Which one you get is the open question.

**Please report:** does the thumbnail show the square (and the label)? Yes or no is enough. A blank thumbnail isn't a Goal 1 failure; the full-screen run is what counts.

📄 from research (Q1): Tahoe may create two instances in preview, and may report "is this a preview?" wrongly. Both matched the logs.

Close System Settings before continuing. ⚠️ UNVERIFIED — confirm that this ends the preview.

### 3b. Full-screen start

**Preferred: a hot corner** (pushing the mouse into a screen corner triggers an action). 📄 from research (Q5: use a hot corner for full tests)
- **System Settings → Desktop & Dock → Hot Corners…** → set one corner to **Start Screen Saver**. ⚠️ UNVERIFIED path on macOS 27 — confirm during test
- With two displays, pick an outer corner that's easy to hit. ⚠️ UNVERIFIED — confirm during test

**Alternative:**
```
open -a /System/Library/CoreServices/ScreenSaverEngine.app
```
⚠️ UNVERIFIED on macOS 27 — confirm during test. 📄 from research (Q5). The app exists at that path: ✅ verified on this Mac (read-only), 2026-11-28.

The first run after installing may show a black screen briefly while macOS checks the bundle (📄 from research, Q5). Note how long it lasts.

Leave the saver running for **at least 30 seconds** without touching anything, then move the mouse. (If a lock screen appears, just unlock. Locking is tested in section 4.)

### 3c. Both displays

While it runs, check:
- Each display has a moving square. Neither stays black.
- Each display has its own label, with the same `<stamp>` and a **different** `<id8>`.
- The motion is smooth **from the very first second** on both, including the portrait display. The first host build stuttered on the ultrawide, and an `SKView` variant froze it for the first seconds, so watch the start closely.

### 3d. Log check (after stopping)

Save this run's log to a file:
```
/usr/bin/log show --start "$G1_START" --style compact --predicate 'subsystem == "com.example.pixelsaver"' > ~/Desktop/goal1.txt
```
✅ verified on this Mac (read-only), 2026-11-28 (same command, saved to a temporary file)

Then run each of these. The `\]` matters: without it, `init id=` also matches `deinit id=`.

All the `grep` patterns below are ✅ verified on this Mac (read-only), 2026-11-28, against real `harness` log lines. Their output from the real host is ⚠️ UNVERIFIED — confirm during test.

**Instances created:**
```
grep '\] init id=' ~/Desktop/goal1.txt
```
Look for `build=<your stamp>` on every line, and `host=` naming a legacyScreenSaver process. Lines with `frame={{0, 0}, {0, 0}}` are views created at zero size (e.g. the System Settings preview). They wait until they are started **and** at least 50 pt, then activate. To follow them:
```
grep -E '\] (tooSmall at init|deferred tooSmall|resize|activate on resize) id=' ~/Desktop/goal1.txt
```

**Instances that started drawing** (one per start per display):
```
grep '\] start id=.*active displayKey=' ~/Desktop/goal1.txt
```
The `start id=… renderPath=skrenderer pacing=dl` line also tells you which draw path ran.

**Frame-rate target:**
```
grep '\] fps target=' ~/Desktop/goal1.txt
```
For full-screen runs under the default `dl`, expect target **25** on the S34C65xU (`screenMax=100`) and **30** on the HP V24i (`screenMax=60`). ✅ verified in the host with build `20261128-145730` (`research/host-trials.md`). Preview lines can differ. A line with `screen=nil` can appear before the view is on a screen, so judge the later lines.

**Measured frame rate** (logged every 10 s while running):
```
grep ':render\] heartbeat id=' ~/Desktop/goal1.txt
```
Under `dl`, `fps=` should read about 25.0 (S34C65xU) and about 30.0 (HP V24i). ✅ host: 24.9–25.0 and 29.8–30.1. Record any value that differs noticeably from `target=`, **higher or lower**. For the honest numbers use the `heartbeat dl` lines (section 3-0).
```
grep 'heartbeat dl' ~/Desktop/goal1.txt
```

**Stopping:**
```
grep '\] teardown id=' ~/Desktop/goal1.txt
```
```
grep '\] super\.stopAnimation id=' ~/Desktop/goal1.txt
```
```
grep '\] deinit id=' ~/Desktop/goal1.txt
```
- **teardown** = the saver shut down its drawing and timer. `didWork=true` marks the real shutdown; later `didWork=false` lines for the same ID are normal. `trigger=` says why (for example `willstop`).
- **super.stopAnimation** = it also stopped macOS's built-in timer, which would otherwise keep the view in memory. It isn't logged when the trigger is `stopAnimation` itself.
- **deinit** = the view was actually freed from memory (like Java garbage collection, but immediate when the last reference goes). The real host may keep views alive. A missing `deinit` is **not** a Goal 1 failure; record it, because section 4 checks whether instances pile up.

### 3e. Pass / fail

- [ ] The installed stamp matches the on-screen stamp
- [ ] The System Settings thumbnail shows the square? yes / no (report either way)
- [ ] Full-screen start works. Method used: ______
- [ ] S34C65xU shows an animated square
- [ ] HP V24i shows an animated square
- [ ] The two displays show different `<id8>` values
- [ ] The log has `init` and `active displayKey=` lines for the full-screen run
- [ ] `fps target=` is 25 on S34C65xU and 30 on HP V24i
- [ ] Motion smooth from the first second on both displays (expected, ✅ matches host logs; your eyes decide): ______
- [ ] `heartbeat dl`: `presentedFps` about 25 / 30, `skippedNoSlot=0`, `noDrawable=0` (record): ______
- [ ] After stopping, each drawing instance has a `teardown … didWork=true` line
- [ ] Recorded: `super.stopAnimation` seen? ___ `deinit` seen? ___

**Goal 1 result:** PASS / FAIL. Notes:

**Stop here and send the result (and `~/Desktop/goal1.txt`) before Goal 2.**

---

## 4. Goal 2 test: lock round-trip

Target: saver starts when idle → move the mouse → macOS lock screen → unlock → desktop.

### 4a. Set "Require password: Immediately"

**GUI:** **System Settings → Lock Screen** → "Require password after screen saver begins or display is turned off" → **Immediately**. ⚠️ UNVERIFIED path and wording on macOS 27 — confirm during test. The location comes from the docs brief; `known-issues.md` doesn't give a GUI path. It may be greyed out on some Macs, reportedly with iPhone Mirroring (📄 from research, Q7).

**Check:**
```
sysadminctl -screenLock status
```
✅ verified on this Mac (read-only), 2026-11-28. It printed `screenLock delay is 60 seconds`, so write down **60 seconds** as your original value. The wording shown for "immediate" is ⚠️ UNVERIFIED.

**Terminal setter** (only if the GUI doesn't work):
```
sudo sysadminctl -screenLock immediate -password -
```
⚠️ UNVERIFIED — confirm during test. 📄 from research (Q7, which says the `-password -` form is untested). The option names appear in `sysadminctl -help` (✅ 2026-11-28). It needs an **admin password**: `sudo` asks for it, and `-password -` should then prompt for your account password instead of taking it on the command line.

If `-password -` doesn't prompt:
```
sudo sysadminctl -screenLock immediate -password '<pw>'
```
⚠️ UNVERIFIED — confirm during test. 📄 from research (Q7)

> **Warning:** the second form puts your password in shell history (`~/.zsh_history`) and, while it runs, in the process list. **Never paste it into a log file, `cycles.txt`, a chat or an AI agent pane.** Remove it from history afterwards.

To restore the old value after testing, use the GUI, or the setter with `60` in place of `immediate`. ⚠️ UNVERIFIED — confirm during test

**Idle settings** (for the idle-start cycle):
- Your idle time is 600 s. To test faster, set "Start Screen Saver when inactive" to 1 minute. ⚠️ UNVERIFIED location (Lock Screen settings) — confirm during test
- Make "Turn display off when inactive" **longer** than that, or the display may sleep first. ⚠️ UNVERIFIED — confirm during test

### 4b. One round-trip

```
G2_ONE="$(date '+%Y-%m-%d %H:%M:%S')"
```
✅ verified on this Mac (read-only), 2026-11-28

1. Save your work.
2. **Don't touch anything** until the saver starts by itself (idle start).
3. Wait about 30 s, then move the mouse.
4. The native macOS lock screen should appear.
5. Unlock with your password or Touch ID. ⚠️ UNVERIFIED — confirm Touch ID is offered on your setup
6. You should be back at your desktop.

**Wait at the lock screen (V1's precaution).** On **at least one** cycle, don't unlock at once: leave the lock screen showing for **30–60 s**, then unlock. Afterwards look for a view that was taken off the window and put back without being started:
```
/usr/bin/log show --start "$G2_ONE" --style compact --predicate 'subsystem == "com.example.pixelsaver"' | grep -E 'trigger=windowNil|window=attached|\] start id='
```
Bad sign: `teardown … trigger=windowNil` followed by `notif viewDidMoveToWindow … window=attached` for the same `id=` and **no** later `start id=` (the screen would stay black after the lock). Report it exactly; the plan is to add "reactivate on re-attach" if it appears. ⚠️ UNVERIFIED in a real lock. (The command pattern matches real host lines for `windowNil`: ✅ `.agents/evidence/goal1-host.log`.)

Watch for:
- A black screen at any step (note **which step** and which display)
- Freezes, or a beachball cursor
- How long the lock screen takes to appear: ______ s
- Either display stuck on the saver or black
- Whether the saver keeps animating, or goes black, while it's already locked
- Whether the saver restarts if you leave the lock screen idle

Afterwards:
```
/usr/bin/log show --start "$G2_ONE" --style compact --predicate 'subsystem == "com.example.pixelsaver"' | grep -E 'screenIs|willstop|didstop|\] teardown id='
```
✅ command and `willstop`/`teardown` matches verified on this Mac (read-only), 2026-11-28. Which lock notifications appear in a real run is ⚠️ UNVERIFIED. (`com.apple.screenIsLocked` is only logged; it deliberately doesn't stop the saver.)

### 4c and 4d. 10-cycle reliability test with memory and CPU

#### Set up first

1. **Quit System Settings** (preview instances would inflate the counts). Keep it closed until the end.
2. In **one Terminal window** that stays open, paste this whole block. It defines three helper commands (like small Python functions): `psnap`, `snap` and `summary`.

```
psnap() {
  local pids=$(pgrep -d, -f legacyScreenSaver)
  if [ -n "$pids" ]; then ps -o pid,%cpu,rss,etime,command -p "$pids"; else echo "legacyScreenSaver not running"; fi
}
snap() {
  { echo "===== SNAPSHOT $1  $(date '+%Y-%m-%d %H:%M:%S')"
    pgrep -lf legacyScreenSaver
    psnap
    for p in $(pgrep -f legacyScreenSaver); do footprint $p; done
  } 2>&1 | tee -a ~/Desktop/cycles.txt
}
summary() {
  echo "init=$(grep -c '\] init id=' $1) tooSmall=$(grep -c '\] tooSmall at init id=' $1) activations=$(grep -c '\] start id=.*active displayKey=' $1) realTeardowns=$(grep -c 'teardown id=.*didWork=true' $1) lameduckUnique=$(grep -o '\] lameduck id=[0-9A-F]*' $1 | sort -u | wc -l | tr -d ' ') superStop=$(grep -c '\] super\.stopAnimation id=' $1) deinit=$(grep -c '\] deinit id=' $1)"
  echo "-- log lines per process[pid]"
  grep -o ' [A-Za-z][^ ]*\[[0-9]*:[0-9a-f]*\] \[com\.example' $1 | sed -E 's/^ //; s/:[0-9a-f]+\].*/]/' | sort | uniq -c
  echo "-- init per pid"
  grep '\] init id=' $1 | grep -o 'pid=[0-9]*' | sort | uniq -c
  echo "-- deinit per pid"
  grep '\] deinit id=' $1 | sed -E 's/.*\[([0-9]+):[0-9a-f]+\] \[com.*/pid=\1/' | sort | uniq -c
}
```
✅ verified on this Mac (read-only), 2026-11-28: `summary` on real `harness` logs; `psnap` and `snap` with no host running (`snap` wrote to a temporary file). With a host running they're ⚠️ UNVERIFIED.

What's inside:
- `pgrep -lf legacyScreenSaver` lists host process IDs (PIDs). ✅ verified (ran; no host was running), 2026-11-28
- `ps -o pid,%cpu,rss,etime,command` shows CPU %, memory (`rss`, in KB) and running time. ✅ verified on another process, 2026-11-28
- `footprint <pid>` gives a more detailed memory total. `/usr/bin/footprint` exists and works on your own shell (✅ 2026-11-28). On `legacyScreenSaver` it's ⚠️ UNVERIFIED and may be refused. If so, try `sudo footprint <pid>` (⚠️ UNVERIFIED, needs admin password), or just use `rss`.

3. Record the start time, add a header, and take the "before" snapshot (date format ✅ verified 2026-11-28; writing to `cycles.txt` with a host running is ⚠️ UNVERIFIED — confirm during test):
```
G2_START="$(date '+%Y-%m-%d %H:%M:%S')"
echo "######## 10-cycle test start $G2_START" >> ~/Desktop/cycles.txt
snap before-cycle-1
```

4. Start a **background sampler**. This is needed for the CPU check: you can't type while the saver covers the screen, and snapshots taken after unlocking show an idle host. It records every 10 s, even while the saver runs. (It stops if the Mac sleeps or you close this window.)
```
( while true; do echo "--- sample $(date '+%Y-%m-%d %H:%M:%S')"; psnap; sleep 10; done ) >> ~/Desktop/cycles.txt 2>&1 &
SAMPLER=$!
```
⚠️ UNVERIFIED — confirm during test (the loop wasn't run). Check after 30 s with `tail ~/Desktop/cycles.txt` (⚠️ UNVERIFIED — confirm during test).

The `snap …` commands below, including `snap failure`, are ⚠️ UNVERIFIED with a host running — confirm during test.

#### Run the 10 cycles

Each cycle: start the saver → leave it **at least 30 s** → move the mouse → lock screen → unlock → desktop → wait about 10 s. Use the idle start for cycle 1 and at least one later cycle, and the hot corner for the rest. Fill in the table as you go.

| Cycle | Start method | Black screen? | Freeze? | Both displays OK? | Notes |
|---|---|---|---|---|---|
| 1 | idle | | | | |
| 2 | | | | | |
| 3 | | | | | |
| 4 | | | | | |
| 5 | | | | | |
| 6 | | | | | |
| 7 | | | | | |
| 8 | | | | | |
| 9 | | | | | |
| 10 | | | | | |

After cycle 5:
```
snap after-cycle-5
```

After cycle 10:
```
snap after-cycle-10
kill $SAMPLER
```
(`kill` stops only your sampler.) ⚠️ UNVERIFIED — confirm during test

If a cycle fails, still record it. Run `snap failure`, recover using section 2, and note whether you killed the host or rebooted (that resets the counts).

#### Activity Monitor alternative

All ⚠️ UNVERIFIED — confirm during test:
1. Open **Activity Monitor**, then choose **View → All Processes**.
2. Search for `legacyScreenSaver`.
3. **Memory** tab: note each process's PID and Memory before cycle 1, after cycle 5 and after cycle 10.
4. **CPU** tab: note % CPU. The value that matters is from **while the saver runs**, so use the sampler for that.

#### Count instances from the logs

```
/usr/bin/log show --start "$G2_START" --style compact --predicate 'subsystem == "com.example.pixelsaver"' > ~/Desktop/cycles-log.txt
{ echo "===== LOG SUMMARY since $G2_START"; summary ~/Desktop/cycles-log.txt; } | tee -a ~/Desktop/cycles.txt
echo "===== FULL LOG" >> ~/Desktop/cycles.txt
cat ~/Desktop/cycles-log.txt >> ~/Desktop/cycles.txt
```
✅ `log show --start`, the redirect and `summary` verified on this Mac (read-only), 2026-11-28, using temporary files

If that Terminal window was closed, set `G2_START='yyyy-mm-dd hh:mm:ss'` (local time) by hand and paste the helper block again.

How to read it:
- **Check the process list.** Real results come from `legacyScreenSaver…` processes. Ignore the run, or note it, if `harness` appears.
- Compare `init` and `deinit` **for each pid**. `init − deinit` is only a rough count of views still in memory. When a host process is killed or exits, its views vanish without a `deinit` line, so totals across pids overcount.
- `lameduckUnique` counts instances permanently switched off because a newer one took over their display. A lame duck can still be in memory, so **don't subtract it from `init − deinit`**.
- The `live=` value on the latest `heartbeat` line for a pid is the saver's own count of views in memory:
  ```
  grep ':lifecycle\] heartbeat id=' ~/Desktop/cycles-log.txt | tail
  ```
  ✅ pattern verified on `harness` logs, 2026-11-28. `active=` is the number currently drawing; with two displays, expect no more than 2.

**Save `~/Desktop/cycles.txt`** and send it with the filled-in table. The orchestrator's **V2 agent** will analyse it. Check first that it contains no password.

### 4e. Pass / fail

- [ ] "Require password: Immediately" set and checked
- [ ] The saver starts by itself when idle
- [ ] Mouse movement shows the native lock screen
- [ ] Unlock returns to the desktop
- [ ] 10/10 cycles with no black screen
- [ ] 10/10 cycles with no freeze
- [ ] Both displays OK in all 10 cycles
- [ ] Memory has no steady growth (before / after 5 / after 10): ____ / ____ / ____
- [ ] `active=` doesn't keep rising; `live=` recorded: ______
- [ ] CPU while running is ≤5% (PRD target; note whether it's per process or the total, and the values: ______). `ps` `%cpu` is a recent average and 100% means one core, so ignore the first sample after a start.
- [ ] `cycles.txt` saved
- [ ] Settings restored (require-password delay, idle time, hot corner, saver choice), or intentionally left

**Goal 2 result:** PASS / FAIL. Notes:

**Stop here and send the result before Goal 3.**

---

## 5. Goal 3 test: shared JSON

Target: a normal (not sandboxed) app writes a small JSON file, and the sandboxed saver reads it and shows the text. We also learn **which path** the saver host can read.

**The three candidate paths** (the app writes to all three, the saver tries all three):

| Id | Path |
|---|---|
| `appSupport` | `~/Library/Application Support/PixelSaver/state.json` |
| `homeDot` | `~/.pixelsaver/state.json` |
| `usersShared` | `/Users/Shared/PixelSaver/state-501.json` (501 is your user id) |

Evidence so far: the app writes all three ✅ (B3, below); the saver reads all three **outside** the host ✅ (B2-goal3 harness); the host can read `~/.pixelsaver/` ✅ (it read `~/.pixelsaver/pacing`, `research/host-trials.md`). Whether the host can read `appSupport` and `usersShared` is the open question, and this test answers it. ⚠️ UNVERIFIED in the host.

Needs the build from section 1 with stamp `20261128-160626` or later (the one that has the second label).

### 5a. Write the shared state

**With the app** (✅ built; the window layout is from the code, button clicks ⚠️ UNVERIFIED, B3 didn't click them):
1. ```
   open build/Build/Products/Debug/PixelSaverApp.app
   ```
   (If it isn't there, run `scripts/install.sh --app`.)
2. Type a message in the text box (default `hello`).
3. Click **Write shared state**.
4. You should see **3 rows with ✅**, one per id, each with its path. A ❌ row shows the error. **Reveal** opens the file in Finder.

**Or with the command line** (✅ verified by B3, `.agents/done/B3-goal3`; no window opens):
```
build/Build/Products/Debug/PixelSaverApp.app/Contents/MacOS/PixelSaverApp --write "hello"
```
Expected output (and exit code 0):
```
WRITE appSupport /Users/<you>/Library/Application Support/PixelSaver/state.json OK
WRITE homeDot /Users/<you>/.pixelsaver/state.json OK
WRITE usersShared /Users/Shared/PixelSaver/state-501.json OK
```
Check one file (✅ B3 verified the format): `cat ~/.pixelsaver/state.json` shows `message`, `schemaVersion`, `updatedAt` (UTC, ends in `Z`) and `writer`.

### 5b. Start the saver and read the second label

Start the saver as in section 3b. ⚠️ UNVERIFIED in the host: on **both displays**, a second label (the bottom line, under the build label, bottom-left) should read:
```
shared: "<message>" · HH:mm:ss · via <cid>
```
- `<message>` is what you typed. `HH:mm:ss` is the file's `updatedAt` in **your local time** (✅ harness), not now.
- `<cid>` is the first candidate that worked: `appSupport` if it can be read, else `homeDot`, else `usersShared`.
- `shared: none (see log)` means **no** candidate could be read or decoded. Go to 5c.

### 5c. Log check

```
/usr/bin/log show --last 10m --style compact --predicate 'subsystem == "com.example.pixelsaver" AND category == "shared"'
```
✅ the predicate and the format are verified on harness output (`.agents/done/B2-goal3`). Lines from the real host have `legacyScreenSaver` in the process column and `host=com.apple.ScreenSaver.Engine.legacyScreenSaver`. Expect one set per display; `inst=` tells them apart.

**Per candidate:**
```
shared read id=<cid> path=<path> readable=<true|false> errno=<n> decoded=<true|false> message="…" updatedAt=… err=… kind=… inst=…
```
| Field | Reading |
|---|---|
| `readable=true errno=0 decoded=true` | The saver host can read and parse this path. |
| `readable=false errno=1` | The sandbox refused this path (EPERM). The path can't be used. |
| `readable=false errno=2` | The file isn't there. Run 5a again. |
| `readable=false errno=13` | Plain file permissions. |
| `readable=true decoded=false` | Readable, but the JSON is broken (see `err=`). |

**Summary:**
```
shared summary first=<cid|none> okIds=<ids|none> host=<host id> source=realHome inst=…
```
- `okIds=` is **the exact list of paths the sandboxed host can read.** Write it down. It goes into `FINDINGS.md`.
- `first=` is the one shown on screen (priority: `appSupport`, `homeDot`, `usersShared`).
- `source=realHome` is right. `source=env` should never appear in the host.

Also check the label text was applied (✅ line format from the harness):
```
/usr/bin/log show --last 10m --style compact --predicate 'subsystem == "com.example.pixelsaver" AND category == "shared"' | grep 'shared label'
```
`shared label id=… set="shared: …" labelNode=present inScene=true … hidden=false alpha=1.0` is a healthy line. `shared label check` repeats about 10 s after the start.

**Expected, from reasoning** (📄 `research/sandbox-facts.md`, ⚠️ UNVERIFIED): `homeDot` readable. `appSupport` and `usersShared` are open questions: `errno=1` on either would be informative, not a bug.

### 5d. A live update

The saver re-reads the files every 5 seconds while it runs. But a running saver covers the screen, so you can't type into the app. Use one of these:
- **Easiest:** write a new message first (5a with `"second message"`), then start the saver again and check the label shows it.
- **Truly live:** from another machine or another login session, SSH into this Mac and run the `--write "second message"` command. ⚠️ UNVERIFIED: I didn't test SSH here, and you may not have Remote Login on. Within about 5 s you should see 3 new `shared read … message="second message"` lines, a `shared summary`, and a `shared label … set=…` line. The harness showed this at 0.5 s after the write ✅ (out of host).

Afterwards, put the message back to something you like with `--write`.

### 5e. Pass / fail

- [ ] App wrote the state: 3 ✅ rows or 3 `WRITE … OK` lines (✅ already verified by B3; recheck on your machine)
- [ ] Second label appears on **both** displays with your message
- [ ] The log has `shared read` lines for all 3 ids from `legacyScreenSaver`, with `source=realHome`
- [ ] `okIds=` recorded: ______ (⚠️ UNVERIFIED in the host: this is the result)
- [ ] `homeDot` shows `readable=true errno=0 decoded=true` (✅ expected: the host already read a file in `~/.pixelsaver/`)
- [ ] `appSupport`: ______  `usersShared`: ______ (readable / `errno=`)
- [ ] The label's `via <cid>` matches `first=` in the summary
- [ ] A new message written before a start shows up in the next run
- [ ] (optional) A message written while the saver runs shows up within about 5 s

**Goal 3 result:** PASS (at least one candidate readable and shown) / FAIL. Notes:

**Send the `shared` log lines and the `okIds=` value.** They decide the final path in `FINDINGS.md`.
