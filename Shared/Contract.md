# Shared Contract — M0 spike

**Owner: ORCH.** Builders (B1/B2/B3) code against this file and must not change it. If something here is wrong or impossible, stop and report back instead of improvising.
Sources: `research/api-facts.md` (R1), `research/sandbox-facts.md` (R2), `research/known-issues.md` (R3).

## 1. Identifiers
| Thing | Value |
|---|---|
| Saver target / product | `PixelSaver` → `PixelSaver.saver` |
| Saver bundle id | `com.example.pixelsaver` |
| Saver principal class | `PixelSaverView` (set `NSPrincipalClass` to `$(PRODUCT_MODULE_NAME).PixelSaverView`; verify with `plutil -p`) |
| App target / product | `PixelSaverApp` → `PixelSaverApp.app` |
| App bundle id | `com.example.pixelsaver.app` |
| Deployment target | macOS 14.0 (both targets) |
| Architectures (spike) | `arm64` only. x86-64 host is out of scope; note as untested in FINDINGS.md |
| Signing (spike) | Ad-hoc: `CODE_SIGN_IDENTITY = "-"`, no team, **no entitlements**, app **not sandboxed**, hardened runtime off |
| Log subsystem | `com.example.pixelsaver`; categories `lifecycle`, `render`, `shared` (saver) and `app` (container app) |
| Build stamp | `PixelSaverBuildStamp` string key in the saver's Info.plist, set by `scripts/install.sh` to UTC `yyyyMMdd-HHmmss` |

No XIBs, storyboards or nibs anywhere (Xcode 26+ SDK unarchive crash, known-issues Q1). No WKWebView. No networking in the saver.

## 2. Shared JSON file
Name: `state.json` (or `state-<uid>.json` in `/Users/Shared`, see §3).

```json
{
  "schemaVersion": 1,
  "message": "hello",
  "updatedAt": "2026-11-28T10:15:00Z",
  "writer": "PixelSaverApp 0.1"
}
```
- Swift model (`Shared/SharedState.swift`, compiled into **both** targets, written by ORCH):
  `struct SharedState: Codable, Equatable { var schemaVersion: Int; var message: String; var updatedAt: Date; var writer: String }`
- Encoding: `JSONEncoder` with `.dateEncodingStrategy = .iso8601`, `.outputFormatting = [.prettyPrinted, .sortedKeys]`. Decoding: `JSONDecoder` with `.dateDecodingStrategy = .iso8601`.
- Writes are atomic: `Data.write(to:options: .atomic)`. Create parent directories first with `createDirectory(withIntermediateDirectories: true)`.

## 3. Path resolution rule (the Goal 3 experiment)
**Real home** = `String(cString: getpwuid(getuid())!.pointee.pw_dir)`. The saver must **never** use `NSHomeDirectory()`, `FileManager.homeDirectoryForCurrentUser`, or `urls(for: .applicationSupportDirectory, ...)`, because inside the sandbox they point into the host container (sandbox-facts §TL;DR).

Candidates, in priority order (`SharedPaths.candidates` in `Shared/SharedState.swift`):
| # | Id | Path |
|---|---|---|
| 1 | `appSupport` | `<realHome>/Library/Application Support/PixelSaver/state.json` |
| 2 | `homeDot` | `<realHome>/.pixelsaver/state.json` |
| 3 | `usersShared` | `/Users/Shared/PixelSaver/state-<uid>.json` |

- **App (writer):** writes the same JSON to **all three** paths on every write. It reports success or the error for each one in its UI and logs. It does **not** write into `~/Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver*` (blocked per sandbox-facts §3 and known-issues Q4).
- **Saver (reader):** on start and then every 5 s while active, it tries **every** candidate. For each, it logs `id`, path, readable yes/no, `errno` from `open(path, O_RDONLY)` and decode success. It displays the message, `updatedAt` and the **id of the first candidate that decoded**. If none decoded, it shows `no shared state (see log)`.
- The working path(s) get recorded in `FINDINGS.md` after the user's test. Later phases will pick one.

## 4. Saver lifecycle (B2 must implement exactly this)

