# api-facts.md — R1 SDK fact-check (sonnet, read-only)

Saved by ORCH from R1's report on 2026-11-28. Tags: [LOCAL path:line] / [LOCAL cmd: ...] = observed; [INFERRED] = not verified; [NOT FOUND] = searched, absent.

`$SDK` = `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk` [LOCAL cmd: xcrun --show-sdk-path]. `SS.h` = `$SDK/System/Library/Frameworks/ScreenSaver.framework/Headers/ScreenSaverView.h`. `SK/` = `$SDK/System/Library/Frameworks/SpriteKit.framework/Headers/`. `FND/` = Foundation headers. `QC/` = QuartzCore headers.

## 1. ScreenSaver.framework

Headers: ScreenSaver.apinotes, ScreenSaver.h, ScreenSaverDefaults.h, ScreenSaverView.h. Only availability macros: `API_UNAVAILABLE_BEGIN(ios, tvos, watchos)` [LOCAL SS.h:10, :287]. No API_AVAILABLE / API_DEPRECATED anywhere — nothing deprecated or new in this SDK [LOCAL cmd: grep -n "API_\|NS_SWIFT\|NS_DEPRECATED" Headers/*.h].

```objc
@interface ScreenSaverView : NSView                                   // SS.h:33
+ (NSBackingStoreType)backingStoreType;                               // SS.h:52
+ (BOOL)performGammaFade;                                             // SS.h:65
- (nullable instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)isPreview NS_DESIGNATED_INITIALIZER;  // SS.h:84
@property (NS_NONATOMIC_IOSONLY) NSTimeInterval animationTimeInterval;   // SS.h:90
- (void)startAnimation;                                               // SS.h:105
- (void)stopAnimation;                                                // SS.h:121
@property (NS_NONATOMIC_IOSONLY, getter=isAnimating, readonly) BOOL animating;   // SS.h:136
- (void)drawRect:(NSRect)rect;                                        // SS.h:151
- (void)animateOneFrame;                                              // SS.h:167
@property (readonly) BOOL hasConfigureSheet;                          // SS.h:177
@property (readonly, strong) NSWindow * _Nullable configureSheet;     // SS.h:192
@property (NS_NONATOMIC_IOSONLY, getter=isPreview, readonly) BOOL preview;   // SS.h:~204
```
- Ivars include `NSTimer *_animationTimer; NSTimeInterval _timeInterval; BOOL _isPreview;` [LOCAL SS.h:36-38] — the base class runs its own NSTimer.
- `ScreenSaverDefaults : NSUserDefaults`, `+defaultsForModuleWithName:` [LOCAL ScreenSaverDefaults.h:27, :42].
- Header doc: startAnimation/stopAnimation called "only once"; overrides "must call the inherited implementation at some point" [LOCAL SS.h:94-100, :109-115]. animateOneFrame default does nothing [SS.h:157-162]. drawRect default draws black [SS.h:143]. initWithFrame:isPreview: is designated + nullable [SS.h:74-84].
- Swift names: apinotes only set `SwiftImportAsAccessors` for hasConfigureSheet/configureSheet [LOCAL ScreenSaver.apinotes:1-10]. No swiftinterface. [INFERRED] `override init?(frame: NSRect, isPreview: Bool)`, `override var hasConfigureSheet: Bool { false }`, `startAnimation()`, `stopAnimation()`, `animationTimeInterval`, `isPreview`. **Must be confirmed by compiler.**

## 2. SpriteKit

```objc
SK_EXPORT @interface SKView : NSView <NSSecureCoding>                 // SK/SKView.h:36
@property (nonatomic, getter = isPaused) BOOL paused;                 // :43
@property (nonatomic) BOOL showsFPS;                                  // :48
@property (nonatomic) BOOL allowsTransparency ... macos(10.10);       // :65 (defaults NO, :61-64)
@property (nonatomic) BOOL ignoresSiblingOrder;                       // :76
@property (nonatomic) NSInteger preferredFramesPerSecond ... macos(10.12);  // :84 ("Actual rate maybe be limited by hardware")
@property (nonatomic, weak, nullable) NSObject<SKViewDelegate> *delegate ... macos(10.12);   // :92
- (void)presentScene:(nullable SKScene *)scene;                       // :110
@protocol SKViewDelegate - (BOOL)view:(SKView *)view shouldRenderAtTime:(NSTimeInterval)time;  // :162-168
```
- `frameInterval`, `preferredFrameRate` deprecated [LOCAL SK/SKView.h].
- **No public manual step/render API on SKView** [NOT FOUND]. Controls: `isPaused`, `preferredFramesPerSecond`, delegate `shouldRenderAtTime:`. `SKRenderer` (macOS 10.13, needs own Metal view) is the manual path [LOCAL SK/SKRenderer.h:21-60].
- SKScene: `update:(NSTimeInterval)` once per frame [SK/SKScene.h:116], `initWithSize:` [:50], `scaleMode` [:63].
- SKLabelNode: `initWithFontNamed:` [SK/SKLabelNode.h:35], `text` [:56], `fontSize` [:58].

## 3. Foundation / os

NSDistributedNotificationCenter [LOCAL FND/NSDistributedNotificationCenter.h]:
- `addObserver:selector:name:object:suspensionBehavior:` [:100]; 4-arg variant uses Coalesce [:134, :141]; `removeObserver:name:object:` [:168]; `suspended` [:130].
- Observer **not retained** — remove before releasing [:92]. Delivered on main thread via run loop; **latency unbounded, may be dropped** when queue fills [:62-66].
- Swift name `DistributedNotificationCenter.default()` [:31, :51, :62].

os.Logger: `@available(macOS 11.0, ...) public struct Logger { init(subsystem:category:) }` [LOCAL $SDK/usr/lib/swift/os.swiftmodule/arm64e-apple-macos.swiftinterface:1623-1631]. Swift 6.4.2, target macos27.2.

## 4. Display link

- `NSView.displayLink(target:selector:)` — `API_AVAILABLE(macos(14.0))` [LOCAL AppKit NSView.h:655-662]. "If the view is hidden, or not on any display, the callback will not be invoked." [:658]. Also on NSWindow [NSWindow.h:825], NSScreen [NSScreen.h:141].
- CADisplayLink macOS 14.0 [LOCAL QC/CADisplayLink.h:17-21]; `+displayLinkWithTarget:selector:` unavailable on macOS [:33-34]; `preferredFramesPerSecond` deprecated → `preferredFrameRateRange` [:88-89, :100]; `addToRunLoop:forMode:`, `invalidate`, `paused`.
- CVDisplayLink deprecated macOS 15 [LOCAL CoreVideo CVDisplayLink.h:51].

## 5. Reference: FlipClock_Classic.saver

- Info.plist: BNDL, NSPrincipalClass=MacScreenSaverView, CFBundleIdentifier=com.cuilingshi.flipclock.screensaver, LSMinimumSystemVersion=10.12, built with Xcode 15 / macosx14.0 SDK [LOCAL cmd: plutil -p].
- Universal `x86_64 arm64` [LOCAL cmd: lipo -info]. Obj-C only, links ScreenSaver/AppKit/QuartzCore, no SpriteKit/Swift [LOCAL cmd: otool -L].
- Developer ID signed (Team 7C932YH3N4), **no hardened runtime** (flags=0x0), **no entitlements** [LOCAL cmd: codesign -dv --entitlements -].
- No `willstop` / `com.apple.screensaver.*` / Containers path literals [LOCAL cmd: strings | grep]; has `fetchScreenSaverUserDefaults`, defaults domain `com.liancun.flipclockscreensaver`, an NSNotification block.

## 6. legacyScreenSaver host

- `/System/Library/Frameworks/ScreenSaver.framework/PlugIns/legacyScreenSaver.appex` and `legacyScreenSaver-x86_64.appex` [LOCAL cmd: find].
- arm64e appex: lipo `x86_64 arm64e arm64e.x1`; Info.plist: CFBundleIdentifier=com.apple.ScreenSaver.Engine.legacyScreenSaver, XPC!, NSExtensionPointIdentifier=com.apple.screensaver, NSExtensionPrincipalClass=LegacyController, ScreenSaverViewControllerClass=LegacyViewController, **SSENeedsAnimationTimer=true**, SSEHasConfigureSheet=true, LSMinimumSystemVersion=27.2 [LOCAL cmd: plutil -p].
- Notification strings in dyld shared cache: `com.apple.screensaver.didstart`, `com.apple.screensaver.didstop`, `com.apple.screenIsLocked`, `com.apple.screenIsUnlocked` [LOCAL cmd: grep -a -o dyld_shared_cache_arm64e*].
- **`com.apple.screensaver.willstop` NOT FOUND** locally (shared cache, headers, host binary) [NOT FOUND]. May be sent by another process or built at runtime.

## Implications for the spike (R1)
1. Override `init?(frame:isPreview:)`; build SKView in init.
2. Base class runs its own NSTimer [SS.h:36, :90]; call super in start/stop as documented, keep `animateOneFrame` empty.
3. SKView drives its own loop — use `preferredFramesPerSecond = 30` + `isPaused` as start/stop; no manual step API.
4. `ignoresSiblingOrder = true`; SKLabelNode for text.
5. `NSView.displayLink` exists from macOS 14 (matches target); doesn't fire off-screen. NSTimer at 30 fps is the simpler fallback. CVDisplayLink deprecated.
6. Distributed notifications can be delayed/dropped → don't rely on willstop alone; also stop in `stopAnimation`; remove observer (unretained).
7. **Log all received screensaver notification names at runtime** to confirm willstop exists on macOS 27.2.
8. os.Logger OK on macOS 14.
9. Build universal (arm64 + x86_64) like FlipClock; no entitlements needed in the saver.
10. `SSENeedsAnimationTimer=true` [INFERRED meaning] — test whether skipping super.startAnimation breaks the host.

## Open / unverified
- Swift-imported names (compile to confirm).
- Existence of `com.apple.screensaver.willstop` on 27.2 — verify by runtime logging (observe name=nil, filter `com.apple.screensaver.*`).
- NSView.displayLink behaviour inside the legacyScreenSaver XPC host and in preview.
- Whether SKView honours preferredFramesPerSecond inside the host.
