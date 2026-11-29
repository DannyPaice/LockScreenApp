# Pixel Screen Saver (working title)

New to the codebase? Start with `ARCHITECTURE.md`.

A macOS screen saver showing living pixel-art scenes with live info (time, weather, calendar, now playing) that locks natively when the user returns. Pitch: "StandBy mode for your Mac."

Full PRD and architecture are in Notion: Personal Projects / Pixel Screen Saver (Mac) / Architecture & PRD
(https://app.notion.com/p/426bd930b9418140a3cefa2fad4fc0ab). Read it before making architecture decisions.

## Current phase: M0 technical spike (only this)

The spike proves the riskiest parts work before any features or art. **Build only the spike.** No scene library, licensing, weather, Sparkle, onboarding or UI polish yet.

All 3 goals must pass:

1. **Render:** a bare `.saver` renders one animated sprite (a bouncing coloured pixel square or placeholder sprite sheet) using SpriteKit. As built and approved on 2026-11-29: an `SKScene` rendered by `SKRenderer` into a `CAMetalLayer`-backed view inside the `ScreenSaverView` subclass, driven by one `NSView.displayLink` per view and gated to ≤30 fps. `SKView` is only the fallback when Metal is unavailable. Why: `SKView` stuttered or froze in the real host on mixed-refresh multi-display setups (FINDINGS.md #7), and its own render loop can't be driven by our clock.
2. **Native lock round-trip:** saver starts on idle → mouse moves → macOS lock screen → unlock → desktop. No black screens, no freezes.
3. **Shared data:** a tiny SwiftUI container app writes a JSON file (e.g. `{"message": "hello", "updatedAt": ...}`) that the saver reads and shows as text. Find, document and verify the exact shared path the sandboxed saver host can read. **Confirmed (2026-11-29, macOS 27.2.1): `~/Library/Application Support/PixelSaver/`**. The host's own `~/Library/Containers/…legacyScreenSaver/` folder is not usable. The saver must build the path from the real home via `getpwuid(getuid())`, never `NSHomeDirectory()`, which points into the host's container.

**Status (2026-11-29):** all 3 goals passed (see `FINDINGS.md`). Next: the user is making scene mock-ups following `ART-GUIDE.md`, then M1 validation (videos plus a waitlist).

### Spike deliverables

- Xcode project with two targets: the `.saver` bundle and the SwiftUI container app.
- A build + install script: builds the saver, installs it into `~/Library/Screen Savers`, and restarts `legacyScreenSaver` if needed so changes load.
- `TESTING.md`: setting "Require password: Immediately", triggering the saver manually, a checklist for the 3 goals, a 10-cycle start/lock/unlock reliability test, and how to check memory/CPU across cycles (Activity Monitor or command line).
- `FINDINGS.md`: what worked, the confirmed shared-folder path, Tahoe-specific bugs hit and the workarounds used.

## Working agreement

- **Plan first.** Before writing code, give a short plan (file structure + approach per goal) and wait for the user's OK.
- **One goal at a time.** After each goal, give exact manual test steps, then stop and wait for the user's result before moving on.
- **Explain as you go.** The user is new to Swift and macOS (background in Java/Python). Briefly explain key Swift/macOS concepts when they come up (e.g. optionals, `@objc`, bundles, principal class, sandbox containers, distributed notifications), using Java/Python comparisons where helpful.
- Keep it minimal. Prefer the simplest thing that proves the point.
- Record anything surprising about the screen saver framework in `FINDINGS.md` as you find it.

## Architecture

- A **real `.saver` plugin plus a container app**, the same model as FlipClock (`flipclock.app` + `FlipClock_Classic.saver`; the latter is installed in `~/Library/Screen Savers` and can be inspected as a reference).
- Why `.saver`: macOS runs it above the lock screen and handles "Require password after screen saver begins" natively. Returning to the native lock screen is a core requirement. A standalone fullscreen window was rejected (can't draw above the lock screen, leaves the Mac unlocked, needs private APIs to lock).
- The saver runs inside Apple's sandboxed `legacyScreenSaver` host, so it **cannot read the container app's normal preferences**. The app writes data into a folder the saver host can read: `~/Library/Application Support/PixelSaver/` (see Goal 3).
- Later (not the spike): app writes `settings.json`, `ambient-state.json` and scene packs to the shared folder; saver falls back to time-only mode if state is missing or stale.

## Hard rules for the saver (known framework bugs)

- **Don't rely on `animateOneFrame`.** Drive animation with your own timer or display link, capped at **30 fps**.
- **Instance guard.** macOS creates a new `ScreenSaverView` each time the saver starts without destroying the old one. Listen for the `com.apple.screensaver.willstop` distributed notification, stop all timers, release resources, and guard against stale instances piling up.
- **Don't use `SKView`'s own render loop** in the saver. It stutters or freezes on mixed-refresh multi-display setups (FINDINGS.md #7). Use `SKRenderer` plus our own display link.
- **No `WKWebView`** (known multi-monitor bugs on Tahoe).
- **No network calls** from inside the saver. It reads local files only.

## Distribution and platform

- Direct download, signed with Developer ID and notarised. **Not** the Mac App Store, so the container app does **not** need to be sandboxed.
- Stack: Swift, SwiftUI (`MenuBarExtra` later), SpriteKit.
- PRD min OS is macOS 14 Sonoma, Apple silicon and Intel. Set the deployment target to 14 so the spike doesn't use APIs the product can't ship with.
- Dev machine: Apple silicon, Xcode 27.2. The user describes it as macOS 26 Tahoe, but `sw_vers` reported 27.2.1 on 2026-11-28. Record the exact OS version in `FINDINGS.md`.

## Non-functional targets (from PRD, for context)

- ≤5% CPU on Apple silicon at 30 fps.
- No memory growth across repeated start/stop cycles.
- Zero black-screen failures in a 50-cycle start/lock/unlock test (the spike uses 10 cycles).

## Parallel Interactive Subagents

When asked to delegate independent tasks to parallel subagents that require user supervision or tool approvals:

1. Run `~/Documents/Scripts/interactive-subagents.sh --no-attach "Prompt 1" "Prompt 2" ...` via the bash tool. In this project, prefer the wrapper `scripts/agents/spawn.sh --no-attach model=<m>:<prompt-file> ...`: same tmux session, but it sets the model per pane and reads each prompt from a file (safe with any quoting).
2. Make each prompt self-contained with explicit file paths and clear completion criteria so subagents do not edit the same files simultaneously.
3. Immediately tell the user: "Subagents are running. Open a new Warp tab and run `tmux attach -t interactive-subagents` to watch and approve their changes (Ctrl-b then d to detach)." (Plain attach, not `-CC`: in Warp, control mode did not pass keypresses to the panes.)
