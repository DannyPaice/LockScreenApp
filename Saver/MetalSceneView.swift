// Saver/MetalSceneView.swift
// The `dl` render path (B2 fix rounds 4–5; the default since Contract A12): WE drive every frame, SpriteKit's own
// loop is not used.
//
// Why not a paused SKView? SKView has no public "render one frame" call. Its only pacing controls are `paused`
// (SKView.h:43), `asynchronous` (SKView.h:59, ignored on 27.2.1) and `preferredFramesPerSecond` (SKView.h:84). A
// probe showed that a paused SKView renders NOTHING (0 update(_:) calls, 0 CAMetalLayer.nextDrawable calls in 2 s)
// when poked with any of: isPaused false→true in one turn, false then true 1 ms or 8 ms later, needsDisplay = true,
// display(), layer.setNeedsDisplay(), or toggling scene.isPaused. So this view renders the scene itself:
//
//   NSView.displayLink(target:selector:)   AppKit NSView.h:655-662 (macOS 14): a CADisplayLink in sync with the
//                                          display the view is on. It doesn't fire while the view is hidden or not
//                                          on any display (NSView.h:660). Added to the main run loop in .common mode.
//   every gateN-th tick (gateN = ceil(screenMax / 30): 100 Hz → 4 = 25 fps, 60 Hz → 2 = 30 fps):
//     SKRenderer.update(atTime: link.targetTimestamp)        SKRenderer.h:55-60  → BounceScene.update(_:) gets the
//                                                            explicit time, and so the delta, of the frame it's for
//     SKRenderer.render(withViewport:commandBuffer:renderPassDescriptor:)   SKRenderer.h:31-40
//     into the next drawable of this view's CAMetalLayer, then present + commit.
//   SKRenderer(device:) = +rendererWithDevice:              SKRenderer.h:23-29
//
// Safety:
// - CADisplayLink retains its target until invalidate() (CADisplayLink.h:49-52), so the link targets a tiny
//   proxy that holds this view WEAKLY. stop() invalidates it; a proxy whose view is gone invalidates its own link.
// - CAMetalLayer.nextDrawable can block the main thread for up to 1 s (CAMetalLayer.h:98-108, 147-152): the layer
//   has 3 drawables (maximumDrawableCount) and nextDrawable waits when all are in use, e.g. the window is covered
//   or the compositor stalls and doesn't return them. Both displays' instances share the main thread, so a stall
//   here would freeze the other display too. A13.1 (fix 5): a frame holds its in-flight slot until its drawable's
//   PRESENTED handler runs, which also fires (presentedTime == 0) for a dropped frame, and maxInFlight = 1. So we
//   hold at most one not-yet-presented drawable plus the one on screen: nextDrawable always has a free one.
//   (Fix 4 released the slot on command-buffer completion, which bounded GPU work but not drawables.)
//   When the slot is still taken the tick is skipped (skippedNoSlot); the main thread never waits. If the presented
//   handler never fired, the slot would stay taken and rendering would stop (skippedNoSlot rises, inFlight=1,
//   presentedHandlerFired=0 in the heartbeat) but the main thread would stay free. The longest nextDrawable wait
//   is logged (drawableWaitMaxMs). allowsNextDrawableTimeout stays at its default.
// - Real presentation is measured with MTLDrawable.addPresentedHandler / presentedTime (MTLDrawable.h:45, 52; 0 means
//   the frame was dropped). That's the honest jitter: targetTimestamp deltas are vsync-quantised and look perfect by design.

import AppKit
import Metal
import QuartzCore
import SpriteKit

/// Weak trampoline for the display link (see "Safety" above). An NSObject so it can be a selector target.
private final class DisplayLinkProxy: NSObject {
    weak var owner: MetalSceneView? // `weak`: like java.lang.ref.WeakReference, becomes nil when the view is freed
    init(owner: MetalSceneView) { self.owner = owner }

    @objc func tick(_ link: CADisplayLink) {
        // The link was added to the MAIN run loop, so this runs on the main thread; assumeIsolated states that.
        MainActor.assumeIsolated {
            guard let owner else { link.invalidate(); return }
            owner.onTick(link)
        }
    }
}

