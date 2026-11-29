# FINDINGS.md: M0 spike

Drafted by D1 and saved by ORCH on 2026-11-29 while the user slept. The installed build is `20261128-161333`. That's the first build of the final round (fix 5 + the Goal 3 reader) to reach the host, so the round-4 host results below still need re-confirming on it.

**Evidence labels.**
- **VERIFIED (host)**: seen in a real `legacyScreenSaver` log.
- **VERIFIED (harness)**: seen in B2's developer test program, outside the real host. It proves the code, not the host.
- **RESEARCH**: web sources or reading Apple's files, not tested here.
- **PENDING / UNVERIFIED**: needs the user.

File names are relative to the project folder. "Marker" means a file in `.agents/done/`.

## 1. Environment

| Item | Value | Source |
|---|---|---|
| macOS | 27.2.1 (26B131), Apple silicon (arm64) | `research/sandbox-facts.md` §1 (`sw_vers`). The user calls it "Tahoe / macOS 26"; the machine says 27.2.1. |
| Xcode | 27.2 (27B52) | `.agents/done/B1` |
| Displays | S34C65xU 3440×1440 at 100 Hz (main); HP V24i 1080×1920 at 60 Hz (rotated, portrait) | `TESTING.md` §0 (`system_profiler`); host logs show `displayKey=2:3440x1440` and `3:1080x1920` |
| Saver installed before this spike | FlipClock_Classic, idle time 600 s | `TESTING.md` §0 |

**Build blocker (VERIFIED, B1).** Every `xcodebuild` command failed at first (`IDESimulatorFoundation` "Symbol not found", from a leftover Xcode 26.2 `DVTDownloads.framework`; `xcodebuild -checkFirstLaunchStatus` exited 69). The user ran `sudo xcodebuild -runFirstLaunch` and builds then worked.

## 2. Architecture as built

- **Two targets** (`project.yml`, Contract §1): `PixelSaver.saver` and `PixelSaverApp.app` (SwiftUI, **not sandboxed**, no entitlements).
- **XcodeGen** generates the Xcode project from `project.yml` (`scripts/install.sh` runs it). `PixelSaver.xcodeproj/` and `build/` are generated and git-ignored.
- **Ad-hoc signing** (`codesign --sign -`), arm64 only, deployment target macOS 14.0. `scripts/install.sh` builds, writes the UTC build stamp into the saver's Info.plist, re-signs, copies to `~/Library/Screen Savers`, clears quarantine and restarts `legacyScreenSaver`.
- **The host loads ad-hoc plug-ins.** VERIFIED (host): the ad-hoc build ran inside `legacyScreenSaver` (`research/goal1-results.md`). Likely reason: the host has the entitlement `cs.disable-library-validation` (`research/sandbox-facts.md` §2, RESEARCH). Developer ID is still needed for distribution.
- **Saver code** (`Saver/`): `PixelSaverView` (the `ScreenSaverView` subclass), `MetalSceneView` (our display link plus `SKRenderer`), `BounceScene` (the SpriteKit scene), `Pacing`, `SharedReader`, `InstanceRegistry`, `NotifTrace`, `Log`.
- **Logs:** subsystem `com.example.pixelsaver`; categories `lifecycle`, `render`, `shared`, `app`. Use `/usr/bin/log`.

## 3. What worked, per goal

| Goal | Status | Evidence |
|---|---|---|
| 1. Render | **PASSED**: host logs plus the user ("Saver is now smooth on both monitors", 2026-11-29) | below |
| 2. Lock round-trip | **PASSED** on 3 clean cycles (user-accepted, 2026-11-29). The 10-cycle test and memory/CPU sampling were **not run**. | below |
| 3. Shared data | **PASSED in the host** (logs; the label was logged as drawn on both displays) | below |

