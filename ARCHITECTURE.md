# ARCHITECTURE.md: how the Pixel Screen Saver fits together

This is for someone new to the codebase who can code but hasn't built a macOS screen saver before. Rules are in `CLAUDE.md`, evidence and bugs found are in `FINDINGS.md`, and testing steps are in `TESTING.md`.

## 1. The big picture

```
  ┌──────────────────────────┐  writes JSON   ┌────────────────────────────────────────┐
  │ PixelSaverApp   (App/)   │ ─────────────▶ │ ~/Library/Application Support/         │
  │ an ordinary SwiftUI app  │                │   PixelSaver/state.json                │
  └──────────────────────────┘                └───────────────────┬────────────────────┘
                                                                  │ read every 5 s
  macOS (loginwindow)                                             ▼
    │ idle timer / hot corner      ┌──────────────────────────────────────────────────┐
    ▼                              │ legacyScreenSaver (Apple's process, sandboxed)   │
  ScreenSaverEngine ──launches──▶  │   loads PixelSaver.saver (our plugin)            │
                                   │   ├─ PixelSaverView → display 1                  │
                                   │   └─ PixelSaverView → display 2                  │
                                   └──────────────────────────────────────────────────┘
```

We build two programs: the **saver plugin** and the **container app**. They never talk to each other directly. The only connection is a JSON file on disk.

## 2. The saver plugin (`Saver/`): the core of the product

**What a `.saver` is.**
- It isn't a program. It has no `main()` and never runs by itself.
- It's a **bundle**: a folder holding compiled code plus an `Info.plist` that describes it.
- The closest comparison is a plugin JAR that a host application loads and instantiates by reflection. `Info.plist` names the class to create (`NSPrincipalClass = PixelSaver.PixelSaverView`).
- You install it by copying it into `~/Library/Screen Savers`.

**Who runs it.** When the Mac goes idle, macOS starts `legacyScreenSaver`, Apple's host process, and the host loads our bundle. That has consequences:
- **It's sandboxed.**
  - It can read most of the disk but write almost nothing.
  - It makes no network calls (our rule).
  - `NSHomeDirectory()` points into the host's own folder, so we find the real home folder with `getpwuid(getuid())`.
- **Apple controls its lifetime.**
  - The host creates **one view per display**, all in the same process.
  - The System Settings preview runs another copy in a separate process.
- **Its lifecycle calls are unreliable on recent macOS.**
  - The host calls `init(frame:isPreview:)`, `startAnimation()`, `stopAnimation()` and `animateOneFrame()`.
  - We use start but don't trust the rest. We also stop when we receive the `com.apple.screensaver.willstop` notification, or when our window goes away.

**The files:**

| File | Role |
|---|---|
| `Saver/PixelSaverView.swift` | **The controller.** It subclasses Apple's `ScreenSaverView`.<br>`activate()` builds the scene and starts rendering.<br>`teardown(trigger:)` stops everything; it is safe to call more than once.<br>`heartbeatTick()` is a 1-second timer: stats logging, and the shared-file check every 5 s.<br>It also contains the instance guard (section 6). |
| `Saver/MetalSceneView.swift` | **The render loop.** A child view whose layer is a `CAMetalLayer` (it draws on the GPU).<br>`NSView.displayLink` calls it on every screen refresh, and a gate draws only every Nth refresh: 100 Hz → every 4th (25 fps), 60 Hz → every 2nd (30), 120 Hz → every 4th (30).<br>`SKRenderer` draws the SpriteKit scene into that frame, with one frame in flight at a time. |
| `Saver/BounceScene.swift` | **The content.** A SpriteKit `SKScene`: a tree of visual objects, like a small game-engine scene.<br>`update(_:)` moves the square every frame, and two labels show the build line and the shared message.<br>Real pixel-art scenes will replace this file. |
| `Saver/InstanceRegistry.swift` | A list of every live view in this process. It holds weak references, so it doesn't keep views alive. |
| `Saver/SharedReader.swift` | Reads the candidate JSON files, decodes them, builds the label text, and logs what changed. |
| `Saver/Pacing.swift` | Spike tool. It reads `~/.pixelsaver/pacing` so the rendering method (`dl`, `dl2`, `v0`…) can be switched without a rebuild. |
| `Saver/NotifTrace.swift`, `Saver/Log.swift` | Diagnostics: a log line for every relevant system notification, plus the logger categories (`os.Logger`). |

## 3. The container app (`App/`)