/// Counters touched from Metal's completion/presentation callbacks, which run on other threads.
/// The lock makes it safe to share (`@unchecked Sendable` = "I guarantee thread safety myself", like a Java class
/// whose methods are all `synchronized`).
private final class FrameCounters: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlight = 0
    private var presented = 0
    private var dropped = 0
    private var presentedHandlerFired = 0
    // How long a frame held its slot (reserve → presented handler) and, for presented frames, reserve → glass.
    private var holdSumMs = 0.0, holdMaxMs = 0.0
    private var latencySumMs = 0.0, latencyMaxMs = 0.0, latencyCount = 0
    private var lastPresentedTime: CFTimeInterval = 0
    private var presentedIntervalsMs: [Double] = []

    /// Reserves an in-flight slot; false if `limit` frames are already in flight.
    func tryBeginFrame(limit: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard inFlight < limit else { return false }
        inFlight += 1
        return true
    }

    /// Releases a slot reserved by tryBeginFrame for a frame that was never committed (no drawable / no buffer).
    func endFrame() {
        lock.lock(); defer { lock.unlock() }
        inFlight = max(inFlight - 1, 0)
    }

    /// A13.1: the drawable's presented handler. Records the presentation (presentedTime 0 = dropped, never reached
    /// the screen) and releases the frame's in-flight slot, all under one lock.
    /// `reservedAt` is CACurrentMediaTime() when the slot was taken; presentedTime uses the same clock.
    func presentedHandler(at time: CFTimeInterval, reservedAt: CFTimeInterval) {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        presentedHandlerFired += 1
        inFlight = max(inFlight - 1, 0)
        let holdMs = (now - reservedAt) * 1000
        holdSumMs += holdMs
        holdMaxMs = max(holdMaxMs, holdMs)
        guard time > 0 else { dropped += 1; return }
        presented += 1
        let latencyMs = (time - reservedAt) * 1000
        latencySumMs += latencyMs
        latencyMaxMs = max(latencyMaxMs, latencyMs)
        latencyCount += 1
        if lastPresentedTime > 0, time > lastPresentedTime {
            presentedIntervalsMs.append((time - lastPresentedTime) * 1000)
        }
        lastPresentedTime = time
    }

    /// Returns and resets this window's presentation stats (lastPresentedTime is kept, so the next window's first
    /// interval is real).
    struct Taken {
        var presented = 0, dropped = 0, inFlight = 0, handlerFired = 0
        var intervalsMs: [Double] = []
        var holdMeanMs = 0.0, holdMaxMs = 0.0, latencyMeanMs = 0.0, latencyMaxMs = 0.0
    }

    func take() -> Taken {
        lock.lock(); defer { lock.unlock() }
        var t = Taken(presented: presented, dropped: dropped, inFlight: inFlight, handlerFired: presentedHandlerFired,
                      intervalsMs: presentedIntervalsMs)
        if presentedHandlerFired > 0 { (t.holdMeanMs, t.holdMaxMs) = (holdSumMs / Double(presentedHandlerFired), holdMaxMs) }
        if latencyCount > 0 { (t.latencyMeanMs, t.latencyMaxMs) = (latencySumMs / Double(latencyCount), latencyMaxMs) }
        presented = 0; dropped = 0; presentedHandlerFired = 0
        holdSumMs = 0; holdMaxMs = 0; latencySumMs = 0; latencyMaxMs = 0; latencyCount = 0
        presentedIntervalsMs.removeAll(keepingCapacity: true)
        return t
    }
}

final class MetalSceneView: NSView {

    /// One heartbeat window (10 s) of the dl path's own counters. The scene's update(_:) stats come separately
    /// from BounceScene.takeFrameStats().
    struct Stats {
        var linkTicks = 0          // display-link callbacks (one per vsync of this view's display, if it fires)
        var rendered = 0           // frames committed to the GPU
        var presented = 0          // frames with presentedTime > 0
        var dropped = 0            // frames with presentedTime == 0
        var skippedNoSlot = 0      // gate passed, but maxInFlight frames were still in flight (not yet presented)
        var noDrawable = 0         // nextDrawable returned nil
        var noCommandBuffer = 0    // A13.4: makeCommandBuffer returned nil (counted separately from noDrawable)
        var presentedHandlerFired = 0 // A13.1: presented-handler calls (presented + dropped); each frees the slot
        var maxInFlight = 0
        var slotHoldMeanMs = 0.0      // slot reserved → presented handler ran (how long the next frame may wait)
        var slotHoldMaxMs = 0.0
        var presentLatencyMeanMs = 0.0 // slot reserved → presentedTime, presented frames only
        var presentLatencyMaxMs = 0.0
        var drawableWaitMaxMs = 0.0
        var presentedMeanMs = 0.0
        var presentedJitterMs = 0.0 // population stddev of presentedTime deltas
        var presentedP95Ms = 0.0
        var presentedMaxMs = 0.0
        var gateN = 0
        var screenMax = 0
        var inFlight = 0
    }

