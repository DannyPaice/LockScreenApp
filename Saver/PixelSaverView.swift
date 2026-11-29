// Saver/PixelSaverView.swift
// Principal class of PixelSaver.saver (Info.plist NSPrincipalClass = PixelSaver.PixelSaverView).
// It implements the Contract §4 lifecycle: render, heartbeat, instance guard (lame-duck), stop signals, teardown.
//
// Terms for Java/Python readers:
// - "Principal class": the class the host instantiates after loading the bundle (like a plugin's entry point
//   named in a manifest). The host calls init(frame:isPreview:), then startAnimation()/stopAnimation().
// - `@objc` exposes a method to the Objective-C runtime so it can be called by name through a
//   "selector" (`#selector(...)`, roughly a method reference resolved by name at runtime, like reflection).
// - `[weak self]` in a closure captures `self` without keeping it alive, avoiding a retain cycle
//   (Swift uses reference counting, not a tracing GC, so cycles leak).
//
// Lifecycle states:
//   active     : render view attached (a MetalSceneView for pacing `dl`, the default since Contract A12; an SKView
//                for the v0/v6/v30 experiments or when there is no Metal device), heartbeat timer running, active
//                observers registered. The pacing variant is re-read from the pacing file at every activation
//                (Pacing.swift); a missing or unknown file means `dl`.
//   torn down  : none of the above. A normal stop (willstop, stopAnimation, …) can be restarted
//                by a later startAnimation() (System Settings preview does start/stop repeatedly).
//   lame duck  : torn down PERMANENTLY because a newer instance started. Never restarts.
//   deferred   : started, but the bounds are < 50 pt on a side (Contract A10). The host creates preview views
//                at 0×0 and sizes them later, so "too small" is re-checked on every resize (setFrameSize):
//                the instance activates as soon as it is started AND ≥ 50 pt. One that never grows stays inert
//                (no SKView, heartbeat or render observers) and stops the base-class timer it was given (A2).
//
// Observers come in two sets (fix 4, should-fix (b)):
//   stop set   : willstop, didstop, willSleep. Registered when the host STARTS us (isStarted = true) and removed when
//                isStarted clears, so a deferred (started, too small) instance still hears its stop signals and a
//                later resize can't revive it.
//   active set : willstart, didstart, screenIsLocked, screenIsUnlocked (log only) and newInstance. Registered in
//                activate(), removed in teardown. The window observers (didChangeScreen, and the log-only
//                didChangeOcclusionState, A13.3) also live exactly while active.

import ScreenSaver
import SpriteKit

final class PixelSaverView: ScreenSaverView {

    // MARK: - Notification names (all observed explicitly; never `name: nil`)

    private enum Names {
        static let willStop = Notification.Name("com.apple.screensaver.willstop")
        static let didStop = Notification.Name("com.apple.screensaver.didstop")
        static let willStart = Notification.Name("com.apple.screensaver.willstart")
        static let didStart = Notification.Name("com.apple.screensaver.didstart")
        static let screenLocked = Notification.Name("com.apple.screenIsLocked")
        static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")
        static let newInstance = Notification.Name("com.example.pixelsaver.newInstance")
    }

    /// Why a teardown happened. Only the lame-duck triggers are permanent.
    private enum Trigger: String {
        case willstop, didstop, screenIsLocked, stopAnimation, windowNil, willSleep
        case tooSmall // A10: resized below 50 pt while active; stays started
        case lameDuckRegistry, lameDuckDistributed

        var makesLameDuck: Bool { self == .lameDuckRegistry || self == .lameDuckDistributed }
    }

    /// Contract §4 A4: com.apple.screenIsLocked is LOG-ONLY. With "Require password: Immediately" the lock can
    /// engage as the saver starts, and tearing down then would leave the screen black for the whole session.
    /// The code path stays behind this switch so Goal 2 can flip it if the host ever needs it.
    private static let tearDownOnScreenLock = false

    /// The frame-rate cap (CLAUDE.md, Contract A1/A11). Every target rate is ≤ 30.
    private static let fpsCap = 30
    /// A11: the lowest rate the "common cadence" rule may pick before falling back to per-display rates.
    private static let minCommonFPS = 15
    /// A10: an instance smaller than this (on either side) doesn't render. Re-evaluated on every resize.
    private static let minSide: CGFloat = 50

    private static let stopNames = [Names.willStop, Names.didStop]
    private static let activeNames = [Names.willStart, Names.didStart, Names.screenLocked, Names.screenUnlocked,
                                      Names.newInstance]

    // MARK: - State

    // `let` = constant (like Java `final`); `var` = mutable.
    let instanceID = UUID()
    private(set) var sequence = 0              // creation order in this process; set in init
    /// A10: true between the host's startAnimation() and the next stop/teardown. A started instance that is
    /// too small waits (deferred) and activates on the resize that makes it ≥ 50 pt. This is our own flag, not
    /// `isAnimating`: A2 stops the base-class timer of a deferred instance, which makes isAnimating false.
    private(set) var isStarted = false
    private(set) var isActive = false
    private(set) var isLameDuck = false

