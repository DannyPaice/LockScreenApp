# known-issues.md — R3 web research (sonnet, web-only)

Saved by ORCH from R3's report on 2026-11-28 (lightly condensed; all citations kept). Tags: [WEB url, date]; [OLD] = pre-Sept 2023; "(snippet)" = search snippet only, page not read; [INFERRED] = not sourced. Unfetchable: ScreenSaverMinimal source/README raw (404), cocoa-dev Sep 2024 (502).

## Headline findings
1. **macOS 27 sandbox change:** thread 839190 (Jul 2026, 27.0 b4): a container app cannot read/write the saver's plist inside `~/Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver...` ("Golden Gate"; even sudo blocked). DTS (Quinn): no reasonable way; store state "in a file that's entirely under your control (… `~/Library/Application Support/YOUR_PRODUCT_NAME`)". **Directly relevant — dev machine is 27.2.1.**
2. **Aerial v4 (May 2026) abandoned legacy .saver** for a private API; legacy-saver bugs remain unfixed.
3. **Apple DTS: legacy-API bugs won't be fixed in macOS 26** ("Don't expect improvements from the existing screen saver API"). No 27 info except #1.

## Q1. What's broken since Sonoma
**Confirmed (multiple sources):**
- `stopAnimation` never called in normal operation; each activation creates another instance that keeps running [WEB https://developer.apple.com/forums/thread/738547, Sep 2023–Jul 2024; FB13041503]. DTS: legacy API "relies on a complicated compatibility shim". Tregaskis: stopAnimation "_never_ called in normal operation"; only used by System Settings preview; "Apple's screen saver system will never terminate your screen saver process"; don't rely on animateOneFrame [WEB https://wadetregaskis.com/how-to-make-a-macos-screen-saver/ via https://mjtsai.com/blog/2025/12/10/how-to-make-a-macos-screen-saver/, Dec 2025].
- Tahoe: FB19204084 instances accumulate, "the worst bug"; sometimes macOS then refuses to launch 3rd-party savers → black screen until restart [WEB https://developer.apple.com/forums/thread/787444, Jun–Oct 2025].
- ScreenSaverMinimal README: host "stops sending proper stop messages and piles up view instances"; workaround: force process exit on willstop [WEB https://github.com/AerialScreensaver/ScreenSaverMinimal, no date].
- legacyScreenSaver (Wallpaper) 1.3–20+ GB memory after saver ends (FB13444225) [WEB discussions.apple.com/thread/255256761, /255765423 (snippet), 2023–2025].
- Multi-monitor: blank/mis-sized screens [WEB https://github.com/JohnCoates/Aerial/issues/1305, Jun 2023–May 2026] ("specific to legacy savers", alignment-dependent Apr 2026); Tahoe FB19206021 no display on secondary if any 3rd-party saver; FB17938870 WKWebView second monitor [787444].
- Tahoe System Settings: Screen Saver pane is a modal inside Wallpaper; `x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension` **no longer works**; FB18697726 two instances on preview; FB19201567 duplicate appex; **isPreview wrong on Tahoe** [787444]. glouel log: stray instance `(0,0,0,0) p: true` + real `(0,0,2560,1440) p: false` [WEB https://github.com/JohnCoates/Aerial/issues/1396, Jul 2025].
- Fast exit → relaunch/black screen: exit on willstop led to relaunch ~700 ms later → devs moved to **2 s delayed exit** [#1396, Jul 2025]; Tregaskis: killing can cause black screen if restarted quickly; Aerial #1339 (Oct 2023) rapid start/stop left saver running off-screen.
- webviewscreensaver removed exit(0) (Nov 2025) because System Settings leaked instances [#1396].

**Single source:** XIB/storyboard unarchive crash with Xcode 26 SDK (FB19580645, FB19632073) → avoid XIBs [787444]. 14.1.2 background ~20% CPU [738547].

**Gaps:** no specific source on black screen returning to lock screen; nothing on macOS 27 lifecycle/multi-monitor.

## Q2. How open-source savers handle it
Aerial `AerialView.swift` (master, no date):
```swift
DistributedNotificationCenter.default.addObserver(self,
    selector: #selector(AerialView.willStart(_:)),
    name: Notification.Name("com.apple.screensaver.willstart"), object: nil)
DistributedNotificationCenter.default.addObserver(self,
    selector: #selector(AerialView.willStop(_:)),
    name: Notification.Name("com.apple.screensaver.willstop"), object: nil)
// screenIsUnlocked observer commented out
@objc func willStop(_ aNotification: Notification) {
    ...
    if #available(macOS 14.0, *) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { exit(0) }
```
- Also `exit(0)` on sleep; `static var instanciatedViews: [AerialView]` to track piled-up views; uses `DispatchQueue.main.asyncAfter`, no Timer/animateOneFrame; isPreview heuristic `frame.width < 400 && frame.height < 300`.
- exit(0) safety: XMI "seems to do the trick" [738547, Apr 2024]; xmddmx added exit(0) to willstop, no definitive answer; Waitsnake exits only when `isPreview == false` [#1305, Jun 2024]; commenter: prefer exit(0) over NSApplication.terminate [mjtsai, Dec 2025]; Tregaskis prefers **lame-ducking** (each new instance posts a custom distributed notification; older instances neuter themselves), plus idle-timeout terminate 65 s after stopAnimation. No Apple endorsement of exit(0).
- hauxir/macos-live-screensaver: exit(0) when idle time < 1.0 and screen not locked [#1396, Oct 2025]. Brooklyn fork "forcibly quit on ss-willstop" [#1305, Sep 2025].
- Timer vs display link: no comparative source. [INFERRED] SKView has its own display link; pause it in stop handlers.

## Q3. Distributed notifications
- Still seen on Tahoe (glouel, observation) [#1396, 2025-10-18]: `com.apple.screensaver.action` (hot corner only), `.didstart`, `com.apple.screenIsLocked`, **`.willstop`**, `.didstop`, `com.apple.screenIsUnlocked`. **`.willstart` no longer sent on Tahoe.**
- willstop unreliable on Sonoma 14.1 rapid cycles [WEB https://github.com/JohnCoates/Aerial/issues/1339, 2023-10]; screenIsUnlocked sent by OS but saver process never receives it (Sonoma).
- willstop still received on Tahoe beta 4 [#1396, Jul 2025]; Tregaskis uses willstop as dismissal signal.
- Gaps: no data on didstop/screenIsLocked reliability 15–27; names are undocumented.

## Q4. Shared data app ↔ saver
- [OLD, WEB https://developer.apple.com/forums/thread/117136, 2019]: host sandboxed; writes container-only; reads outside "only on local disk and not for everything"; ScreenSaverDefaults → `.../legacyScreenSaver/Data/Library/Preferences/ByHost/`; Application Support redirected → `.../Data/Library/Application Support/Aerial`; cfprefsd rejected helper's shared-prefs read.
- [WEB https://developer.apple.com/forums/thread/839190, Jul 2026, 27.0 b4]: container `com.apple.ScreenSaver.Engine.legacyScreenSaver.x86-64`; container app can't read/write it (Golden Gate; sudo blocked; no NSAppDataUsageDescription prompt). Saver **can read** `/Library/Preferences` via `CFPreferencesCopyValue(key, bundleID, kCFPreferencesAnyUser, kCFPreferencesAnyHost)`. **`/Users/Shared/com.example` worked** for XMI ("not very elegant"). DTS: try real home dir path; "the screen saver sandbox might still block that access" (untested). Process "is still sandboxed … just not so tightly that it can't access files on disk". FB24013514.
- ScreenSaverDefaults recommended over UserDefaults [WEB https://developer.apple.com/documentation/screensaver/screensaverdefaults (snippet)].
- Contradiction: Application Support redirection with vs without `Library/` (2019 vs 2026).
- Gaps: no confirmation for 27.2.x; app groups for legacy saver unsupported per DTS.

## Q5. Install / reload / trigger
- Copy `.saver` to `~/Library/Screen Savers`, kill `legacyScreenSaver`; first run after copy triggers bundle verification, may show black screen briefly; use hot corner for full tests [Tregaskis, Dec 2025].
- Sonoma caching: old versions persist until reboot; DTS 5-step clear (select other saver → preview → escape → delete yours → relaunch System Settings) then kill host; DTS develops with a debug host app loading the bundle via `Bundle(url:)`/`principalClass`/`init(frame:isPreview:)` [WEB https://developer.apple.com/forums/thread/745327, Jan 2024].
- `killall legacyScreenSaver` as recovery [WEB https://codeberg.org/mistlight/macOS-screensaver-guard (snippet)].
- Triggers (unverified on 15–27): `open -a /System/Library/CoreServices/ScreenSaverEngine.app` (snippets); AppleScript `tell application "System Events" to start current screen saver` [keyboardmaestro wiki (snippet)].

## Q6. Code signing
- "Xcode doesn't support signing screen savers" — sign on CLI; notarize via DMG/zip then staple [Tregaskis, Dec 2025]; [OLD 110426] hardened runtime `-o runtime --timestamp`.
- Quarantine via zip download triggers Gatekeeper; `xattr -rc` suggested [jamf (snippet)].
- Gap: no source on ad-hoc/unsigned local builds on 14–27. [INFERRED] locally built unquarantined bundle shouldn't hit Gatekeeper.

## Q7. Require password
- `sudo sysadminctl -screenLock immediate -password <admin pw>`; profile keys `com.apple.screensaver` `askForPassword`/`askForPasswordDelay` [CIS Sonoma v1.1.0 via tenable; CIS Sequoia + DISA STIG V-268421, 2025-05-05]. Direct plist edits didn't work 14.5/15.3.1 (snippet). Setting greyed out on some Sequoia installs (iPhone Mirroring) (snippets). `-password -` stdin form unverified. Nothing for 26/27.

## Contradictions
1. willstop: unreliable on 14.1 rapid cycles vs received on Tahoe b4 → usable but not sufficient alone.
2. screenIsUnlocked: suggested vs never received by saver.
3. exit(0) vs terminate vs lame-duck vs 2 s delay.
4. isPreview "fixed in Ventura" vs wrong again Sonoma–Tahoe.
5. Multi-monitor fixed 15.3 vs still failing Apr 2026.
6. Application Support redirection path layout.
7. Shared prefs: different directions of the same problem.
8. Aerial "all fixed in V4" — but via private API, not legacy.

## Recommended workarounds (R3)
1. Lame-duck all but newest instance (custom distributed notification on init) [Tregaskis; Aerial instanciatedViews].
2. willstop → pause SKView immediately, then optional exit(0) after ~2 s behind a flag (measured experiment); add didstop + sleep as backups [Aerial; #1396; #1305].
3. Own-timer watchdog (idle/lock aware), not animateOneFrame [hauxir; Tregaskis].
4. Log instance #, PID, frame, isPreview at init [#1396; FB18697726].
5. Detect preview by frame size / window level as well as isPreview.
6. Don't share via the container on 27; test `/Users/Shared/...`, real-home `~/Library/Application Support/<product>`, `/Library/Preferences` AnyUser [839190].
7. Debug host app for fast iteration (DTS 745327; ScreenSaverMinimal SaverTest); real flow for lifecycle tests.
8. No XIBs/storyboards.
9. Black screens: detect and document; include kill + restart recovery in test plan.
10. Test ad-hoc signing + `xattr` locally.
11. Verify CLI triggers and `sysadminctl -screenLock` on 27.2.1.
12. Appex-based saver is the future path, not for this spike.