    private static let fpsCap = 30

    let scene: BounceScene
    private let instanceTag: String
    /// A13.1: 1 for `dl` (one not-yet-presented frame at a time, see "Safety" in the header); 2 for `dl2`.
    private let maxInFlight: Int
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let renderer: SKRenderer
    private let counters = FrameCounters()
    private var link: CADisplayLink?
    private var proxy: DisplayLinkProxy?

    private var ticksSinceRender = 0
    private var gateN = 0
    private var screenMax = 0
    private var window10 = Stats() // accumulates until takeStats()

    #if PIXELSAVER_HARNESS
    /// Harness-only pixel check (env PIXELSAVER_DL_READBACK=1, A13.2): copies rendered frames 20 and 45, and the
    /// first frame after each requestReadback(), back to the CPU and logs how many pixels aren't black, proving
    /// SKRenderer really draws the square and both labels.
    private let readbackEnabled = ProcessInfo.processInfo.environment["PIXELSAVER_DL_READBACK"] == "1"
    private var renderedTotal = 0
    private var pendingReadbackReason: String?
    private var pendingReadbackFrame = 0 // render the requested readback at this renderedTotal (or later)
    #endif

    private var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

    /// Fails (returns nil) if Metal isn't available; the caller then falls back to the SKView path.
    init?(frame: NSRect, scene: BounceScene, instanceTag: String, maxInFlight: Int = 1) {
        #if PIXELSAVER_HARNESS
        // Harness-only (A13.2): simulate a Mac without Metal to exercise the A12 SKView v0 fallback.
        if ProcessInfo.processInfo.environment["PIXELSAVER_DL_FORCE_NO_METAL"] == "1" { return nil }
        #endif
        // `guard let … else { return nil }` unwraps optionals or leaves the failable init.
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        self.renderer = SKRenderer(device: device)
        self.scene = scene
        self.instanceTag = instanceTag
        self.maxInFlight = max(1, min(maxInFlight, 2)) // never more than 2: 3 drawables (CAMetalLayer.h:98-108)
        super.init(frame: frame)
        wantsLayer = true // layer-backed; makeBackingLayer() below makes that layer a CAMetalLayer
        renderer.ignoresSiblingOrder = true
        scene.prepareNodesIfNeeded() // no SKView → didMove(to:) never runs
        renderer.scene = scene
        updateDrawableSize()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func makeBackingLayer() -> CALayer {
        let metal = CAMetalLayer()
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = true
        #if PIXELSAVER_HARNESS
        metal.framebufferOnly = !readbackEnabled // a blit from the drawable needs framebufferOnly = false
        #endif
        return metal
    }

    // We draw through Metal, so AppKit must never try to draw into the layer itself.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override var isOpaque: Bool { true }

    // MARK: - Size (no SKView, so .resizeFill does nothing: keep scene size and drawable size in step ourselves)

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        metalLayer?.contentsScale = scale
        metalLayer?.drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if scene.size != bounds.size { scene.size = bounds.size } // points; BounceScene.didChangeSize re-lays out
    }

    // MARK: - Start / stop

    /// Creates and starts the display link. Call after the view is in its window.
    func start() {
        guard link == nil else { return }
        let proxy = DisplayLinkProxy(owner: self)
        let newLink = displayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        newLink.add(to: .main, forMode: .common) // .common: keeps firing during event tracking too
        link = newLink
        self.proxy = proxy
        refreshGate(reason: "start")
    }

    /// Idempotent. Invalidates the link (which also releases the proxy) and detaches the scene.
    func stop() {
        link?.invalidate()
        link = nil
        proxy = nil
        renderer.scene = nil
    }

