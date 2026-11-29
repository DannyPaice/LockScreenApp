You are B2, the saver engineer for the Pixel Screen Saver M0 spike. FIX ROUND 3 for Goal 1, after the FIRST REAL-HOST RUN inside legacyScreenSaver. Working directory: /Users/User/Documents/ScreenSaver.

## Read first (mandatory)
1. CLAUDE.md
2. Shared/Contract.md §4, all amendments (v2, v3, and the new **v4: A10, A11**). Newest wins.
3. research/goal1-results.md: what happened in the real host, with the user's report.
4. .agents/evidence/goal1-host.log: the raw host log. Grep it; it's short.
5. Saver/*.swift (your code) and .agents/done/B2-goal1-fix2 (your last report and harness location).

## Two problems from the real host
**P1, blank preview (A10).** The System Settings preview view is created with `frame={{0,0},{0,0}} isPreview=true` and resized later. Your degenerate rule runs at init, so the preview never draws. Make "too small" a lazy, re-evaluated state:
- defer at start or resize while bounds < 50
- activate once the instance has been started and the bounds are ≥50
- keep A2 (stop the base timer) for instances that never grow
- keep lame-duck and display-key semantics: the display key uses the CURRENT bounds at activation, per A8

Check the AppKit headers for the right resize hook (`setFrameSize(_:)` and/or `resizeSubviews(withOldSize:)`), and call super.

**P2, stutter on the 100 Hz ultrawide when both displays run in ONE process (A11).**
- Host measurements: HP 60 Hz at 30.0 fps (good); S34C65xU 100 Hz at 16.9–21.1 fps against target 25 (visible stutter).
- The same thing happened in your harness with 2 displays in one process. One display alone was about 29 fps.

Run a **measured experiment in your harness**: 2 windows on the 2 real screens, one process, one SKView each, and the same BounceScene. Run each variant for about 15 s. For each display, record:
- mean fps
- frame-interval mean and stddev in ms, from `update(_:)` deltas
- p95 interval
- process CPU (getrusage)

Variants, at minimum:
- **V0:** current (25 on 100 Hz, 30 on 60 Hz).
- **V1:** 20 on 100 Hz (100/5), 30 on 60 Hz.
- **V2:** `preferredFramesPerSecond = 30` on both.
- **V3:** `isAsynchronous = false` on each SKView, combined with V0 and V1. The property is declared at SpriteKit SKView.h:59, default YES: "rendered asynchronously or aligned with Core Animation updates".
- **V4:** any other approach you can justify from the headers, for example a per-view `NSView.displayLink(target:selector:)` (macOS 14; NSView.h:655) that drives pacing, or an SKViewDelegate gate with `preferredFramesPerSecond = screenMax`. Don't use deprecated CVDisplayLink.

Also run the best 2 variants with **only one** display active, to confirm single-display behaviour doesn't regress.

Write the results table and your recommendation to the marker AND as text in your final pane message. Pick the variant using the A11 criteria: ≤30 fps on every display, then the lowest stddev/p95 on the 100 Hz display, then the higher fps, then the lower CPU. **Implement the winner in Saver/.** Add the jitter (stddev, ms) to the render heartbeat line: `heartbeat id fps=… jitterMs=… target=…`.

## Files you may edit (ONLY these)
- Saver/*.swift
- .agents/done/B2-goal1-fix3
The same restrictions as before:
- don't edit research/ (ORCH saves your table as research/fps-experiment.md from your marker)
- no installing
- no killing legacyScreenSaver
- no commits
- harness lives outside the repo

## Verification (real output only)
1. `scripts/install.sh --no-install` (BUILD SUCCEEDED + summary) and the strict typecheck, both clean.
2. Harness:
   - **A10:** a view created at 0×0, then started, then resized to 400×300 → it activates and draws (log lines plus `isAnimating` / subviews). A 0×0 view that is started and never resized → stays inert, base timer stopped, deinit on release.
   - **The fps experiment table**, as above.
   - **Winner:** the 2-display run shows the new heartbeat line with jitterMs.
   - **Regressions:** re-run the same-display lame-duck, the A7 decisions (ignore-inproc, ignore-older, lameduck), and willstop → release → deinit.
3. Paste the matching `/usr/bin/log show ... processID == <pid>` lines.

## Completion
Write .agents/done/B2-goal1-fix3 with:
- STATUS
- the changes
- the experiment table and the chosen variant, with rationale
- verification output
- deviations
- Requests for ORCH

Then tell the user in the pane: "B2 fix 3 done — you can close this pane." and stop.