    // Optionals (`?`): nil whenever the instance is not active. Exactly one of skView / metalView is set while active.
    private var skView: SKView?
    private var metalView: MetalSceneView?     // pacing `dl` only: our own display link + SKRenderer
    private var scene: BounceScene?
    /// Goal 3: reads the shared JSON on activation and every 5 s (heartbeat). Exists only while active.
    private var sharedReader: SharedReader?
    private var agentReader: AgentStatusReader?   // PROTOTYPE agent-status: 1 s poll from the heartbeat
    /// The pacing variant read at the last activate() (Pacing.swift). Decides the render path and frame-rate rule.
    private(set) var pacing: PacingVariant = .defaultVariant
    private var stopObserversRegistered = false // the stop set (see the header comment)
    private weak var occlusionWindow: NSWindow? // window whose didChangeOcclusionState we log (active only, A13.3)
    private var heartbeat: Timer?
    private var tick = 0
    private(set) var fpsTarget = 0             // frame rate we aim for (A11); the heartbeat's fps should equal it
    private(set) var fpsRequested = 0          // value given to skView.preferredFramesPerSecond to get fpsTarget
    /// The display this instance rendered on, recorded when it activated (A3). The registry and the distributed
    /// newInstance match on this, so a stale view that has since left its window still counts for its display.
    private(set) var activeDisplayKey: String?
    /// Unix epoch in milliseconds when this instance last activated (A7). Cross-process newInstance posts are
    /// ordered by this: only a post that activated LATER than us on the same display lame-ducks us.
    /// `Int64` is Java's `long`. Set in activate(), so a restart after a normal stop gets a fresh time.
    private(set) var activatedAtMs: Int64 = 0
    private weak var observedWindow: NSWindow?  // window whose didChangeScreen we observe while active (A1/A11)
    private var isStoppingSuper = false        // re-entrancy guard around super.stopAnimation() in teardown (A2)

    private var shortID: String { String(instanceID.uuidString.prefix(8)) }

    /// A10: too small to render right now. Computed from the CURRENT bounds, so it changes when the host resizes us.
    var isTooSmall: Bool { bounds.width < Self.minSide || bounds.height < Self.minSide }

    private var sizeString: String { "\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))" }

    private static var buildStamp: String {
        // `as? String` is a safe cast that yields nil on mismatch; `??` supplies a default (like Optional.orElse).
        Bundle(for: PixelSaverView.self).object(forInfoDictionaryKey: "PixelSaverBuildStamp") as? String ?? "unknown"
    }

    // MARK: - Init

    // `init?` is a failable initialiser: it may return nil (the ScreenSaverView designated init is nullable).
    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1.0 / 30
        sequence = InstanceRegistry.register(self)