    /// Re-reads the screen's refresh rate; logs when the gate changes. Called on start, and per tick (cheap).
    @discardableResult
    func refreshGate(reason: String) -> Int {
        let reported = window?.screen?.maximumFramesPerSecond ?? 60
        let maxFPS = reported > 0 ? reported : 60 // should-fix (a): ≤ 0 is treated as 60
        let n = (maxFPS + Self.fpsCap - 1) / Self.fpsCap // integer ceil(maxFPS / 30): rate maxFPS/n is ≤ 30
        if n != gateN || maxFPS != screenMax {
            Log.render.notice("dl gate id=\(self.instanceTag, privacy: .public) screenMax=\(maxFPS, privacy: .public) gateN=\(n, privacy: .public) target=\(maxFPS / n, privacy: .public) was=\(self.screenMax, privacy: .public)/\(self.gateN, privacy: .public) reason=\(reason, privacy: .public) screen=\(self.window?.screen?.localizedName ?? "nil", privacy: .public) drawableSize=\(NSStringFromSize(self.metalLayer?.drawableSize ?? .zero), privacy: .public)")
            (gateN, screenMax) = (n, maxFPS)
        }
        return maxFPS / n
    }

    // MARK: - Frame

    fileprivate func onTick(_ link: CADisplayLink) {
        window10.linkTicks += 1
        refreshGate(reason: "tick")
        ticksSinceRender += 1
        guard ticksSinceRender >= gateN else { return }
        ticksSinceRender = 0
        renderFrame(at: link.targetTimestamp)
    }

