# ART-GUIDE.md: making scene mock-ups the engine can use later

This is for the pre-M1 mock designs. The scene engine doesn't exist yet. Sizes marked **PROPOSAL** are a starting point and get confirmed when the engine is built in M2.

## What you are designing
- **The saver scene** is what shows while the Mac is idle. You design this.
- **The macOS lock screen** is the password UI, and apps can't customise it. Matching it is a P2 item.
- When the user moves the mouse, the macOS lock UI appears **on top of the still-running scene**. The saver keeps rendering until the unlock succeeds (FINDINGS.md finding 15).
- **To check:** how much of the scene is still visible behind the lock UI. Keep your own clock away from where the macOS clock sits, at the top centre.

## 1. Layers and frames: you need both
- **Layers = depth.** From back to front:
  1. sky
  2. far background
  3. middle ground
  4. foreground
  5. weather overlay
  6. info overlay (clock, weather, later the next event)
- **Frames = animation over time.** These live inside a layer, **per element**: a lamp flicker, a cat's tail, drifting clouds.
- **Don't** animate the whole screen frame by frame:
  - the files get huge and use a lot of memory;
  - the scene can't react, because rain and day/night must be swappable layers.
- **Static layer:** one PNG.
- **Animated element:** its own small sprite sheet.

## 2. Canvas size and different displays (PROPOSAL)
- Pixel art only stays crisp at **whole-number scaling**: each art pixel becomes exactly 4×4, 5×5 and so on.
- The displays the saver has been tested on are very different shapes:

| Display | Pixels | Scale | Art pixels shown |
|---|---|---|---|
| 1080p monitor | 1920×1080 | ×4 | 480×270 |
| Ultrawide (S34C65xU) | 3440×1440 | ×5 | 688×288 |
| MacBook Retina | 3024×1964 | ×7 | 432×280 |
| 4K monitor | 3840×2160 | ×8 | 480×270 |
| Portrait HP | 1080×1920 | ×4 | 270×480 |

- **Draw at about 270 art pixels tall**, with these areas:
  - **Safe area of about 400×240 in the centre:** everything that matters goes here.
  - **Bleed out to about 700 wide:** extra scenery that ultrawides show and narrower screens crop.
  - **A few spare rows of sky at the top** for taller screens.
- **Portrait displays:** decide whether they show a centre crop with more sky, or get their own layout.

## 3. Reactive variants (PRD)
- **Time of day:** dawn, day, dusk and night. Use sky variants or palette swaps, plus night details such as lit windows.
- **Weather:** clear, cloud, rain and storm, as overlay layers.
  - Rain and snow can be SpriteKit particle effects, so you only draw one drop or flake.
- **Lightning:** keep it gentle. Large full-screen flashes are a photosensitivity risk.

## 4. Info overlay
- The clock (12/24 h) and weather must be readable from across the room, so leave a calm, uncluttered area for them.
- **Pixel font:** draw `0–9`, `:`, `AM`, `PM` and the weather icons as one sprite sheet.

## 5. Animation
- The saver is capped at **30 fps**. Pixel-art sprites usually animate at **8–12 fps**, and Aseprite's per-frame durations are kept on export.
- Make loops seamless.
- Mix loop lengths so the scene doesn't visibly repeat.
- Keep it calm: it's an idle screen.

## 6. Export from Aseprite
- Name layers clearly (`sky`, `bg_far`, `fg_lamp`…).
- Use **tags** for named animations (`idle`, `rain`).
- Use **File → Export Sprite Sheet**, as **PNG + JSON**, with **split layers** on.
- Every layer uses the **same canvas size, untrimmed**, so they line up with no offsets. Optimising sizes can come later.
- Keep hard pixel edges: no anti-aliasing into transparent areas.
- Keep the `.aseprite` source files. They're the master copies.

## 7. Why work this way now
- Mock-ups built as layers and sprite sheets export straight to video for the M1 validation videos.
- Later the same files become real scenes for the M2 engine, so nothing gets redrawn.
- AI is for concept drafts only. Hand-finish in Aseprite (PRD).
