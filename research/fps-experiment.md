# fps-experiment.md — B2 harness experiment (A11), saved by ORCH from .agents/done/B2-goal1-fix3 on 2026-11-29

Setup: one harness process, two 800×600 windows on S34C65xU (100 Hz) and HP V24i (60 Hz), one SKView + BounceScene each; measured inside update(_:) over the saver's 10 s heartbeat window. Out-of-host (SpriteKit pacing, not legacyScreenSaver).

### Two displays, one process (S34C65xU 100 Hz | HP V24i 60 Hz)
| Variant | requested 100 / 60 | 100 Hz fps | 100 Hz mean ms | **100 Hz jitter ms** | **100 Hz p95 ms** | 100 Hz max ms | 60 Hz fps / jitter / p95 | CPU % |
|---|---|---|---|---|---|---|---|---|
| V0 current A1 (run 1) | 25 / 30 | 17.9 | 54.42 | 53.43 | 190.03 | 369.66 | 30.0 / 0.49 / 34.27 | 7.8 |
| V0 current A1 (run 2) | 25 / 30 | 14.7 | 67.70 | 85.74 | 249.90 | 619.45 | 30.0 / 0.46 / 34.22 | 7.4 |
| V1 20 on 100 Hz | 20 / 30 | 15.0 | 67.21 | 38.45 | 120.03 | 160.04 | 30.0 / 0.47 / 34.21 | 7.2 |
| V2 30 on both | 30 / 30 | 19.9 | 50.66 | 45.54 | 150.03 | 180.74 | 30.0 / 0.38 / 34.04 | 7.6 |
| V3a isAsynchronous=false + V0 | 25 / 30 | 17.0 | 58.83 | 61.50 | 170.04 | 420.08 | 30.0 / 0.36 / 34.08 | 6.6 |
| V3b isAsynchronous=false + V1 | 20 / 30 | 15.1 | 65.98 | 37.76 | 120.40 | 160.04 | 30.0 / 0.35 / 34.08 | 7.0 |
| V3c isAsynchronous=false + V2 | 30 / 30 | 19.8 | 50.16 | 45.18 | 150.03 | 180.04 | 30.0 / 0.47 / 34.31 | 7.3 |
| V4a SKViewDelegate gate, pref = screenMax | 100 / 60 (gated 25/30) | 15.0 | 66.68 | 37.74 | 120.52 | 120.92 | 30.0 / 0.44 / 34.21 | 7.4 |
| V4b per-view `NSView.displayLink` gate (every n-th tick) | 100 / 60 (gated) | 15.0 | 66.42 | 38.05 | 120.04 | 160.04 | 30.0 / 0.40 / 34.18 | 7.4 |
| V4c CAMetalLayer displaySyncEnabled=false | 25 / 30 | 16.7 | 59.54 | 49.74 | 170.06 | 350.93 | 29.9 / 0.82 / 34.86 | 6.5 |
| V4d isAsynchronous=false + gate | 100 / 60 (gated) | 15.0 | 66.68 | 37.67 | 120.04 | 121.01 | 30.0 / 0.35 / 34.12 | 7.6 |
| V5 20 on both (run 1) | 20 / 20 | 20.0 | 50.00 | 17.32 | 80.05 | 80.98 | 20.0 / 0.37 / 50.77 | 6.4 |
| V5 20 on both (run 2) | 20 / 20 | 20.0 | 50.06 | 17.38 | 80.41 | 81.00 | 20.0 / 0.34 / 50.73 | 6.6 |
| P17-18 shared 50 ms grid (prototype) | 17 / 18 | 20.0 | 50.01 | 0.78 | 51.48 | 51.98 | 20.0 / 0.91 / 51.69 | 6.4 |
| P16-20 shared 50 ms grid (prototype) | 16 / 20 | 20.0 | 50.01 | 0.87 | 51.61 | 51.95 | 20.0 / 0.73 / 51.48 | 6.4 |
| **V6 implemented (= P17-18 via the rule), 60 s run, heartbeats 2–6** | 17 / 18 | **19.9–20.0** | 50.00–50.01 | **0.68–0.96** | **51.19–51.96** | ≤ 52.02 | 20.0 / 0.79–0.96 / 51.55–51.70 | **6.5** (t = 10–60 s) |
| V6 implemented, `twodisp` regression run | 17 / 18 | 20.1 | 50.01 | 0.73 | 51.33 | 51.91 | 20.0 / 1.02 / 51.89 | 6.5 |

