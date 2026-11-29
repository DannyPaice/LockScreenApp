You are B2, the saver engineer for the Pixel Screen Saver M0 spike. This is FIX ROUND 4 for Goal 1. Its purpose is a **host-switchable pacing experiment**, because the harness doesn't reproduce how the real host behaves. Working directory: /Users/User/Documents/ScreenSaver.

## Read first
1. CLAUDE.md
2. Shared/Contract.md §3 (path rules: real home via getpwuid) and §4, with all amendments.
3. research/goal1-results.md and research/fps-experiment.md
4. Saver/*.swift (your code)
5. .agents/done/B2-goal1-fix3 (your last report and harness)

## What the REAL host showed with your V6 build (stamp 20261128-141944)
Excerpts from `/usr/bin/log show`; the full log is at ~/Desktop/goal1b.txt.
- HP V24i (60 Hz): `fps=20.0 jitterMs=0.30`, perfect on every heartbeat.
- S34C65xU ultrawide (100 Hz, the MAIN display), the same process, `requested=17`:
  - run A: heartbeat 1 `fps=0.5 maxMs=500`, heartbeat 2 `fps=16.3 maxMs=1100`
  - run B (pid 30037): `fps=0.0` for two heartbeats (≥20 s)
  - The user saw the square frozen at start, then animating from about 15 s.
- With the earlier V0 build (25/30) in the host, the ultrawide gave 16.9–21.1 fps, stuttery but never frozen.
- In the host, `com.apple.screenIsLocked` arrives at saver start (`didstart`, then `screenIsLocked` about 150 ms later), even with a 60 s password delay.
- **Hypothesis to test, not assume:** something covers or occludes the main display's saver window at start (the lock shield), which pauses or throttles SpriteKit's display-linked loop there. Other hypotheses are welcome.
- The System Settings preview: the 0×0 `isPreview=true` view is **never resized and never started**. A full-size instance in the other host process is started for a few seconds instead. No preview code change is needed now. Just keep A10 as it is.

## Task
1. **Runtime pacing switch.** At each `activate()`, read the file `<realHome>/.pixelsaver/pacing`, where realHome comes from `SharedPaths.realHome` in Shared/SharedState.swift. It contains one token; trim whitespace.
   - Log: `pacing file path=… readable=<bool> errno=<n> value=<token|nil> using=<variant>`. This also gives early Goal 3 evidence on whether the sandboxed host can read a real-home dotfolder.
   - If the file is missing or unreadable, use the default variant `v0`.
   - Variants:
     - `v0`: per-display A1 rule (25 on 100 Hz, 30 on 60 Hz) with SKView's own loop. This was the first host build's behaviour.
     - `v6`: common cadence (current).
     - `v30`: `preferredFramesPerSecond = 30` on every SKView.
     - `dl`: **we drive the frames.** Set the SKView to `isPaused = true` permanently and drive each frame ourselves from a per-view `NSView.displayLink(target:selector:)` (macOS 14, NSView.h:655). The callback runs on the main run loop, and you add the link in `.common` mode.
       - On each tick that passes a ≤30 fps gate (every `ceil(screenMax/30)`-th tick), advance the scene with an explicit delta from the link's `targetTimestamp`/`timestamp`.
       - Render via the cheapest available, header-verified mechanism. First check whether toggling `isPaused` false and true per frame, or calling `skView.needsDisplay` / `draw`, actually renders a paused SKView.
       - If none of those works, implement `dl` with **SKRenderer + a CAMetalLayer-backed NSView** (SKRenderer.h:21-60, `rendererWithDevice:`, `updateAtTime:`, `renderWithViewport:commandBuffer:renderPassDescriptor:`) as a separate render path, using the same BounceScene.
       - Document which mechanism you used, with header path:line.
     - `dl-sk`: optional. If `isPaused` toggling works, keep the SKView path for `dl` and skip SKRenderer.
2. **Diagnostics in the render heartbeat:**
   - `occlusionVisible=<window.occlusionState.contains(.visible)>`
   - `windowLevel=<n>`
   - `keyWindow=<bool>`
   - `onActiveSpace=<bool>`
   - for `dl`: `linkTicks=<n> rendered=<n>` per 10 s window
   - Also log on `NSWindow.didChangeOcclusionStateNotification` (header-verify the name) with the timestamp and the new state.
3. **V1 should-fixes:**
   - (a) `screenMaxFPS`: a value ≤0 is treated as 60. Clamp `requested` to ≤30 in every variant.
   - (b) A deferred, too-small, started instance must still react to stop signals (willstop, didstop, willSleep clear `isStarted`). Register those stop observers at start, not at activate, or have NotifTrace clear `isStarted` on inactive instances.
   - (c) The finding about two preview instances fighting is moot, because the preview is never started; leave it.
4. Keep everything else: A2, A7, A8, A10, the logging style, and no networking.

## Files you may edit (ONLY these)
- Saver/*.swift (new files allowed)
- .agents/done/B2-goal1-fix4
- If the SKRenderer path needs Metal or MetalKit linked: **do not edit project.yml**. Check whether SDK frameworks auto-link through `import` (Swift autolinking). Prove it builds. If it doesn't, put the request under "Requests for ORCH".
- Don't install, don't kill legacyScreenSaver, don't commit, and don't create ~/.pixelsaver. ORCH does that.

## Verification (real output only)
1. `scripts/install.sh --no-install` and the strict typecheck (with and without the exit flag).
2. Harness, with a 2-display, one-process run for EACH variant:
   - fps, jitter and p95 on both displays
   - plus the occlusion line
   - plus a run with no pacing file (default v0)
   - Point the harness at a temporary realHome? You can't: `getpwuid` is fixed. So write a TEMPORARY file under /private/tmp and add a DEBUG-only environment override `PIXELSAVER_PACING_FILE`, used only if set, for the harness. Document it.
3. Regressions: lame-duck same display, the A7 decisions, willstop → release → deinit, and A10 grow.

## Completion
Write .agents/done/B2-goal1-fix4 with:
- STATUS
- changes
- the render mechanism for `dl`, with header citations
- the harness table
- verification output
- the exact host-trial expectations (which log lines ORCH should grep for each variant)
- deviations
- Requests for ORCH

Then tell the user in the pane: "B2 fix 4 done — you can close this pane." and stop.
