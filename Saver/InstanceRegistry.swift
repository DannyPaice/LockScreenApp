// Saver/InstanceRegistry.swift
// In-process list of every PixelSaverView ever created, held WEAKLY (Contract §4 "Instance guard").
//
// Why: since Sonoma the host creates a new ScreenSaverView on every activation and never destroys
// the old one (known-issues Q1). When a new full-size instance starts, it uses this registry
// to find the older ones and lame-duck them (tear them down permanently).
//
// `weak` = the registry does not keep the view alive (like java.lang.ref.WeakReference).
// When the view is deallocated, the reference automatically becomes nil.

import AppKit

@MainActor // all access happens on the main thread, like all AppKit view code
enum InstanceRegistry {
    /// Wrapper so we can keep weak references inside an array.
    private final class WeakBox {
        weak var view: PixelSaverView?
        init(_ view: PixelSaverView) { self.view = view }
    }

    private static var boxes: [WeakBox] = []
    private static var nextSequence = 0
    /// uuidString of every instance ever created in this process. Never pruned (36 bytes per instance), so a
    /// late newInstance post from an in-process instance that has already been deallocated is still recognised
    /// as in-process (Contract §4 A7). A `Set` is like Java's HashSet / Python's set.
    private static var knownUUIDs: Set<String> = []

    /// Adds a view and returns its creation sequence number (0, 1, 2 …); a higher number means newer.
    static func register(_ view: PixelSaverView) -> Int {
        prune()
        boxes.append(WeakBox(view))
        knownUUIDs.insert(view.instanceID.uuidString)
        nextSequence += 1
        return nextSequence - 1
    }

    /// Instances still allocated in this process (including lame ducks, deferred/too-small ones and the caller).
    static var liveCount: Int {
        prune()
        return boxes.count
    }

    /// Instances currently rendering (SKView attached and heartbeat running).
    static var activeCount: Int { activeInstances.count }

    /// The instances currently rendering, oldest first. A11: the frame-rate rule uses all their screens.
    static var activeInstances: [PixelSaverView] {
        prune()
        return boxes.compactMap { $0.view }.filter { $0.isActive }
    }

    /// True if `uuidString` belongs to an instance created in this process (A7: such newInstance posts are
    /// ignored; in-process ordering is the registry's job, via `sequence`).
    static func contains(uuidString: String) -> Bool {
        knownUUIDs.contains(uuidString)
    }

    /// True if any live instance is full-size: not too small (A10), not flagged as a preview, and at least
    /// 400×300 pt (A9: isPreview is unreliable, so the size check is required too). Used by the
    /// experimental PIXELSAVER_EXIT_ON_WILLSTOP exit.
    static var hasFullSizeNonPreviewInstance: Bool {
        prune()
        return boxes.contains { box in
            guard let v = box.view else { return false }
            return !v.isTooSmall && !v.isPreview && v.frame.width >= 400 && v.frame.height >= 300
        }
    }

    /// Every live instance OLDER than `view` (lower sequence number) on display `displayKey`, excluding `view`.
    /// Contract §4 A3/A8: instances on other displays, or of another size (the preview), are left alone.
    static func olderInstances(than view: PixelSaverView, onDisplay displayKey: String) -> [PixelSaverView] {
        prune()
        // compactMap = map + drop nils (like Java streams' map(...).filter(Objects::nonNull)).
        return boxes.compactMap { $0.view }.filter {
            $0 !== view && $0.sequence < view.sequence && $0.matchDisplayKey == displayKey
        }
    }

    /// Drops entries whose view has been deallocated.
    private static func prune() {
        boxes.removeAll { $0.view == nil }
    }
}