Notes on the table:
- **V3 is a no-op on 27.2.1.** After `sk.isAsynchronous = false`, the property reads back `true` (harness: `async=true` in every V3 and V4d line). The V3 rows therefore repeat V0, V1 and V2 within noise.
- V4c's setter did stick (`displaySync=false` read back). It doesn't help, and it costs the 60 Hz view some evenness.
- V5's second run was taken on the new build, so its heartbeat `target`/`requested` fields show the saver's values. The harness had overridden the real `preferredFramesPerSecond`.

### Diagnostics (what causes the stall)
| Run | Result (100 Hz view) | Meaning |
|---|---|---|
| D1: both views, 60 Hz view `isPaused = true` | 30.4 fps, jitter 4.48, p95 40.01 | The stall needs the 60 Hz view to be **rendering**. |
| 00s: 2 views on the 100 Hz screen (800×600 + 700×500, so different keys), pref 25 | 29.1 / 29.1 fps, jitter 5.4–6.0, max 70–80 ms | Two SKViews on the *same* refresh rate interfere only mildly. The severe stall is a mixed-refresh effect. |
| `sample` during V0 both | One `CVDisplayLink` thread per SKView, each `_cvDisplayLinkCallback` (SpriteKit) → `dispatch_async` to the main queue. The main thread was idle in mach_msg in 609 of 647 samples. | It isn't main-thread CPU contention. The cause sits in SpriteKit/CA frame scheduling, which I can't see. |

**SpriteKit pacing model.** It's inferred, and it fits every measured point: fix 1's sweep of 12 points plus 5 new ones. A view renders on the first vsync at least **0.75 / preferredFramesPerSecond** after its previous frame, so `actual = max / ceil(0.75·max/pref)`.
- 100 Hz: 20 → 25.0, 21 → 25.0, 25 → 29.5–30.1 (uneven 30/40 ms), 30 → 33.2, 17 → 20.0, 50 → 50, 100 → 100.
- 60 Hz: 18 → 20, 20 → 20, 25/30/33 → 30, 50/100 → 60.

This is why V0 (pref 25) gives about 30 fps with uneven 30/40 ms frames on the 100 Hz display, even alone. In V1 and V5, "20" really means 25 fps on 100 Hz, so those variants never put both views on a shared grid. The fix is to request the value that hits every 5th vsync (17) on 100 Hz and every 3rd (18) on 60 Hz. Both displays are then on one 50 ms cadence (100/5 = 60/3 = 20).

### Single display (best 2 variants: V6 and V5; plus the old V0 for reference)

| Run | Display | requested | fps | jitter ms | p95 ms | CPU % |
|---|---|---|---|---|---|---|
| V6 (rule → own 25) | 100 Hz alone | 21 | 25.0 | 0.73 | 41.40 | 4.1 |
| V6 (rule → 30) | 60 Hz alone | 30 | 30.0 | 0.90 | 35.06 | 4.4 |
| V5 (20 forced) | 100 Hz alone | 20 | 25.0 | 0.67 | 41.40 | 4.2 |
| V5 (20 forced) | 60 Hz alone | 20 | **20.0** (a regression from 30) | 1.03 | 51.83 | 3.4 |
| old V0 / A1 (for reference) | 100 Hz alone | 25 | 30.1 (> target, uneven) | 4.64 | 40.01 | 4.6 |
| old V0 / A1 (for reference) | 60 Hz alone | 30 | 30.0 | 0.30–0.33 | 34.0 | 4.4 |

## Decision (ORCH)
- Adopt V6 'common cadence': all active instances in a process share the largest rate r ≤ 30 dividing every active screen's refresh rate; per-view preferredFramesPerSecond chosen so SpriteKit renders every (max/r)-th vsync. 100 Hz + 60 Hz together → 20/20 fps, jitter <1 ms (V0 was 14.7–18.8 fps, 50–86 ms jitter). Single display keeps 25 (100 Hz) / 30 (60 Hz).
- Trade-off: with both displays, the 60 Hz display drops from 30 to 20 fps. Revisit with SKRenderer + NSView.displayLink if 30/25 on mixed displays is needed (PRD call, post-spike).
- SKView.isAsynchronous=false is ignored on macOS 27.2.1 (reads back true).