### Goal 1: render
- A bare `.saver` renders the bouncing square in `legacyScreenSaver` on both displays. User report: "The screen saver works, saw the square and in full screen" (`research/goal1-results.md`).
- **The stutter story.**
  1. First host build (`20261128-124542`, `SKView`, "25 on 100 Hz, 30 on 60 Hz"): HP display 30.0 fps, but the **ultrawide measured 16.9–21.1 fps against a target of 25**, and the user saw it as not smooth (`research/goal1-results.md`, `.agents/evidence/goal1-host.log`).
  2. B2 reproduced it outside the host: two `SKView`s on different refresh rates in one process drag the 100 Hz one to 14.7–19.9 fps with 38–86 ms jitter. One display alone is fine (`research/fps-experiment.md`).
  3. A shared-rate variant (`v6`, 20 fps on both) was smooth in the harness but **froze the ultrawide in the host**: 0.5 fps, 1.1 s stalls, 0.0 fps. The user saw it frozen for about 15 s, then animating (`.agents/evidence/goal1b-host.log`, `research/host-trials.md`).
  4. **The fix, `dl`:** one `NSView.displayLink` per view drives `SKRenderer` into a `CAMetalLayer`, one frame every N-th tick. In the host (build `20261128-145730`): **25.0 fps on the 100 Hz display and 30.0 on the 60 Hz one, both in one process, no start freeze**, presented jitter 0–5.3 ms, no drawable stalls, 0–1 dropped frames per 10 s (`research/host-trials.md`, `.agents/evidence/trials/trial-dl.log`).
  5. **Final build `20261128-161333` in the host (2026-11-29 09:28, `.agents/evidence/goal3-host.log`):**
     - ultrawide: 24.9 fps, jitter 0.00 ms, `skippedNoSlot=0`, `noDrawable=0`;
     - HP: 28.1 fps against 30, presented p95 66.7 ms, `skippedNoSlot=19` in 10 s. With one frame in flight it sometimes waits a tick.
     - **The user confirmed it looks smooth on both monitors.** The default stays `dl`. `dl` uses 1 frame in flight; `dl2` uses 2 and is the switch to try if the HP ever looks uneven.
     - There was no freeze at start. `willstop` → `super.stopAnimation` → window nil → `deinit` ran for both views.
  6. **20-minute soak (2026-11-29 09:49–10:09, `.agents/evidence/retina-host.log`):** steady 28–30 fps on the HP and 24.9–25.0 on the ultrawide for all 20 minutes, with `noDrawable=0` throughout. It ended through `window=nil` with no `willstop` (most likely the displays switching), and still tore down cleanly: `super.stopAnimation`, then `deinit` for both views.
  7. **Retina: VERIFIED (host, 2026-11-29 10:53, `.agents/evidence/retina-host.log`).** This was the built-in Liquid Retina XDR display, 120 Hz ProMotion. The view is 1512×982 points, drawn at `drawableSize={3024, 1964}` (full 2×), with `screenMax=120 gateN=4 target=30`. The run was short and clean (`willstop` → `deinit`). The user reported "the functionality seems great".
- Frame rate stays at or below the 30 fps cap in CLAUDE.md.

### Goal 2: lock round-trip
- **PASSED: 3 real lock round-trips** with "Require password: Immediately" (set in System Settings at 09:35:21; `loginwindow` logged `setScreenLockDefaultDelay to: 0`). The user reported no black screens or freezes. Evidence: `.agents/evidence/goal2-host.log` (saver) and `.agents/evidence/goal2-loginwindow.log`.

| Cycle | Start | Lock started | Mouse (`screenSaverStopNow`) | Unlocked (`handleUnlockResult … = NO`) | Saver `willstop` | Views init / deinit |
|---|---|---|---|---|---|---|
| 1 | `open -a` | 09:35:41.439 | 09:35:42.161 | 09:35:48.745 | 09:35:48.745 | 2 / 2 |
| 2 | `open -a` | 09:36:08.869 | 09:36:36.941 | 09:36:43.735 | 09:36:43.735 | 2 / 2 |
| 3 | hot corner | 09:39:14.618 | 09:39:16.452 | 09:39:19.789 | 09:39:19.789 | 2 / 2 |

- On each cycle, `loginwindow` logged `Keybag is locked, setting promptForPassword = YES`, so the password prompt was real.
- Each start activated exactly 2 views (one per display) and freed both (`super.stopAnimation`, then `deinit`). There were no stale instances, no lame-duck, and no `windowNil` → re-attach without `start` (the watch item did not occur).
- Cycle 2 rendered at 30.0 / 25.0 fps the whole time, including behind the password prompt.
- **Not done:** the 10-cycle run, the idle-timer start (all three were manual or hot corner), a 30–60 s wait at the lock screen, and the memory/CPU sampling. These were consciously skipped by the user for the spike.

### Goal 3: shared data
- **App writes: VERIFIED.** `PixelSaverApp --write "hello from B3"` wrote the same JSON to all three candidate paths (`WRITE … OK` ×3, exit 0). Files are `-rw-r--r--` (`.agents/done/B3-goal3`).
- **Saver reader: VERIFIED (harness).** It read all three paths, showed `shared: "hello from B3" · … · via appSupport`, picked up a rewrite at the next poll, and survived a missing file, broken JSON and a FIFO without hanging. Both render paths were checked, and `dl` by pixel readback (`.agents/done/B2-goal3`).
- **Host read: VERIFIED (2026-11-29 09:28:31, `legacyScreenSaver` pid 4325, `.agents/evidence/goal3-host.log`).** Both views logged `readable=true errno=0 decoded=true message="hello from B3"` for **all three** candidates, then `shared summary first=appSupport okIds=appSupport,homeDot,usersShared host=com.apple.ScreenSaver.Engine.legacyScreenSaver`.
- **Label in the host: VERIFIED by log.** `shared label … renderPath=skrenderer set="shared: "hello from B3" · 02:03:05 · via appSupport" inScene=true hidden=false alpha=1.0` on both views, re-checked 10 s later. The time is local (AEST), and `updatedAt` is 16:03:05Z.

