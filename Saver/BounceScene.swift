// Saver/BounceScene.swift
// The spike's only scene: one 8×8 pixel-art square bouncing around a black screen, plus a
// corner label (build stamp + short instance id + pacing variant) and a second line for Goal 3's shared text.
//
// Two ways it gets frames (pacing variant, PixelSaverView / Pacing.swift):
// - dl (the default, Contract A12): our own NSView.displayLink drives an SKRenderer (MetalSceneView.swift), which
//   calls `update(_:)` with the link's targetTimestamp on every rendered frame.
// - v0 / v6 / v30 (experiments, and v0 as the no-Metal fallback): SpriteKit's own display-linked loop. SKView calls
//   `update(_:)` once per frame, capped by `skView.preferredFramesPerSecond` (≤30).
// Movement uses delta time, so the speed in points per second stays the same whatever the real frame rate is.

import SpriteKit

final class BounceScene: SKScene {
    // Pixel-art geometry: 8×8 "art pixels", each drawn as a 6×6 pt block, so 48×48 pt on screen.
    private static let artPixels = 8
    private static let pixelSize: CGFloat = 6
    private static let squareSide = CGFloat(artPixels) * pixelSize

    private static let palette: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal, .systemBlue, .systemPurple, .systemPink,
    ]

    private var buildLine: String
    // `?` makes these optionals (may be nil, like a nullable reference in Java). They are nil until
    // didMove(to:) builds the nodes; didChangeSize can run before that, so the code guards against nil.
    private var square: SKSpriteNode?
    private var buildLabel: SKLabelNode?
    private var sharedLabel: SKLabelNode?
    private var agentLabel: SKLabelNode?   // PROTOTYPE agent-status: third line

    /// PROTOTYPE agent-status: what coding-agent sessions are doing (AgentStatusReader). `.none` = normal behaviour.
    private(set) var agentSummary = AgentSummary()
    private var speedFactor: CGFloat = 1
    private static let pulseKey = "agentPulse"

    private var velocity = CGVector(dx: 170, dy: 130) // points per second
    private var lastUpdateTime: TimeInterval = 0
    private var colourIndex = 0

    /// Frames rendered since the last call to `takeFrameStats()`; the heartbeat reads it to log the real fps.
    private var framesSinceLastRead = 0
    /// Raw `update(_:)` deltas in ms since the last `takeFrameStats()` (Contract A11: the heartbeat logs jitter).
    /// About 300 entries per 10 s window at 30 fps, so a plain array is fine.
    private var intervalsMs: [Double] = []

    /// One heartbeat window of frame pacing, measured from `update(_:)` deltas.
    /// A `struct` is a value type (copied on assignment, like a Python namedtuple / Java record).
    struct FrameStats {
        var frames = 0       // update(_:) calls in the window
        var meanMs = 0.0     // mean frame interval
        var jitterMs = 0.0   // population standard deviation of the intervals
        var p95Ms = 0.0      // 95th-percentile interval (nearest-rank)
        var maxMs = 0.0
    }

    init(size: CGSize, buildLine: String) {
        self.buildLine = buildLine
        super.init(size: size)
        backgroundColor = .black
        scaleMode = .resizeFill // the scene's size always equals the view's size (handles resizing)
    }

    // NSCoder init is required by the superclass; we never load scenes from files.
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: - Public API

    /// The second text line (Goal 3: `shared: …`). Stored here and applied when the label exists, because the
    /// nodes are built lazily (SKView: in didMove(to:), which may run after the first set; dl: at MetalSceneView init).
    private(set) var sharedText = ""

    /// Sets the second text line. Safe to call before the nodes exist.
    func setSharedText(_ text: String) {
        sharedText = text
        sharedLabel?.text = text
    }

    /// PROTOTYPE agent-status. The square's colour and motion follow the highest-priority session state:
    /// none = rainbow on each bounce (the spike's normal look), working = orange ("cooking"),
    /// needs you = red with a gentle pulse (no full-screen flashing), done = green and slow.
    /// Safe to call before the nodes exist; prepareNodesIfNeeded() applies it.
    func setAgentSummary(_ summary: AgentSummary) {
        agentSummary = summary
        agentLabel?.text = summary.label
        guard let square else { return }
        square.removeAction(forKey: Self.pulseKey)
        square.alpha = 1
        switch summary.state {
        case .none:
            speedFactor = 1
            square.color = Self.palette[colourIndex]
        case .working:
            speedFactor = 1
            square.color = .systemOrange
        case .needsInput:
            speedFactor = 0.6
            square.color = .systemRed
            let pulse = SKAction.sequence([.fadeAlpha(to: 0.4, duration: 0.8), .fadeAlpha(to: 1, duration: 0.8)])
            square.run(.repeatForever(pulse), withKey: Self.pulseKey)
        case .done:
            speedFactor = 0.35
            square.color = .systemGreen
        }
    }

    /// Harness diagnostics (Goal 3): is the shared label node really in the scene, with which text and frame?
    var sharedLabelDiagnostics: String {
        guard let sharedLabel else { return "labelNode=nil" }
        return "labelNode=present inScene=\(sharedLabel.parent === self) text=\"\(sharedLabel.text ?? "nil")\" frame=\(NSStringFromRect(sharedLabel.frame)) hidden=\(sharedLabel.isHidden) alpha=\(sharedLabel.alpha)"
    }

    /// Replaces the first text line (A12: PixelSaverView corrects the variant name after a no-Metal fallback).
    func setBuildLine(_ text: String) {
        buildLine = text
        buildLabel?.text = text
    }

    /// Returns and resets the frame count and interval statistics gathered since the previous call.
    func takeFrameStats() -> FrameStats {
        // `defer` runs when the function returns (like `finally`).
        defer { framesSinceLastRead = 0; intervalsMs.removeAll(keepingCapacity: true) }
        var stats = FrameStats(frames: framesSinceLastRead)
        guard !intervalsMs.isEmpty else { return stats }
        let n = Double(intervalsMs.count)
        let mean = intervalsMs.reduce(0, +) / n
        let variance = intervalsMs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / n
        let sorted = intervalsMs.sorted()
        let rank = Int((0.95 * n).rounded(.up)) - 1 // nearest-rank percentile, 0-based
        stats.meanMs = mean
        stats.jitterMs = variance.squareRoot()
        stats.p95Ms = sorted[min(max(rank, 0), sorted.count - 1)]
        stats.maxMs = sorted[sorted.count - 1]
        return stats
    }

    // MARK: - SKScene overrides

    // `override` is mandatory in Swift when replacing a superclass method (like @Override, but enforced).
    override func didMove(to view: SKView) {
        prepareNodesIfNeeded()
    }

    /// Builds the square and labels once. SKView calls didMove(to:) when it presents the scene, but the `dl`
    /// pacing variant renders through SKRenderer (MetalSceneView.swift), where no SKView exists and didMove(to:)
    /// never runs, so MetalSceneView calls this directly.
    func prepareNodesIfNeeded() {
        guard square == nil else { return } // build the nodes only once

        let sprite = SKSpriteNode(texture: Self.makePixelTexture(), color: Self.palette[colourIndex],
                                  size: CGSize(width: Self.squareSide, height: Self.squareSide))
        sprite.colorBlendFactor = 1 // tint the grey-scale texture with `color`
        sprite.position = CGPoint(x: size.width / 2, y: size.height / 2)
        addChild(sprite)
        square = sprite

        let line1 = Self.makeLabel()
        line1.text = buildLine
        addChild(line1)
        buildLabel = line1

        let line2 = Self.makeLabel()
        line2.text = sharedText // whatever was set before the nodes existed
        addChild(line2)
        sharedLabel = line2

        let line3 = Self.makeLabel()
        addChild(line3)
        agentLabel = line3

        layoutLabels()
        setAgentSummary(agentSummary) // whatever was set before the nodes existed
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        layoutLabels()
        clampSquareIntoBounds()
    }

    override func update(_ currentTime: TimeInterval) {
        framesSinceLastRead += 1
        if lastUpdateTime != 0 { intervalsMs.append((currentTime - lastUpdateTime) * 1000) } // raw, unclamped

        // Delta time. First frame (or first after a pause) → 0. Clamped so a long hitch can't teleport the square.
        let dt = lastUpdateTime == 0 ? 0 : min(currentTime - lastUpdateTime, 1.0 / 15.0)
        lastUpdateTime = currentTime
        guard let square, dt > 0 else { return } // `guard let square` unwraps the optional or exits

        var p = square.position
        p.x += velocity.dx * dt * speedFactor
        p.y += velocity.dy * dt * speedFactor

        let half = Self.squareSide / 2
        var bounced = false
        if p.x - half < 0 { p.x = half; velocity.dx = abs(velocity.dx); bounced = true }
        if p.x + half > size.width { p.x = size.width - half; velocity.dx = -abs(velocity.dx); bounced = true }
        if p.y - half < 0 { p.y = half; velocity.dy = abs(velocity.dy); bounced = true }
        if p.y + half > size.height { p.y = size.height - half; velocity.dy = -abs(velocity.dy); bounced = true }

        square.position = p
        if bounced && agentSummary.state == .none { // agent states keep a fixed colour
            colourIndex = (colourIndex + 1) % Self.palette.count
            square.color = Self.palette[colourIndex]
        }
    }

    // MARK: - Helpers

    private func layoutLabels() {
        let margin: CGFloat = 12
        let lineHeight: CGFloat = 18
        sharedLabel?.position = CGPoint(x: margin, y: margin)              // bottom line (Goal 3)
        buildLabel?.position = CGPoint(x: margin, y: margin + lineHeight)  // line above it
        agentLabel?.position = CGPoint(x: margin, y: margin + 2 * lineHeight) // PROTOTYPE agent-status
    }

    private func clampSquareIntoBounds() {
        guard let square else { return }
        let half = Self.squareSide / 2
        // max(…, half) handles a view smaller than the square without producing negative ranges.
        square.position.x = min(max(square.position.x, half), max(size.width - half, half))
        square.position.y = min(max(square.position.y, half), max(size.height - half, half))
    }

    private static func makeLabel() -> SKLabelNode {
        let label = SKLabelNode(fontNamed: "Menlo")
        label.fontSize = 13
        label.fontColor = NSColor(white: 0.75, alpha: 1)
        label.horizontalAlignmentMode = .left
        label.verticalAlignmentMode = .bottom
        return label
    }

    /// Builds an 8×8 grey-scale pixel-art texture (dark outline, light highlight, mid body).
    /// `.nearest` filtering keeps each art pixel a sharp block when scaled up to 6×6 pt.
    /// Returns nil only if CoreGraphics fails; the sprite then draws as a plain tinted square.
    private static func makePixelTexture() -> SKTexture? {
        let n = artPixels
        let rowBytes = n * 4 // RGBA, 8 bits per channel
        var bytes = [UInt8](repeating: 0, count: n * rowBytes)
        for row in 0..<n {          // CGImage row 0 is the TOP row
            for col in 0..<n {
                let edge = row == 0 || col == 0 || row == n - 1 || col == n - 1
                let highlight = (row == 1 || row == 2) && (col == 1 || col == 2) // top-left shine
                let grey: UInt8 = edge ? 90 : (highlight ? 255 : 200)
                let i = row * rowBytes + col * 4
                bytes[i] = grey; bytes[i + 1] = grey; bytes[i + 2] = grey; bytes[i + 3] = 255
            }
        }
        // `guard let a = …, let b = … else { … }` unwraps optionals or runs the else branch, which must exit.
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else {
            Log.render.error("render texture creation failed; using plain square")
            return nil
        }
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = .nearest
        return texture
    }
}
