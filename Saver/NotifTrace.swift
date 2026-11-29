// Saver/NotifTrace.swift
// Process-wide, LOG-ONLY trace of the screen saver notifications. Installed once and never removed.
//
// Why: each PixelSaverView removes its observers when it tears down (Contract §4). With
// "Require password: Immediately", com.apple.screenIsLocked may arrive first and tear the instance down,
// after which no instance would log willstop/didstop/screenIsUnlocked. This trace keeps logging them, so
// Goal 2 can see the real ordering. It changes no instance behaviour.
//
// It also hosts the experimental PIXELSAVER_EXIT_ON_WILLSTOP exit (Contract §4, off by default), so the
// exit still fires when an earlier signal has already torn the instance down.

import AppKit

@MainActor
final class NotifTrace: NSObject { // NSObject subclass so it can be a selector-based observer (@objc)
    static let shared = NotifTrace() // singleton; a static `let` is created lazily, once (like a Java static holder)

    private static let names: [Notification.Name] = [
        "com.apple.screensaver.willstart", "com.apple.screensaver.didstart",
        "com.apple.screensaver.willstop", "com.apple.screensaver.didstop",
        "com.apple.screenIsLocked", "com.apple.screenIsUnlocked",
        "com.example.pixelsaver.newInstance",
    ].map { Notification.Name($0) }

    private var installed = false
    #if PIXELSAVER_EXIT_ON_WILLSTOP
    private var exitScheduled = false
    #endif

    /// Registers the trace observers the first time it is called; later calls do nothing.
    func installIfNeeded() {
        guard !installed else { return }
        installed = true
        let dnc = DistributedNotificationCenter.default()
        for name in Self.names { // each name explicitly; never `name: nil`
            dnc.addObserver(self, selector: #selector(onNotif(_:)), name: name, object: nil,
                            suspensionBehavior: .deliverImmediately)
        }
        Log.lifecycle.notice("notif trace installed pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public) names=\(Self.names.count, privacy: .public)")
    }

    @objc private func onNotif(_ note: Notification) {
        let object = note.object as? String
        Log.lifecycle.notice("notif \(note.name.rawValue, privacy: .public) (trace) pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public) object=\(object ?? "nil", privacy: .public) live=\(InstanceRegistry.liveCount, privacy: .public) active=\(InstanceRegistry.activeCount, privacy: .public)")

        #if PIXELSAVER_EXIT_ON_WILLSTOP
        // Exit only in a process that hosts a real (≥ 400×300, non-preview) instance, i.e. not System Settings' preview.
        if note.name.rawValue == "com.apple.screensaver.willstop", !exitScheduled,
           InstanceRegistry.hasFullSizeNonPreviewInstance {
            exitScheduled = true
            Log.lifecycle.notice("teardown PIXELSAVER_EXIT_ON_WILLSTOP: exit(0) in 2 s pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public)")
            // Delayed 2 s: an immediate exit made the host relaunch the saver into a black screen (known-issues Q1).
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { exit(0) }
        }
        #endif
    }
}