## 4. Shared-folder path

| Id | Path | Evidence so far |
|---|---|---|
| `appSupport` | `~/Library/Application Support/PixelSaver/state.json` | App write VERIFIED. **Host read VERIFIED** (macOS 27.2.1). The `~/Library` deny rule R2 inferred does not apply to this folder. Apple DTS suggested this location (forum thread 839190). |
| `homeDot` | `~/.pixelsaver/state.json` | App write VERIFIED. **Host read VERIFIED.** |
| `usersShared` | `/Users/Shared/PixelSaver/state-<uid>.json` | App write VERIFIED. **Host read VERIFIED.** RESEARCH: a forum user reported `/Users/Shared/…` working on a macOS 27 beta (thread 839190). Other users can see it. |

**Not usable:** the host's own container `~/Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver/Data/…`.
- Even your own shell gets `Operation not permitted` (VERIFIED, `research/sandbox-facts.md` §3).
- A forum report says macOS 27 blocks container apps from that folder, even with sudo (`research/known-issues.md` Q4; RESEARCH).

**Confirmed shared path:** **`~/Library/Application Support/PixelSaver/`**, where the app writes `state.json` (later `settings.json`, `ambient-state.json` and scene packs).
- It is the conventional macOS location, a non-sandboxed app can write there, and the sandboxed `legacyScreenSaver` host reads it on macOS 27.2.1. The host's `absolute-path.read-only ["/"]` entitlement grants read access to the whole disk.
- The saver must build the path from the **real** home (`getpwuid(getuid())`), **not** `NSHomeDirectory()`, which inside the host points into the host's container.
- `~/.pixelsaver/` also works and is the fallback. Keep reading the candidates in order so a future macOS change shows up in the log as a changed `okIds=`.
- `/Users/Shared` works too, but other users can read it, so it is not recommended.
- **Not tested:** the x86-64 host (`…legacyScreenSaver.x86-64`), macOS 14 and 15.

## 5. Framework bugs and behaviours found

"A2" etc. are amendment numbers in `Shared/Contract.md`.