        Log.lifecycle.notice("""
            init id=\(self.shortID, privacy: .public) uuid=\(self.instanceID.uuidString, privacy: .public) \
            seq=\(self.sequence, privacy: .public) pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public) \
            frame=\(NSStringFromRect(frame), privacy: .public) isPreview=\(isPreview, privacy: .public) \
            host=\(Bundle.main.bundleIdentifier ?? "nil", privacy: .public) build=\(Self.buildStamp, privacy: .public) \
            live=\(InstanceRegistry.liveCount, privacy: .public) (live includes this instance)
            """)
        if isTooSmall {
            // A10: NOT permanent. System Settings creates its preview at 0×0 and sizes it later (goal1-results.md).
            Log.lifecycle.notice("tooSmall at init id=\(self.shortID, privacy: .public) frame=\(NSStringFromRect(frame), privacy: .public): will activate once started and ≥ 50 pt (re-checked on every resize)")
        }
    }

    // Required by NSView for loading from a nib/archive. We never do that (no XIBs), but Swift demands it.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        // deinit is not main-actor isolated, so touch only thread-safe things here: the observer centres
        // and the immutable instanceID. If this line never appears, the host is keeping instances alive.
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self) // NSWindow.didChangeScreen (A1) + didChangeOcclusionState (fix 4)
        Log.lifecycle.notice("deinit id=\(String(self.instanceID.uuidString.prefix(8)), privacy: .public)")
    }

    // MARK: - ScreenSaverView overrides

    override var hasConfigureSheet: Bool { false }

    override func animateOneFrame() {
        // Intentionally empty (CLAUDE.md hard rule). Our display link (dl) or SpriteKit's own loop animates.
    }

    override func startAnimation() {
        super.startAnimation() // header: overrides must call the inherited implementation
        Log.lifecycle.notice("start id=\(self.shortID, privacy: .public) isPreview=\(self.isPreview, privacy: .public) size=\(self.sizeString, privacy: .public) tooSmall=\(self.isTooSmall, privacy: .public) lameDuck=\(self.isLameDuck, privacy: .public) active=\(self.isActive, privacy: .public) displayKey=\(self.currentDisplayKey, privacy: .public) live=\(InstanceRegistry.liveCount, privacy: .public)")
        if isLameDuck {
            // A2: super.startAnimation() just started the base-class NSTimer, which retains this view (SS.h:36).
            // A lame duck never renders again, so stop that timer at once or the view can never be released.
            stopSuperAnimationIfNeeded(reason: "lameDuck")
            Log.lifecycle.notice("start id=\(self.shortID, privacy: .public) ignored (lame duck) isAnimating=\(self.isAnimating, privacy: .public)")
            return
        }
        guard !isActive else {
            Log.lifecycle.notice("start id=\(self.shortID, privacy: .public) ignored (already active)")
            return
        }
        isStarted = true
        addStopObservers() // should-fix (b): a deferred instance must hear willstop/didstop/willSleep too
        if isTooSmall {
            // A10: wait for a resize. A2 still applies: release the base-class timer while we wait (and for good,
            // if the view never grows). activateIfReady(…) restarts it when the instance really activates.
            stopSuperAnimationIfNeeded(reason: "deferred")
            Log.lifecycle.notice("deferred tooSmall id=\(self.shortID, privacy: .public) size=\(self.sizeString, privacy: .public) (start) isAnimating=\(self.isAnimating, privacy: .public)")
            return
        }
        NotifTrace.shared.installIfNeeded() // process-wide log-only trace + experimental exit (NotifTrace.swift)
        activate()
    }

    override func stopAnimation() {
        super.stopAnimation()
        Log.lifecycle.notice("stop id=\(self.shortID, privacy: .public) via stopAnimation()")
        teardown(trigger: .stopAnimation)
    }

    /// A10: the resize hook. NSView's `frame` setter and autoresizing both go through setFrameSize(_:), so this
    /// one override sees every size change (resizeSubviews(withOldSize:) is called from inside it, so overriding
    /// both would double-trigger). AppKit may call it during super.init; `isStarted` is false then, so it only logs.
    override func setFrameSize(_ newSize: NSSize) {
        let oldSize = frame.size
        super.setFrameSize(newSize)
        guard newSize != oldSize else { return }
        Log.lifecycle.notice("resize id=\(self.shortID, privacy: .public) old=\(NSStringFromSize(oldSize), privacy: .public) new=\(NSStringFromSize(newSize), privacy: .public) started=\(self.isStarted, privacy: .public) active=\(self.isActive, privacy: .public) lameDuck=\(self.isLameDuck, privacy: .public) tooSmall=\(self.isTooSmall, privacy: .public)")
        if isActive && isTooSmall {
            // Shrunk below 50 pt while rendering: drop the SKView but stay started, so growing again reactivates.
            Log.lifecycle.notice("deferred tooSmall id=\(self.shortID, privacy: .public) size=\(self.sizeString, privacy: .public) (resize)")
            teardown(trigger: .tooSmall)
        } else if isStarted && !isActive && !isLameDuck && !isTooSmall {
            // Started earlier while too small; now big enough. The display key uses the CURRENT bounds (A8).
            Log.lifecycle.notice("activate on resize id=\(self.shortID, privacy: .public) size=\(self.sizeString, privacy: .public)")
            super.startAnimation() // undo the A2 stop from the deferred start: an active instance looks normal
            NotifTrace.shared.installIfNeeded()
            activate()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            Log.lifecycle.notice("notif viewDidMoveToWindow id=\(self.shortID, privacy: .public) window=nil")
            observeOcclusion(of: nil)
            teardown(trigger: .windowNil)
        } else {
            Log.lifecycle.notice("notif viewDidMoveToWindow id=\(self.shortID, privacy: .public) window=attached displayKey=\(self.currentDisplayKey, privacy: .public) active=\(self.isActive, privacy: .public) tooSmall=\(self.isTooSmall, privacy: .public) \(self.windowDiagnostics, privacy: .public)")
            // A9/A13.3: only an active instance observes its window (screen changes and the log-only occlusion
            // trace); an inert one registers nothing. An active view that moves to another window follows it.
            if isActive {
                observeScreenChanges(of: window)
                observeOcclusion(of: window)
                Self.applyFrameRateToAll(reason: "viewDidMoveToWindow")
            }
        }
    }

    // MARK: - Frame rate (A1 → A11) and display key (A3, A8)
    //
    // A11, measured in B2's harness (research/fps-experiment.md), with a 100 Hz and a 60 Hz display in ONE process:
    // - SpriteKit doesn't treat preferredFramesPerSecond as an exact rate. On its own, a view renders a frame on
    //   the first vsync at least 0.75/preferred seconds after the previous one. That rule fits all 17 measured
    //   points: on 100 Hz, 20 → 25.0, 25 → 29.5 (uneven 30/40 ms), 30 → 33.2; on 60 Hz, 20 → 20, 25/30/33 → 30.
    // - When the two displays' views are NOT on a shared cadence, the 100 Hz view stalls: frame intervals of
    //   40–620 ms, jitter 38–86 ms, 15–20 fps. Two views at 20 fps on a shared 50 ms grid (100/5 = 60/3) gave
    //   20.0 / 20.0 fps, jitter < 1 ms, p95 ≈ 51.6 ms.
    // So: every active instance in the process uses the same target rate r, the largest r ≤ 30 that divides
    // every active screen's refresh rate (60+100 → 20, 60 alone → 30, 100 alone → 25). Each view then requests
    // the preferredFramesPerSecond that makes SpriteKit render exactly every (screenMax / r)-th vsync.

    /// The largest rate r in minCommonFPS…30 that divides every value in `maxes` (each frame then lasts a whole
    /// number of refreshes on every display, and all displays share one frame grid). nil if none exists.
    static func commonFrameRate(forScreenMaxes maxes: [Int]) -> Int? {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) } // nested function, like a local lambda
        let g = maxes.map { $0 > 0 ? $0 : 60 }.reduce(0, gcd)
        guard g > 0 else { return nil }
        // stride(from:through:by:) is Python's range(30, 14, -1); `where` filters the loop.
        for r in stride(from: fpsCap, through: minCommonFPS, by: -1) where g % r == 0 { return r }
        return nil
    }

    /// The preferredFramesPerSecond that makes SpriteKit render every n-th vsync (n = screenMax / target), using
    /// the measured "render once ≥ 0.75/preferred has passed" rule. It aims for the middle of the valid band
    /// [0.75·max/n, 0.75·max/(n−1)), i.e. 0.75·max/(n − 0.5): 100 Hz → 20 fps: 17; 100 Hz → 25: 21; 60 Hz → 20: 18;
    /// 60 Hz → 30: 30. Never above 30 for a target ≤ 30.
    static func requestedFPS(forTarget target: Int, screenMax: Int) -> Int {
        let n = max(1, screenMax / max(target, 1)) // vsyncs per rendered frame
        return Int((0.75 * Double(screenMax) / (Double(n) - 0.5)).rounded())
    }

    /// A1 (kept as the last fallback, for a refresh rate with no divisor in 15…30, e.g. 59): max / ceil(max / 30).
    static func frameRate(forScreenMax maxFPS: Int) -> Int {
        let screenMax = maxFPS > 0 ? maxFPS : 60
        let divisor = (screenMax + fpsCap - 1) / fpsCap // integer ceil(screenMax / 30)
        return screenMax / divisor
    }

    /// The screen's refresh rate. `?.` chains to nil if there's no window/screen. Should-fix (a): a value ≤ 0
    /// (seen on some virtual displays) is treated as 60, like a missing screen.
    private var screenMaxFPS: Int {
        let reported = window?.screen?.maximumFramesPerSecond ?? 60
        return reported > 0 ? reported : 60
    }

    /// Re-applies the rate to every active instance in the process. Called whenever the set of active instances
    /// or their screens changes (activate, teardown, window/screen change), because the rule is process-wide.
    private static func applyFrameRateToAll(reason: String) {
        for view in InstanceRegistry.activeInstances { view.applyFrameRate(reason: reason) }
    }

    /// Sets the SKView's frame rate from this instance's pacing variant. No-op while not rendering through an SKView
    /// (pacing `dl` paces itself in MetalSceneView). Logs only when the values change.
    ///   v0  : per-display A1 rule, max / ceil(max / 30): 25 on 100 Hz, 30 on 60 Hz (the first host build).
    ///   v6  : A11 common cadence across the active v6 instances (100 + 60 Hz → 20), falling back to own/A1.
    ///   v30 : 30 everywhere.
    /// Should-fix (a): `requested` is clamped to ≤ 30 in every variant.
    private func applyFrameRate(reason: String) {
        guard let skView else { return }
        let mine = screenMaxFPS
        var screens: [Int] = []
        var target: Int, requested: Int, rule: String
        switch pacing {
        case .v0, .dl, .dl2: // dl/dl2 never have an skView; listed so the switch is exhaustive (Swift requires that)
            target = Self.frameRate(forScreenMax: mine)
            (requested, rule) = (target, "v0-a1")
        case .v30:
            (target, requested, rule) = (Self.fpsCap, Self.fpsCap, "v30")
        case .v6:
            screens = InstanceRegistry.activeInstances.filter { $0.pacing == .v6 }.map { $0.screenMaxFPS }
            if let common = Self.commonFrameRate(forScreenMaxes: screens) {
                (target, rule) = (common, "common")                      // shared grid across all active displays
                requested = Self.requestedFPS(forTarget: target, screenMax: mine)
            } else if let own = Self.commonFrameRate(forScreenMaxes: [mine]) {
                (target, rule) = (own, "own")                            // no shared grid ≥ 15: pace this display alone
                requested = Self.requestedFPS(forTarget: target, screenMax: mine)
            } else {
                (target, rule) = (Self.frameRate(forScreenMax: mine), "a1") // odd refresh rate: the old A1 rule
                requested = target
            }
        }
        requested = min(max(requested, 1), Self.fpsCap)
        skView.preferredFramesPerSecond = requested
        let (oldTarget, oldRequested) = (fpsTarget, fpsRequested) // a tuple, like a Python tuple
        (fpsTarget, fpsRequested) = (target, requested)
        if isActive { activeDisplayKey = currentDisplayKey } // follows the view if its window changes screen
        guard target != oldTarget || requested != oldRequested else { return }
        Log.render.notice("fps target=\(target, privacy: .public) requested=\(requested, privacy: .public) rule=\(rule, privacy: .public) pacing=\(self.pacing.rawValue, privacy: .public) screenMax=\(mine, privacy: .public) activeScreenMaxes=\(screens.map(String.init).joined(separator: ","), privacy: .public) id=\(self.shortID, privacy: .public) reason=\(reason, privacy: .public) was=\(oldTarget, privacy: .public)/\(oldRequested, privacy: .public) screen=\(self.window?.screen?.localizedName ?? "nil", privacy: .public) displayKey=\(self.currentDisplayKey, privacy: .public)")
    }

    /// A8: `"<CGDirectDisplayID>:<W>x<H>"`, with W and H the view's bounds in whole points, e.g. "2:3440x1440".
    /// Without a screen it is `"nil:<W>x<H>"`. The size is part of the key because the System Settings preview
    /// sits on the same display as the real saver but is much smaller; the two must not lame-duck each other.
    /// The ID comes from deviceDescription["NSScreenNumber"] (NSScreen.CGDirectDisplayID needs macOS 26; we target 14).
    var currentDisplayKey: String {
        let size = "\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))"
        if let number = window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return "\(CGDirectDisplayID(number.uint32Value)):\(size)"
        }
        return "nil:\(size)"
    }

    /// The key used for lame-duck matching: where it rendered, or where it is now if it never rendered.
    var matchDisplayKey: String { activeDisplayKey ?? currentDisplayKey }

    /// Observes NSWindow.didChangeScreenNotification for `newWindow` only (and stops observing the old window).
    /// Active instances only (A9): activate() starts it, teardown passes nil, viewDidMoveToWindow follows a new window.
    private func observeScreenChanges(of newWindow: NSWindow?) {
        guard newWindow !== observedWindow else { return }
        let nc = NotificationCenter.default
        if let old = observedWindow {
            nc.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: old)
        }
        if let newWindow {
            nc.addObserver(self, selector: #selector(onWindowDidChangeScreen(_:)),
                           name: NSWindow.didChangeScreenNotification, object: newWindow)
        }
        observedWindow = newWindow
    }

    @objc private func onWindowDidChangeScreen(_ note: Notification) {
        Log.lifecycle.notice("notif didChangeScreen id=\(self.shortID, privacy: .public) active=\(self.isActive, privacy: .public) displayKey=\(self.currentDisplayKey, privacy: .public)")
        Self.applyFrameRateToAll(reason: "didChangeScreen") // another display's rate may change too (A11)
        if let metalView { fpsTarget = metalView.refreshGate(reason: "didChangeScreen") } // dl: gate follows the new screen
        if isActive { activeDisplayKey = currentDisplayKey }
    }

    // MARK: - Window diagnostics (fix 4: is the saver window covered at start? e.g. by the lock shield)

    /// `occlusionVisible=… occlusionRaw=… windowLevel=… keyWindow=… onActiveSpace=…` for the current window.
    /// NSWindow.h:638 occlusionState, :189 NSWindowOcclusionStateVisible, :436 keyWindow, :544 onActiveSpace.
    private var windowDiagnostics: String {
        guard let window else { return "occlusionVisible=nil occlusionRaw=nil windowLevel=nil keyWindow=nil onActiveSpace=nil" }
        let state = window.occlusionState
        return "occlusionVisible=\(state.contains(.visible)) occlusionRaw=\(state.rawValue) windowLevel=\(window.level.rawValue) keyWindow=\(window.isKeyWindow) onActiveSpace=\(window.isOnActiveSpace)"
    }

    /// Log-only observer of NSWindow.didChangeOcclusionStateNotification (NSWindow.h:985) for `newWindow`.
    /// A13.3: registered only while active (activate() / a window change while active), removed in teardown.
    private func observeOcclusion(of newWindow: NSWindow?) {
        guard newWindow !== occlusionWindow else { return }
        let nc = NotificationCenter.default
        if let old = occlusionWindow {
            nc.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: old)
        }
        if let newWindow {
            nc.addObserver(self, selector: #selector(onOcclusionChange(_:)),
                           name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
        }
        occlusionWindow = newWindow
    }

    @objc private func onOcclusionChange(_ note: Notification) {
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        let sinceActivate = activatedAtMs > 0 && isActive ? nowMs - activatedAtMs : -1
        Log.render.notice("notif occlusion id=\(self.shortID, privacy: .public) atMs=\(nowMs, privacy: .public) sinceActivateMs=\(sinceActivate, privacy: .public) active=\(self.isActive, privacy: .public) pacing=\(self.pacing.rawValue, privacy: .public) \(self.windowDiagnostics, privacy: .public) displayKey=\(self.matchDisplayKey, privacy: .public)")
    }

    // MARK: - Activate / teardown

    private func activate() {
        // 0. Pacing variant: re-read the pacing file at every activation (Pacing.swift), so ORCH can switch
        //    variants between saver runs without a rebuild.
        let config = PacingConfig.read()
        pacing = config.variant
        Log.render.notice("pacing file path=\(config.path, privacy: .public) readable=\(config.readable, privacy: .public) errno=\(config.errnoValue, privacy: .public) value=\(config.token ?? "nil", privacy: .public) using=\(config.variant.rawValue, privacy: .public) source=\(config.source, privacy: .public) unknownToken=\(config.unknownToken, privacy: .public) kind=\(config.kind, privacy: .public) id=\(self.shortID, privacy: .public)")

        // 1. Rendering, filling our bounds and following our size via autoresizing:
        //    dl (default): a MetalSceneView (our display link + SKRenderer); v0 / v6 / v30: one SKView.
        func buildLine() -> String { "build \(Self.buildStamp) · \(shortID) · \(pacing.rawValue)" } // nested func
        let newScene = BounceScene(size: bounds.size, buildLine: buildLine())
        scene = newScene
        if pacing.usesMetal {
            if let mv = MetalSceneView(frame: bounds, scene: newScene, instanceTag: shortID, maxInFlight: pacing.maxInFlight) {
                mv.autoresizingMask = [.width, .height]
                addSubview(mv)
                mv.start() // after addSubview: the display link follows the display the view is on
                metalView = mv
            } else {
                // A12: no Metal device (shouldn't happen on supported Macs): SKView v0 instead, logged. From here
                // on `pacing` (logs, frame-rate rule, label) says what really runs.
                pacing = .noMetalFallback
                newScene.setBuildLine(buildLine())
                Log.render.error("dl unavailable (no Metal device or command queue) id=\(self.shortID, privacy: .public): falling back to pacing=\(self.pacing.rawValue, privacy: .public) renderPath=skview")
            }
        }
        if metalView == nil {
            let view = SKView(frame: bounds)
            view.autoresizingMask = [.width, .height]
            view.ignoresSiblingOrder = true
            addSubview(view)
            view.presentScene(newScene)
            skView = view
        }

        // 2. Observers (register before posting newInstance, so our own post can be recognised and ignored).
        //    The stop set is already registered since startAnimation (should-fix (b)); this adds the active set.
        addStopObservers()
        addActiveObservers()
        observeOcclusion(of: window)

        // 3. Heartbeat: block-based Timer so it holds `self` weakly (the target/selector form retains its target).
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] timer in
            // The Timer API marks this closure @Sendable (could run anywhere), but we add it to the main
            // run loop, so we really are on the main thread. assumeIsolated states that (and traps if wrong).
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return } // view gone → stop the timer too
                self.heartbeatTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common) // .common: keeps firing during event tracking too
        heartbeat = timer
        tick = 0
        isActive = true
        activatedAtMs = Int64((Date().timeIntervalSince1970 * 1000).rounded()) // A7: epoch ms, same clock in every process
        let displayKey = currentDisplayKey // A8/A10: the CURRENT bounds at activation
        activeDisplayKey = displayKey
        observeScreenChanges(of: window)
        // A11: the ≤30 fps rule is process-wide, so set it for this view and re-apply it to the others. Same
        // run-loop turn as addSubview, so SpriteKit hasn't rendered a frame at its default rate yet.
        Self.applyFrameRateToAll(reason: "activate")
        if displayKey.hasPrefix("nil:") {
            // A8: no window/screen at activation, so the key can only say "some display, this size".
            Log.lifecycle.warning("start id=\(self.shortID, privacy: .public) WARNING no screen at activation: fallback displayKey=\(displayKey, privacy: .public) (window=\(self.window == nil ? "nil" : "attached", privacy: .public))")
        }
        // `window?.screen?.x` is optional chaining: the whole expression is nil if any link is nil.
        let screen = window?.screen
        if let metalView {
            fpsTarget = metalView.refreshGate(reason: "activate") // dl: rate = screenMax / gateN (≤ 30)
            fpsRequested = 0                                      // no preferredFramesPerSecond in dl
        }
        let renderPath = metalView != nil ? "skrenderer" : "skview"
        Log.render.notice("""
            start id=\(self.shortID, privacy: .public) renderPath=\(renderPath, privacy: .public) pacing=\(self.pacing.rawValue, privacy: .public) size=\(NSStringFromSize(self.bounds.size), privacy: .public) \
            targetFPS=\(self.fpsTarget, privacy: .public) preferredFPS=\(self.fpsRequested, privacy: .public) displayKey=\(displayKey, privacy: .public) screen=\(screen?.localizedName ?? "nil", privacy: .public) \
            screenFrame=\(screen.map { NSStringFromRect($0.frame) } ?? "nil", privacy: .public) \
            screenMaxFPS=\(screen?.maximumFramesPerSecond ?? 0, privacy: .public) \(self.windowDiagnostics, privacy: .public)
            """)

        // 4. Instance guard (A3/A8/A7): lame-duck older instances in this process with the SAME display key,
        //    then tell other processes which display we took.
        for older in InstanceRegistry.olderInstances(than: self, onDisplay: displayKey) {
            older.lameDuck(by: shortID, trigger: .lameDuckRegistry)
        }
        // A7: object is a plain string "<uuid>|<displayKey>|<activatedAtMs>"; no userInfo (a sandboxed host
        // may strip or refuse it). The display key uses ':' and 'x' but never '|', so '|' is a safe separator.
        let object = "\(instanceID.uuidString)|\(displayKey)|\(activatedAtMs)"
        DistributedNotificationCenter.default().postNotificationName(
            Names.newInstance, object: object, userInfo: nil, deliverImmediately: true)
        Log.lifecycle.notice("start id=\(self.shortID, privacy: .public) active displayKey=\(displayKey, privacy: .public); posted newInstance object=\(object, privacy: .public) activatedAtMs=\(self.activatedAtMs, privacy: .public) live=\(InstanceRegistry.liveCount, privacy: .public) active=\(InstanceRegistry.activeCount, privacy: .public)")

        // 5. Goal 3: first read of the shared JSON (then every 5 s from the heartbeat).
        sharedReader = SharedReader(instanceTag: shortID)
        pollShared(first: true)

        // PROTOTYPE agent-status: first read of the coding-agent status files (then every 1 s).
        agentReader = AgentStatusReader(instanceTag: shortID)
        pollAgents()
    }

    /// PROTOTYPE agent-status: reads the session status files and updates the square and the third line.
    private func pollAgents() {
        guard let agentReader, let scene else { return }
        let summary = agentReader.poll()
        if summary != scene.agentSummary { scene.setAgentSummary(summary) }
    }

    /// Goal 3: reads every shared-state candidate (SharedReader logs what changed) and updates the second label.
    /// Active instances only: the reader exists only between activate() and teardown.
    private func pollShared(first: Bool) {
        guard let sharedReader, let scene else { return }
        let text = sharedReader.poll()
        guard first || text != scene.sharedText else { return }
        scene.setSharedText(text)
        metalView?.requestReadback(reason: "sharedText") // harness builds with PIXELSAVER_DL_READBACK=1 only
        let renderPath = metalView != nil ? "skrenderer" : "skview"
        Log.shared.notice("shared label id=\(self.shortID, privacy: .public) renderPath=\(renderPath, privacy: .public) pacing=\(self.pacing.rawValue, privacy: .public) set=\"\(text, privacy: .public)\" \(scene.sharedLabelDiagnostics, privacy: .public)")
    }

    /// Called on an older instance when a newer one starts on the same display.
    private func lameDuck(by newerID: String, trigger: Trigger) {
        Log.lifecycle.notice("lameduck id=\(self.shortID, privacy: .public) by=\(newerID, privacy: .public) via=\(trigger.rawValue, privacy: .public) displayKey=\(self.matchDisplayKey, privacy: .public)")
        teardown(trigger: trigger)
    }

    /// A2: stops the base-class NSTimer (it retains the view, SS.h:36) without going through our override.
    /// `super.stopAnimation()` is a static call to ScreenSaverView's implementation, so it can't re-enter
    /// `PixelSaverView.stopAnimation()`; the flag is a belt-and-braces guard on top of that.
    private func stopSuperAnimationIfNeeded(reason: String) {
        guard isAnimating, !isStoppingSuper else { return }
        isStoppingSuper = true
        super.stopAnimation()
        isStoppingSuper = false
        Log.lifecycle.notice("super.stopAnimation id=\(self.shortID, privacy: .public) reason=\(reason, privacy: .public) isAnimating=\(self.isAnimating, privacy: .public)")
    }

    /// Idempotent. Stops rendering and timers and removes observers. Lame-duck triggers also make it permanent.
    private func teardown(trigger: Trigger) {
        let wasActive = isActive
        if wasActive {
            skView?.isPaused = true
            skView?.presentScene(nil)
            skView?.removeFromSuperview() // the base ScreenSaverView now draws plain black underneath
            skView = nil
            metalView?.stop()             // dl: invalidate the display link (it retains its proxy), detach the scene
            metalView?.removeFromSuperview()
            metalView = nil
            scene = nil
            agentReader = nil             // PROTOTYPE agent-status
            sharedReader = nil            // Goal 3: the 5 s poll runs from the heartbeat, invalidated next
            heartbeat?.invalidate()
            heartbeat = nil
            removeActiveObservers()
            observeScreenChanges(of: nil)
            observeOcclusion(of: nil) // A13.3: the occlusion trace lives exactly while active
            isActive = false
            fpsTarget = 0
            fpsRequested = 0
        }
        // A10: any stop ends "started", so a later resize can't revive it. .tooSmall is the exception: the host
        // still wants it running, so it reactivates once it is ≥ 50 pt again.
        if trigger != .tooSmall {
            isStarted = false
            removeStopObservers() // should-fix (b): the stop set lives exactly as long as isStarted
        }
        let wasLameDuck = isLameDuck
        if trigger.makesLameDuck { isLameDuck = true } // A6: only lame-duck triggers make it permanent
        // A2: release the base-class timer's hold on this view. Not for .stopAnimation: the override already
        // called super.stopAnimation() itself.
        if trigger != .stopAnimation { stopSuperAnimationIfNeeded(reason: trigger.rawValue) }

        Log.lifecycle.notice("teardown id=\(self.shortID, privacy: .public) trigger=\(trigger.rawValue, privacy: .public) didWork=\(wasActive, privacy: .public) lameDuck=\(self.isLameDuck, privacy: .public) (was \(wasLameDuck, privacy: .public)) started=\(self.isStarted, privacy: .public) isAnimating=\(self.isAnimating, privacy: .public) live=\(InstanceRegistry.liveCount, privacy: .public) active=\(InstanceRegistry.activeCount, privacy: .public)")
        // A11: the remaining active instances may now share a faster grid (e.g. the 60 Hz one alone → 30).
        if wasActive { Self.applyFrameRateToAll(reason: "peerTeardown") }
    }

    // MARK: - Heartbeat

    private func heartbeatTick() {
        tick += 1
        if tick % 5 == 0 { pollShared(first: false) } // Goal 3: the 5 s shared-file poll
        pollAgents()                                    // PROTOTYPE agent-status: every 1 s
        if tick == 10, let scene {
            // Goal 3, once per activation: is the shared label node really in the scene, with the expected text?
            // (On the SKView path the nodes may not exist yet at the first read in activate().)
            Log.shared.notice("shared label check id=\(self.shortID, privacy: .public) renderPath=\(self.metalView != nil ? "skrenderer" : "skview", privacy: .public) \(scene.sharedLabelDiagnostics, privacy: .public)")
        }
        if tick % 10 == 0 {
            let stats = scene?.takeFrameStats() ?? BounceScene.FrameStats()
            let fps = Double(stats.frames) / 10.0
            Log.lifecycle.notice("heartbeat id=\(self.shortID, privacy: .public) live=\(InstanceRegistry.liveCount, privacy: .public) active=\(InstanceRegistry.activeCount, privacy: .public) tick=\(self.tick, privacy: .public)")
            // A11: jitterMs = stddev of update(_:) deltas over the last 10 s. Even pacing means jitterMs near 0.
            // Fix 4: plus pacing variant, render path and window diagnostics (occlusion, level, key, space).
            let renderPath = metalView != nil ? "skrenderer" : "skview"
            let paused = skView.map { "\($0.isPaused)" } ?? "n/a"
            Log.render.notice("heartbeat id=\(self.shortID, privacy: .public) fps=\(fps, format: .fixed(precision: 1), privacy: .public) jitterMs=\(stats.jitterMs, format: .fixed(precision: 2), privacy: .public) target=\(self.fpsTarget, privacy: .public) requested=\(self.fpsRequested, privacy: .public) meanMs=\(stats.meanMs, format: .fixed(precision: 2), privacy: .public) p95Ms=\(stats.p95Ms, format: .fixed(precision: 2), privacy: .public) maxMs=\(stats.maxMs, format: .fixed(precision: 2), privacy: .public) displayKey=\(self.matchDisplayKey, privacy: .public) paused=\(paused, privacy: .public) pacing=\(self.pacing.rawValue, privacy: .public) renderPath=\(renderPath, privacy: .public) \(self.windowDiagnostics, privacy: .public)")
            if let metalView {
                // dl: fps/jitterMs above are from targetTimestamp deltas (vsync-quantised by construction).
                // presented* are from MTLDrawable.presentedTime: what actually reached the screen.
                let d = metalView.takeStats()
                Log.render.notice("heartbeat dl id=\(self.shortID, privacy: .public) linkTicks=\(d.linkTicks, privacy: .public) rendered=\(d.rendered, privacy: .public) presented=\(d.presented, privacy: .public) dropped=\(d.dropped, privacy: .public) presentedFps=\(Double(d.presented) / 10.0, format: .fixed(precision: 1), privacy: .public) presentedJitterMs=\(d.presentedJitterMs, format: .fixed(precision: 2), privacy: .public) presentedMeanMs=\(d.presentedMeanMs, format: .fixed(precision: 2), privacy: .public) presentedP95Ms=\(d.presentedP95Ms, format: .fixed(precision: 2), privacy: .public) presentedMaxMs=\(d.presentedMaxMs, format: .fixed(precision: 2), privacy: .public) skippedNoSlot=\(d.skippedNoSlot, privacy: .public) noDrawable=\(d.noDrawable, privacy: .public) drawableWaitMaxMs=\(d.drawableWaitMaxMs, format: .fixed(precision: 2), privacy: .public) inFlight=\(d.inFlight, privacy: .public) gateN=\(d.gateN, privacy: .public) screenMax=\(d.screenMax, privacy: .public) displayKey=\(self.matchDisplayKey, privacy: .public) noCommandBuffer=\(d.noCommandBuffer, privacy: .public) presentedHandlerFired=\(d.presentedHandlerFired, privacy: .public) maxInFlight=\(d.maxInFlight, privacy: .public) slotHoldMeanMs=\(d.slotHoldMeanMs, format: .fixed(precision: 2), privacy: .public) slotHoldMaxMs=\(d.slotHoldMaxMs, format: .fixed(precision: 2), privacy: .public) presentLatencyMeanMs=\(d.presentLatencyMeanMs, format: .fixed(precision: 2), privacy: .public) presentLatencyMaxMs=\(d.presentLatencyMaxMs, format: .fixed(precision: 2), privacy: .public)")
            }
        }
    }

    // MARK: - Observers

    // Two sets (see the header comment). Each name is registered explicitly, never `name: nil`.
    // .deliverImmediately: don't hold notifications while suspended. The centres don't retain observers, so every
    // registration is removed by name here, and deinit removes everything again defensively.

    /// Stop set: willstop, didstop, willSleep. From startAnimation until isStarted clears. Idempotent.
    private func addStopObservers() {
        guard !stopObserversRegistered else { return }
        stopObserversRegistered = true
        let dnc = DistributedNotificationCenter.default()
        for name in Self.stopNames {
            dnc.addObserver(self, selector: #selector(onDistributed(_:)), name: name, object: nil,
                            suspensionBehavior: .deliverImmediately)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(onWillSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
    }

    private func removeStopObservers() {
        guard stopObserversRegistered else { return }
        stopObserversRegistered = false
        let dnc = DistributedNotificationCenter.default()
        for name in Self.stopNames { dnc.removeObserver(self, name: name, object: nil) }
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.willSleepNotification, object: nil)
    }

    /// Active set: the log-only screen saver/lock names and newInstance. From activate() until teardown.
    private func addActiveObservers() {
        let dnc = DistributedNotificationCenter.default()
        for name in Self.activeNames {
            dnc.addObserver(self, selector: #selector(onDistributed(_:)), name: name, object: nil,
                            suspensionBehavior: .deliverImmediately)
        }
    }

    private func removeActiveObservers() {
        let dnc = DistributedNotificationCenter.default()
        for name in Self.activeNames { dnc.removeObserver(self, name: name, object: nil) }
    }

    // Distributed notifications arrive on the main thread via the run loop (api-facts §3).
    @objc private func onDistributed(_ note: Notification) {
        let object = note.object as? String
        if note.name != Names.newInstance { // newInstance logs exactly one decision line instead (A7)
            Log.lifecycle.notice("notif \(note.name.rawValue, privacy: .public) id=\(self.shortID, privacy: .public) object=\(object ?? "nil", privacy: .public) active=\(self.isActive, privacy: .public)")
        }

        switch note.name {
        case Names.willStop:
            teardown(trigger: .willstop)
        case Names.didStop:
            teardown(trigger: .didstop)
        case Names.screenLocked:
            if Self.tearDownOnScreenLock { teardown(trigger: .screenIsLocked) } // A4: off, so log only
        case Names.newInstance:
            handleNewInstance(object)
        default:
            break // willstart, didstart, screenIsUnlocked: log only
        }
    }

    /// What to do with a newInstance post (A7). The raw values are the `decision=` words in the log.
    private enum NewInstanceDecision: String {
        case ignoreSelf = "ignore-self"               // our own post coming back to us
        case ignoreInProc = "ignore-inproc"           // another instance in THIS process: the registry handles it
        case ignoreOtherDisplay = "ignore-otherdisplay"
        case ignoreOlder = "ignore-older"             // it activated before (or at the same ms as) us
        case lameDuck = "lameduck"                    // newer instance in another process on our display
        case unparsable
    }

    /// A7: object is "<uuid>|<displayKey>|<activatedAtMs>". Delivery is async with unbounded latency, so a late
    /// post from an OLDER instance must never kill a newer one. We lame-duck ourselves only for a post from
    /// another process, on our display key, that activated strictly later than we did.
    private func handleNewInstance(_ object: String?) {
        // split keeps empty fields, so "a||1" is 3 parts and is then rejected by the checks below.
        let parts = object?.split(separator: "|", omittingEmptySubsequences: false).map(String.init) ?? []
        let myKey = matchDisplayKey
        let myMs = activatedAtMs
        guard parts.count == 3, UUID(uuidString: parts[0]) != nil, !parts[1].isEmpty,
              let theirMs = Int64(parts[2]) else {
            Log.lifecycle.notice("notif newInstance id=\(self.shortID, privacy: .public) from=nil inRegistry=nil theirKey=nil myKey=\(myKey, privacy: .public) theirMs=nil myMs=\(myMs, privacy: .public) decision=\(NewInstanceDecision.unparsable.rawValue, privacy: .public) object=\(object ?? "nil", privacy: .public)")
            return
        }
        let theirID = parts[0], theirKey = parts[1]
        let inRegistry = InstanceRegistry.contains(uuidString: theirID)

        let decision: NewInstanceDecision
        if theirID == instanceID.uuidString {
            decision = .ignoreSelf
        } else if inRegistry {
            decision = .ignoreInProc
        } else if theirKey != myKey {
            decision = .ignoreOtherDisplay
        } else if theirMs <= myMs {
            decision = .ignoreOlder // a tie survives too: A7 says strictly later
        } else {
            decision = .lameDuck
        }
        let from = String(theirID.prefix(8))
        Log.lifecycle.notice("notif newInstance id=\(self.shortID, privacy: .public) from=\(from, privacy: .public) inRegistry=\(inRegistry, privacy: .public) theirKey=\(theirKey, privacy: .public) myKey=\(myKey, privacy: .public) theirMs=\(theirMs, privacy: .public) myMs=\(myMs, privacy: .public) decision=\(decision.rawValue, privacy: .public)")
        if decision == .lameDuck {
            lameDuck(by: from, trigger: .lameDuckDistributed)
        }
    }

    @objc private func onWillSleep(_ note: Notification) {
        Log.lifecycle.notice("notif willSleep id=\(self.shortID, privacy: .public)")
        teardown(trigger: .willSleep)
    }
}