- An ordinary macOS SwiftUI app. Because it's sold by direct download rather than through the App Store, it doesn't need to be sandboxed and can write anywhere in the home folder.
- **Today** (`App/PixelSaverApp.swift`, `App/ContentView.swift`):
  - a text box and a button that write `state.json` to each candidate location, showing ✅/❌ per path;
  - a `--write "msg"` command-line mode for scripted tests.
- **Later (PRD):**
  - a menu bar app with the scene library;
  - weather and calendar fetching, writing `ambient-state.json`;
  - licensing;
  - installing and updating the saver.

## 4. The shared contract (`Shared/`)

- `Shared/SharedState.swift` is compiled into **both** programs, so they can't disagree about the format. It contains:
  - the JSON model (`Codable`, the Swift counterpart of a Jackson or pydantic model);
  - the ISO-8601 date setting;
  - the candidate paths (`SharedPaths.candidates`);
  - the real-home lookup (`SharedPaths.realHome`).
- `Shared/Contract.md` holds the written rules the components follow, as amendments A1–A14.

## 5. How the parts communicate

- **App → saver: files only.**
  - The app writes JSON, and the saver checks it every 5 s.
  - It has to be files: the sandboxed host can't read the app's settings, but `~/Library/Application Support/PixelSaver/` is confirmed readable.
- **macOS ↔ saver: distributed notifications.**
  - A system-wide publish/subscribe channel keyed by plain string names, like topics on a message bus.
  - We listen for `com.apple.screensaver.willstop`, `didstop` and similar.
  - We send our own `com.example.pixelsaver.newInstance`, so a copy in another process knows a newer one has taken its display.

## 6. One full cycle, idle to unlock

1. The Mac is idle, so loginwindow starts ScreenSaverEngine. With "Require password: Immediately" set, macOS locks the session at once.
2. `legacyScreenSaver` loads the bundle, creates one `PixelSaverView` per display, and calls `startAnimation()`.
3. `activate()` runs, in this order:
   1. picks the rendering method;
   2. builds the scene and the `MetalSceneView`;
   3. starts the heartbeat;
   4. retires older views on the same display;
   5. announces itself (`newInstance`);
   6. reads the JSON for the first time.
4. While it runs: the display link ticks, the gate lets every Nth tick draw a frame, the file is checked every 5 s, and stats are logged every 10 s.
5. Mouse moves. The macOS password screen appears **over** the scene, which keeps animating.
6. Unlock. macOS sends `willstop`, and `teardown` runs:
   - stops the display link and timers;
   - removes the views;
   - calls `super.stopAnimation()` to release the base class's timer.
7. The window goes away, `deinit` frees the view, and the host process exits.

**Why the instance guard exists.**
- A known framework bug: macOS creates a new view on each start without destroying the old one. Old views pile up, waste memory, and can fight over the screen.
- The guard keeps a registry (`InstanceRegistry`) and has each display's older view retire. We call such a view a "lame duck".
- It also always releases the base class's timer, because that timer was what kept old views from being freed.

## 7. Build, install, debugging

- **Project generation.** `project.yml` is an XcodeGen spec, the counterpart of a `pom.xml` file. It generates `PixelSaver.xcodeproj`, which git ignores.
- **`scripts/install.sh`** runs the whole pipeline:
  1. generate the project;
  2. `xcodebuild`;
  3. stamp the build time;
  4. sign it with a local (ad-hoc) signature;
  5. copy it into `~/Library/Screen Savers`;
  6. restart the host so it loads the new code, only when no saver is showing.
  - `--app` also builds the container app. `--no-install` only builds.
- **Debugging is done through logs.**
  - You can't easily attach a debugger to Apple's host process, and the plugin has no console output.
  - Everything goes to the macOS unified log. Read it with `/usr/bin/log show --predicate 'subsystem == "com.example.pixelsaver"'`. Type the full `/usr/bin/log`, because zsh has a different built-in `log` command.
- **Docs:**
  - `TESTING.md`: how to test
  - `FINDINGS.md`: what we learned
  - `ART-GUIDE.md`: the art guidelines
  - `research/`: the evidence
  - `scripts/agents/`: the multi-agent tooling used to build the spike; not part of the product

## 8. Spike-only versus what stays

- **Spike-only, to remove later:**
  - the bouncing square;
  - the extra rendering methods and the pacing file;
  - `NotifTrace`;
  - the three candidate paths (the product keeps only Application Support);
  - most of the detailed logging.
- **The basis of the product:**
  - the plugin and container-app split;
  - the lifecycle and instance guard;
  - the Metal rendering loop;
  - the file-based shared folder.
- **What comes next:**
  - `BounceScene` becomes the scene engine (layers and sprite sheets, see `ART-GUIDE.md`);
  - the app writes `settings.json`, `ambient-state.json` and scene packs into the same folder.