| # | Finding | Evidence | Workaround |
|---|---|---|---|
| 1 | **Instances are never released unless `super.stopAnimation()` runs.** The base class's timer keeps each view alive. | VERIFIED (harness, B2-goal1). VERIFIED (host): after a dismiss, both views logged `super.stopAnimation` then `deinit` (`goal1-host.log`). | A2: teardown calls `super.stopAnimation()`. |
| 2 | **A new view per start, one per display.** The host does not reuse views. | VERIFIED (host): 2 instances 2 ms apart in one process per full-screen start; System Settings made more (`research/goal1-results.md`). | Registry plus per-display, time-ordered lame-duck (A3, A7, A8). |
| 3 | **`com.apple.screensaver.willstop` IS delivered on 27.2.1**, although the string isn't found in system files. | VERIFIED (host), `goal1-host.log`; `research/api-facts.md` §6 could not find it. | Observe it by name (never `name: nil`). Also stop on `stopAnimation` and `window == nil`. |
| 4 | **Stop order:** `willstop`, `didstop`, `screenIsUnlocked` (object = user id), window goes nil, `deinit`. The host process then exits by itself. | VERIFIED (host), `research/goal1-results.md`. | None needed. |
| 5 | **`com.apple.screenIsLocked` arrives at saver start** (about 150 ms after `didstart`), even with a 60 s password delay. | VERIFIED (host): `.agents/evidence/goal1b-host.log` (00:23:32.122, 00:23:51.749). | A4: `screenIsLocked` is log-only. Tearing down on it would blank the saver. |
| 6 | **The System Settings preview view is 0×0 and never started.** System Settings starts a full-size instance briefly instead. | VERIFIED (host): `goal1-host.log`, `goal1b-host.log`. Whether the thumbnail shows the square: PENDING. | A10: lazy "too small" check. Don't trust `isPreview`. |
| 7 | **Mixed-refresh multi-display `SKView` stutter or freeze** on the 100 Hz ultrawide when sharing a process with a 60 Hz view. | VERIFIED (host) for `v0` and `v6`; `research/fps-experiment.md` (harness). | A12: `SKRenderer` plus own display link (`dl`): 25.0 / 30.0 fps in the host. |
| 8 | **`SKView.isAsynchronous = false` is ignored**, and **a paused `SKView` can't be stepped.** | VERIFIED (harness): `research/fps-experiment.md`; B2-goal1-fix4. | Not used; `dl` has no `SKView`. |
| 9 | **`occlusionState` reads "not visible" in the host even while rendering**, on both displays. | VERIFIED (host): `occlusionVisible=false occlusionRaw=8192` (`research/host-trials.md`). | Don't use occlusion to decide whether to draw. The lock-shield explanation of the `SKView` freeze is unproven. |
| 10 | **Distributed notifications aren't delivered to an observer registered after the post.** | VERIFIED (harness): B2-goal1-fix2. | A7: in-process ordering comes from the registry. |
| 11 | **Killing saver processes while a saver runs leaves macOS thinking one is still running:** `SACScreenSaverIsRunning: isRunning = 1` / `Screen Saver Already Running; Exiting.`. New starts exit at once, and the session locks. | VERIFIED (host): `research/host-trials.md`. | A14, `TESTING.md` §2: `killall legacyScreenSaver` only when no saver shows. **It cleared without a restart** (boot time 19 Nov, saver started normally 29 Nov 09:28, after the user came back and unlocked). |
| 12 | **`caffeinate -u` does not dismiss the saver.** | VERIFIED (host): `research/host-trials.md`. | No programmatic dismiss found; use the mouse. |
| 13 | **zsh has a `log` builtin.** | Seen during this spike. | Type `/usr/bin/log`. |
| 14 | **`Logger.info` lines aren't shown by `log show` by default.** | VERIFIED: `.agents/done/B3-goal3`. | `log show --info` for the app. The saver logs at `notice`. |
| 15 | **With "Require password: Immediately", `willstop` arrives at successful unlock, not on the mouse move.** The saver keeps running and rendering behind the password prompt. | VERIFIED (host): cycle 2, mouse at 09:36:36.9, heartbeat at 09:36:39 at 30.0 / 25.0 fps, unlock and `willstop` at 09:36:43.7 (`goal2-*.log`). | None needed. Budget for the saver running while the lock UI shows: keep CPU low, and don't treat the mouse move as the end. |
| 16 | **`com.apple.screenIsUnlocked` follows `willstop` by about 30 ms.** It marks the saver ending, and also fires without a password (finding 4). | VERIFIED (host), `goal2-host.log`, `goal1-host.log`. | Don't use it as proof that the user authenticated. |
| 17 | **Changing the password delay in System Settings takes effect immediately**, without logging out. | VERIFIED (host): `setScreenLockDefaultDelay to: 0` at 09:35:21, real lock at 09:35:41 (`goal2-loginwindow.log`). | None needed. |

Other findings:
- **XIB/storyboard crash with the Xcode 26+ SDK** (RESEARCH, one forum source). The project has no XIBs.
- **Open-source savers `exit(0)` on `willstop`.** We kept the flag `PIXELSAVER_EXIT_ON_WILLSTOP` off. Turn it on only if the Goal 2 cycle test shows instances or memory piling up.

## 6. Open items and decisions for the user

1. **A12 approved** (2026-11-29). CLAUDE.md now describes the `SKRenderer` path. Rollback without rebuilding: `printf 'v0\n' > ~/.pixelsaver/pacing`.
2. **Next checks, most important first:**
   - **CPU of `dl` in the host.** The harness showed about 4% of one core per 60 Hz view and about 6.5% for two views. The PRD target is 5%. Measure with `TESTING.md` §4. This matters more given finding 15.
   - **The full 10-cycle test** with memory sampling, an idle-timer start, and a 30–60 s wait at the lock screen.
3. **Password delay is now "immediate"**; your original was 60 s. Restore it in System Settings → Lock Screen if you want.
4. **Trim the experiment leftovers** after the spike: the `v6`/`v30` pacing variants and the pacing-file switch. Keep `dl` (maybe `dl2`) plus the `v0` fallback for Macs without Metal.
5. **`dl` versus `dl2`.** The HP showed `skippedNoSlot=19` per 10 s (28.1 of 30 fps), but the user saw it as smooth. Keep `dl`. Try `dl2` only if unevenness shows up later (`TESTING.md` §3-0).
6. **Not tested:** the x86-64 host (arm64-only build); macOS 14 and 15 (deployment target 14.0).
7. **V1 review items still open:**
   - a refresh-rate change while running isn't observed;
   - preview-pair ordering by creation sequence;
   - the per-candidate shared log lines are printed only on change, and the "none" label wording differs from Contract §3 (accepted deviations).
8. **Watch item** (didn't occur in the 3 lock cycles): if a lock run logs `teardown … trigger=windowNil` then `window=attached` with no new `start`, add "reactivate on re-attach".
9. **Distribution** (after the spike): Developer ID signing and notarisation are still to do.

_Note: the raw logs in `.agents/evidence/` stay local only (git-ignored). The key lines are quoted in this file._
