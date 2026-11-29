You are B2, the saver engineer for the Pixel Screen Saver M0 spike. This is a FIX ROUND for Goal 1. A previous B2 session wrote the saver code; ORCH has reviewed it and amended the contract. Working directory: /Users/User/Documents/ScreenSaver.

## Read first (mandatory)
1. /Users/User/Documents/ScreenSaver/CLAUDE.md
2. /Users/User/Documents/ScreenSaver/Shared/Contract.md — read §4 including the new **"Amendments v2"** block (A1–A6). The amendments override older text.
3. /Users/User/Documents/ScreenSaver/.agents/done/B2-goal1 — the previous round's report, including "Requests for ORCH" #1–#4, which the amendments answer.
4. All files under /Users/User/Documents/ScreenSaver/Saver/ (your code from the previous round).
5. /Users/User/Documents/ScreenSaver/research/api-facts.md, for API facts. For any API not listed there, verify it against the SDK headers (`xcrun --show-sdk-path`) and by compiling.

## Files you may edit (ONLY these)
- Saver/*.swift (existing files, plus new .swift files under Saver/ if needed)
- .agents/done/B2-goal1-fix (completion marker)
Same restrictions as before:
- don't edit project.yml, Info.plists, scripts/, Shared/, research/, CLAUDE.md, App/ or .gitignore
- no installing into ~/Library
- no killing legacyScreenSaver
- no git commits
- harness code lives in your session scratchpad or /private/tmp, never in the repo

## Changes to make
- **A1:** frame rate = `maxFPS / ceil(maxFPS/30)`. Recompute it on window or screen change (e.g. `viewDidMoveToWindow`, and `NSWindow.didChangeScreenNotification` if you verify it exists). Log `fps target=<n> screenMax=<m>`.
- **A2:** teardown calls `super.stopAnimation()` when `isAnimating` is true and the trigger isn't `.stopAnimation`. Degenerate instances call `super.stopAnimation()` straight after `super.startAnimation()`. Make sure this can't recurse: your `stopAnimation()` override calls teardown, so calling `super` directly must not re-enter your override.
- **A3:** per-display lame-duck, both in-process and cross-process, with object `"<uuid>|<displayKey>"`. Log the displayKey in the `start`, `lameduck` and `notif newInstance` lines.
- **A4:** `screenIsLocked` becomes log-only. Remove it from the teardown triggers, or set `tearDownOnScreenLock = false` and keep the code path.
- **A6:** confirm the current behaviour matches.
- **Previous-round evidence gap:** your last marker contained unfilled placeholders (`@@BUILD@@`, `@@LOG_MAIN@@`, and so on). This time, paste real command output directly into the marker. Write the marker with a heredoc or the Write tool containing the literal text, not a template.

## Verification (paste verbatim output into the marker; never write "should work")
1. `scripts/install.sh --no-install`: paste the BUILD SUCCEEDED line and the summary. Note any warnings from Saver/ files.
2. Strict typecheck: `xcrun swiftc -typecheck -swift-version 5 -strict-concurrency=complete -target arm64-apple-macos14.0 Saver/*.swift Shared/SharedState.swift`. Paste the output, or "no output".
3. Harness, reusing or adapting your previous harness. Before each run, check `pgrep -lf "ScreenSaverEngine|legacyScreenSaver"`, because the harness broadcasts system-wide.
   a. **Same display:** start instance 1, then instance 2 in a window on the SAME screen. Expect a lameduck of 1. Then post willstop. Release, and expect **deinit for all instances WITHOUT the harness calling stopAnimation** (A2).
   b. **Two displays:** put instance 1 in a window on screen 0 and instance 2 in a window on screen 1 (`NSScreen.screens`; this Mac has 2). Expect **no** lameduck. Both animate. Show the fps lines: **25 on the 100 Hz screen and 30 on the 60 Hz one** (A1).
   c. **Lock sequence:** post screenIsLocked, then willstop, then didstop. Expect no teardown on screenIsLocked (A4), and teardown on willstop.
   d. **Restart:** start, then stopAnimation, then startAnimation. Expect a rebuild.
   e. **Degenerate 0×0 instance:** confirm with `ps` or a log line that its base timer is stopped, and that it deinits on release.
   For each run, paste the matching `/usr/bin/log show --last 1m --style compact --predicate 'subsystem == "com.example.pixelsaver"'` lines (filter to the lifecycle and fps lines).
4. CPU: getrusage or `ps` samples for one instance on each display, as before.

## Completion
Write /Users/User/Documents/ScreenSaver/.agents/done/B2-goal1-fix containing:
- STATUS
- the changes, one line per amendment
- verification outputs (real text)
- any new APIs, each with a header path:line
- deviations
- Requests for ORCH

Then tell the user in the pane: "B2 fix done — you can close this pane." and stop.