> **Amendments v2 (ORCH, 2026-11-28, after B2 Goal 1 harness results). These override the text below where they conflict.**
> - **A1 Frame rate:** `preferredFramesPerSecond = maxFPS / ceil(maxFPS / 30)`, where `maxFPS = window?.screen?.maximumFramesPerSecond ?? 60`. That gives 30 on 60/120 Hz and 25 on 100 Hz, so the rate is always ≤30 with even pacing. Recompute it when the view's window or screen changes. *Why:* the harness measured 33.4 fps on the 100 Hz display with a fixed value of 30. CLAUDE.md requires a cap of ≤30.
> - **A2 Release stale instances:** teardown calls `super.stopAnimation()` when `isAnimating` is true and the trigger isn't `stopAnimation` itself. This stops the base-class NSTimer, which retains the view (SS.h:36). Degenerate instances do this too, right after `super.startAnimation()`. *Why:* the harness showed no `deinit` until `stopAnimation` ran.
> - **A3 Per-display lame-duck:** an instance lame-ducks only older instances on the **same display**. The display key is `window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]` as a `CGDirectDisplayID`. If there's no screen, the key falls back to the frame size string. The distributed `newInstance` object becomes `"<uuid>|<displayKey>"`. *Why:* this Mac has 2 displays (100 Hz + 60 Hz); per-process lame-duck would blank one of them.
> - **A4 screenIsLocked is log-only:** don't tear down on `com.apple.screenIsLocked`. *Why:* with "Require password: Immediately" the lock can engage when the saver starts, which would leave the screen black for the whole session.
> - **A5 Delayed exit:** keeping it in `NotifTrace.swift` (process-wide) is accepted. The flag stays off.
> - **A6 isLameDuck:** set only by lame-duck triggers. Normal stops are restartable (this replaces Teardown step 6).
> - Logging: zsh has a `log` builtin, so all docs and scripts use `/usr/bin/log`.
>
> **Amendments v3 (ORCH, 2026-11-28, after the V1 review)**
> - **A7: Ordered lame-duck.** The distributed `newInstance` object becomes `"<uuid>|<displayKey>|<activatedAtMs>"`, where `activatedAtMs` is the Unix epoch in milliseconds (Int64), taken when the instance activates.
>   - **Ignore** any `newInstance` whose uuid belongs to an instance in this process's `InstanceRegistry`. In-process ordering is handled by the registry's sequence.
>   - **Cross-process:** lame-duck self only when the display key matches **and** `theirActivatedAtMs > myActivatedAtMs`.
>   - An unparsable object (including the old 2-field format) is logged and ignored.
>   - *Why:* delivery is async with unbounded latency, so a late post from an older instance must never kill a newer one. Both processes are on one machine, so their clocks are comparable.
> - **A8: The display key includes size.** `displayKey = "<CGDirectDisplayID>:<W>x<H>"` (integer points of the view's bounds). Without a screen it falls back to `"nil:<W>x<H>"`, and that activation also logs a warning. *Why:* the System Settings preview is on the same display as the real saver but is a different size, so the two must not lame-duck each other.
> - **A9: Small fixes.**
>   - Degenerate instances skip the screen-change observer.
>   - The delayed-exit path (flag off) also requires `frame.width >= 400 && frame.height >= 300`, because `isPreview` is unreliable.
>   - Fix the degenerate log wording.
> **Amendments v4 (ORCH, 2026-11-28, after the first real-host run, research/goal1-results.md)**
> - **A10: Decide "degenerate" lazily.** The host creates preview views with a 0×0 frame and resizes them later, so a too-small frame at init must not make the instance permanently inert.
>   - At `startAnimation` and on every resize (`setFrameSize` / `resizeSubviews`), if bounds are smaller than 50 pt, defer: no SKView, log `deferred tooSmall`.
>   - Once the instance is started and the bounds reach at least 50 pt, activate.
>   - Instances that never grow stay inert, and A2 still applies to them: stop the base timer.
> - **A11: Smooth frame pacing on mixed-refresh multi-display.** The frame-rate rule (A1) may be replaced by whatever measured best in B2's experiment (`research/fps-experiment.md`).
>   - The result must stay ≤30 fps on every display.
>   - Prefer even pacing over a higher average.
>   - The heartbeat must log frame-interval jitter (stddev of update deltas in ms) next to fps.
>
> **Amendments v5 (ORCH, 2026-11-29, after the unattended host trials, research/host-trials.md). **APPROVED by the user on 2026-11-29**, after the in-host eye test ("smooth on both monitors") and the Goal 2 lock round-trips.**
> - **A12: The default render path is `dl`:** a per-view `NSView.displayLink` drives `SKRenderer` into a `CAMetalLayer`, gated at every ceil(max/30)-th tick.
>   - The scene is still SpriteKit (`BounceScene`), but it is rendered via SKRenderer rather than shown in an SKView.
>   - A missing or unknown pacing file means `dl`. If no Metal device exists, fall back to the SKView `v0` path.
>   - *Why:* in the real host, `dl` gave a steady 25.0 fps on the 100 Hz display and 30.0 on the 60 Hz display, both in one process, with no start freeze. SKView variants stuttered (v0) or froze (v6).
>   - This deviates from the CLAUDE.md wording "SKView inside a ScreenSaverView" and must be flagged to the user.
> - **A13: dl hardening, from the V1 round-4 review.**
>   - Release the in-flight slot in `drawable.addPresentedHandler` (it also fires for dropped frames) and set `maxInFlight = 1`, so `nextDrawable` can't block the main thread.
>   - Gate the env hooks on `PIXELSAVER_HARNESS`, not `DEBUG`.
>   - Register the occlusion observer only while active.
>   - Count command-buffer failures separately.
>   - Open the pacing file with `O_NONBLOCK` and require a regular file.
> - **A14: Never kill saver processes in automated tests.** That puts the session in a "Screen Saver Already Running" state, see host-trials.md.
> - **Watch item, not a code change:** if Goal 2 logs show `teardown trigger=windowNil` followed by `viewDidMoveToWindow … window=attached` without a `start`, ORCH will add "reactivate on re-attach".

- **Init** (`override init?(frame:isPreview:)`): call super; set `animationTimeInterval = 1.0/30`. Generate an `instanceID` (UUID) and log one line containing:
  - `instanceID`, `pid`, `frame`, `isPreview`
  - `Bundle.main.bundleIdentifier` (the host)
  - the build stamp
  - the count of live instances in this process
- **Degenerate instance:** if `frame.width < 50 || frame.height < 50`, create no SKView, log `degenerate`, and do nothing else. Don't trust `isPreview` on its own (known-issues Q1).
- **Rendering:** a single `SKView` subview with `preferredFramesPerSecond = 30` and `ignoresSiblingOrder = true`. A `BounceScene` moves one pixel-art square using delta time in `update(_:)`.
  - The 30 fps cap comes from SpriteKit's own display-linked loop. SKView has no manual step API (api-facts §2).
  - `animateOneFrame` stays empty.
  - A corner `SKLabelNode` shows the build stamp plus the short instanceID. In Goal 3 it also shows the shared message.
- **Own timer:** a 1 Hz `Timer` heartbeat for every live, non-lame-duck instance. Every 10 s it logs `heartbeat instanceID liveCount`, and it drives the 5 s shared-file poll. This timer is invalidated in teardown.
- **Instance guard (lame-duck):**
  - A static in-process registry of weak references to instances.
  - On start, a new full-size instance **lame-ducks** every older instance in the process (teardown).
  - It also posts the distributed notification `com.example.pixelsaver.newInstance` with `object = instanceID.uuidString`. Instances in other host processes that receive it, with an id that isn't theirs, lame-duck themselves.
- **Stop signals:** teardown runs from any of these:
  - distributed notifications `com.apple.screensaver.willstop`, `com.apple.screensaver.didstop`, `com.apple.screenIsLocked`
  - `stopAnimation()` (call super)
  - `viewDidMoveToWindow` with `window == nil`
  - `NSWorkspace.willSleepNotification`

  Also observe and **log only** `com.apple.screensaver.didstart`, `com.apple.screensaver.willstart` and `com.apple.screenIsUnlocked`. Observe each name explicitly; never use `name: nil`.
- **Teardown** must be idempotent and logged with its trigger:
  1. `skView.isPaused = true`
  2. `skView.presentScene(nil)`
  3. `skView.removeFromSuperview()`
  4. invalidate the timer
  5. remove all observers (distributed, workspace)
  6. mark the instance `isLameDuck = true`
- **Restart within the same instance:** if `startAnimation()` is called again on a torn-down instance that isn't a lame duck, it rebuilds the SKView. The System Settings preview does this.
- **Experimental delayed exit:** a compile-time flag `PIXELSAVER_EXIT_ON_WILLSTOP`, **off by default**. When on, a `willstop` on a non-degenerate, non-preview instance schedules `exit(0)` 2 s later and logs it first. Turn it on only if the Goal 2 cycle test shows instance or memory growth.
- **Logging:** use `Logger(subsystem: "com.example.pixelsaver", category: ...)`. Interpolated values use `privacy: .public` so they're readable in `log show`.

## 5. Install script (`scripts/install.sh`, B1)
`xcodegen generate` → `xcodebuild -scheme PixelSaver -configuration Debug -derivedDataPath build` (arm64) → write the build stamp into the built bundle's Info.plist (before signing) → ad-hoc re-sign (`codesign --force --sign - --deep`) → `rm -rf ~/Library/Screen\ Savers/PixelSaver.saver` → `cp -R` → `xattr -cr` on the installed bundle → `killall legacyScreenSaver legacyScreenSaver-x86_64 2>/dev/null || true` → print the installed stamp and `plutil -p` principal class. Flag `--app` also builds `PixelSaverApp` and prints its path.

## 6. Ownership
| Path | Owner |
|---|---|
| `Shared/Contract.md`, `Shared/SharedState.swift`, `research/*.md`, `scripts/agents/**`, `CLAUDE.md`, final `FINDINGS.md` | ORCH |
| `project.yml`, `Saver/Info.plist`, `App/Info.plist`, `scripts/install.sh` | B1 |
| `Saver/**/*.swift` | B2 |
| `App/**/*.swift` | B3 |
| `TESTING.md`, `FINDINGS.md` draft | D1 |