    private func renderFrame(at targetTime: CFTimeInterval) {
        guard let metalLayer, metalLayer.drawableSize.width >= 1, metalLayer.drawableSize.height >= 1 else { return }
        // A13.1: the slot is released by the drawable's presented handler, so at most one drawable is pending.
        guard counters.tryBeginFrame(limit: maxInFlight) else { window10.skippedNoSlot += 1; return }
        let reservedAt = CACurrentMediaTime()

        // Advance the scene to the time this frame will be shown (explicit time → explicit delta in BounceScene).
        renderer.update(atTime: targetTime)

        // The command buffer first (A13.4): if it can't be made, no drawable is taken and held for nothing.
        guard let commandBuffer = queue.makeCommandBuffer() else {
            window10.noCommandBuffer += 1
            counters.endFrame()
            return
        }
        let waitStart = CACurrentMediaTime()
        let drawable = metalLayer.nextDrawable()
        window10.drawableWaitMaxMs = max(window10.drawableWaitMaxMs, (CACurrentMediaTime() - waitStart) * 1000)
        guard let drawable else {
            window10.noDrawable += 1
            counters.endFrame() // the unused command buffer is simply released (never committed)
            return
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        let size = metalLayer.drawableSize
        renderer.render(withViewport: CGRect(origin: .zero, size: size), commandBuffer: commandBuffer,
                        renderPassDescriptor: pass)

        #if PIXELSAVER_HARNESS
        renderedTotal += 1
        var readbackReason: String? = nil
        if readbackEnabled {
            if renderedTotal == 20 || renderedTotal == 45 { readbackReason = "frame" }
            if let pending = pendingReadbackReason, renderedTotal >= pendingReadbackFrame {
                readbackReason = pending
                pendingReadbackReason = nil
            }
        }
        let readback = readbackReason != nil ? encodeReadback(of: drawable.texture, into: commandBuffer) : nil
        #endif

        let counters = self.counters // capture the Sendable box, not `self`, in the background callback
        // A13.1: MTLDrawable.h:45/52. Fires once per presented OR dropped drawable (presentedTime 0); frees the slot.
        drawable.addPresentedHandler { presentedDrawable in
            counters.presentedHandler(at: presentedDrawable.presentedTime, reservedAt: reservedAt)
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
        window10.rendered += 1

        #if PIXELSAVER_HARNESS
        if let readback, let readbackReason {
            commandBuffer.waitUntilCompleted() // harness only: a short main-thread wait is fine here
            logReadback(readback, frame: renderedTotal, reason: readbackReason)
        }
        #endif
    }

    /// Harness builds: the 3rd frame from now is read back and logged (used after a shared-text change,
    /// Goal 3). Not the very next one: SKRenderer's first frame after start is still black. A no-op otherwise.
    func requestReadback(reason: String) {
        #if PIXELSAVER_HARNESS
        if readbackEnabled { pendingReadbackReason = reason; pendingReadbackFrame = renderedTotal + 3 }
        #endif
    }

    /// Returns and resets this heartbeat window's counters.
    func takeStats() -> Stats {
        var stats = window10
        window10 = Stats()
        let p = counters.take()
        stats.presented = p.presented
        stats.dropped = p.dropped
        stats.inFlight = p.inFlight
        stats.presentedHandlerFired = p.handlerFired
        stats.maxInFlight = maxInFlight
        (stats.slotHoldMeanMs, stats.slotHoldMaxMs) = (p.holdMeanMs, p.holdMaxMs)
        (stats.presentLatencyMeanMs, stats.presentLatencyMaxMs) = (p.latencyMeanMs, p.latencyMaxMs)
        stats.gateN = gateN
        stats.screenMax = screenMax
        if !p.intervalsMs.isEmpty {
            let n = Double(p.intervalsMs.count)
            let mean = p.intervalsMs.reduce(0, +) / n
            let variance = p.intervalsMs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / n
            let sorted = p.intervalsMs.sorted()
            let rank = Int((0.95 * n).rounded(.up)) - 1 // nearest-rank, 0-based
            stats.presentedMeanMs = mean
            stats.presentedJitterMs = variance.squareRoot()
            stats.presentedP95Ms = sorted[min(max(rank, 0), sorted.count - 1)]
            stats.presentedMaxMs = sorted[sorted.count - 1]
        }
        return stats
    }

    // MARK: - Readback (harness builds only, A13.2)

    #if PIXELSAVER_HARNESS
    private struct Readback {
        let buffer: MTLBuffer
        let width: Int
        let height: Int
    }

    private func encodeReadback(of texture: MTLTexture, into commandBuffer: MTLCommandBuffer) -> Readback? {
        let (w, h) = (texture.width, texture.height)
        guard let buffer = device.makeBuffer(length: w * h * 4, options: .storageModeShared),
              let blit = commandBuffer.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: w, height: h, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
        blit.endEncoding()
        return Readback(buffer: buffer, width: w, height: h)
    }

    /// Counts non-black pixels and "coloured" pixels (channel spread > 60: the tinted square, not the grey labels)
    /// and the coloured pixels' bounding box, which must move between two readbacks. Goal 3: also counts grey
    /// (non-black, not coloured) pixels in the two label bands at the bottom-left, so the shared label's text is
    /// visible in the numbers: sharedBand = the bottom line (y 10–30 pt), buildBand = the line above (30–48 pt).
    private func logReadback(_ r: Readback, frame: Int, reason: String) {
        let bytes = r.buffer.contents().bindMemory(to: UInt8.self, capacity: r.width * r.height * 4)
        let scale = Double(metalLayer?.contentsScale ?? 1)
        // Texture row 0 is the TOP of the view; the labels sit at the bottom, so count up from the last row.
        let sharedRows = (r.height - Int(30 * scale))..<(r.height - Int(10 * scale))
        let buildRows = (r.height - Int(48 * scale))..<(r.height - Int(30 * scale))
        var nonBlack = 0, coloured = 0, sharedBand = 0, buildBand = 0
        var (minX, minY, maxX, maxY) = (Int.max, Int.max, -1, -1)
        var (sMinX, sMaxX) = (Int.max, -1)
        for y in 0..<r.height {
            for x in 0..<r.width {
                let i = (y * r.width + x) * 4 // BGRA
                let (b, g, rr) = (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
                let isNonBlack = b + g + rr > 30
                let isColoured = max(b, g, rr) - min(b, g, rr) > 60
                if isNonBlack { nonBlack += 1 }
                if isColoured {
                    coloured += 1
                    (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
                } else if isNonBlack {
                    if sharedRows.contains(y) { sharedBand += 1; (sMinX, sMaxX) = (min(sMinX, x), max(sMaxX, x)) }
                    if buildRows.contains(y) { buildBand += 1 }
                }
            }
        }
        let bbox = coloured > 0 ? "\(minX),\(minY)-\(maxX),\(maxY)" : "none"
        let sharedX = sharedBand > 0 ? "\(sMinX)-\(sMaxX)" : "none"
        Log.render.notice("dl readback id=\(self.instanceTag, privacy: .public) frame=\(frame, privacy: .public) reason=\(reason, privacy: .public) size=\(r.width, privacy: .public)x\(r.height, privacy: .public) nonBlack=\(nonBlack, privacy: .public) coloured=\(coloured, privacy: .public) colouredBBox=\(bbox, privacy: .public) sharedBandGrey=\(sharedBand, privacy: .public) sharedBandX=\(sharedX, privacy: .public) buildBandGrey=\(buildBand, privacy: .public) sharedText=\"\(self.scene.sharedText, privacy: .public)\"")
    }
    #endif
}
