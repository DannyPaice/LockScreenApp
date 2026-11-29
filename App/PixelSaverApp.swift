// App/PixelSaverApp.swift
// Container app (Goal 3 writer). Owner: B3. See Shared/Contract.md §2-3.

import SwiftUI
import AppKit
import OSLog

/// Logger for the container app (Contract §1: subsystem com.example.pixelsaver, category "app").
let appLog = Logger(subsystem: "com.example.pixelsaver", category: "app")

/// Outcome of writing one candidate path.
struct WriteResult: Identifiable {
    let id: String        // candidate id, e.g. "appSupport"
    let path: String
    let error: NSError?   // nil == success
}

/// Writes the state to ALL candidate paths (Contract §3). Pure logic, no UI, so both the
/// window and the --write automation mode share it.
func writeSharedState(message: String) -> [WriteResult] {
    let state = SharedState(schemaVersion: SharedState.currentSchemaVersion,
                            message: message,
                            updatedAt: Date(),
                            writer: "PixelSaverApp 0.1")
    return SharedPaths.candidates.map { c in
        let url = URL(fileURLWithPath: c.path)
        var failure: NSError?
        do {
            // Like Java's Files.createDirectories / Python's os.makedirs(exist_ok=True).
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try SharedState.makeEncoder().encode(state)
            try data.write(to: url, options: .atomic)
        } catch {
            failure = error as NSError
        }
        if let e = failure {
            appLog.error("write \(c.id, privacy: .public) \(c.path, privacy: .public) FAIL \(e.domain, privacy: .public) \(e.code, privacy: .public) \(e.localizedDescription, privacy: .public)")
        } else {
            appLog.info("write \(c.id, privacy: .public) \(c.path, privacy: .public) OK")
        }
        return WriteResult(id: c.id, path: c.path, error: failure)
    }
}

/// Automation mode: `PixelSaverApp --write <message>`. Runs before any window exists.
/// Called from the App initializer; never returns when the flag is present.
func runAutomationIfRequested() {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: "--write") else { return }
    let message = i + 1 < args.count ? args[i + 1] : "hello"
    let results = writeSharedState(message: message)
    for r in results {
        if let e = r.error {
            // Keep it one line even if the description has newlines.
            let desc = e.localizedDescription.replacingOccurrences(of: "\n", with: " ")
            print("WRITE \(r.id) \(r.path) FAIL \(e.domain) \(e.code) \(desc)")
        } else {
            print("WRITE \(r.id) \(r.path) OK")
        }
    }
    fflush(stdout)
    exit(results.allSatisfy { $0.error == nil } ? 0 : 1)
}

// @main marks the program entry point (like `public static void main` in Java).
// `App` is SwiftUI's top-level protocol; `body` declares the scenes (windows).
@main
struct PixelSaverApp: App {
    init() {
        runAutomationIfRequested()
    }

    var body: some Scene {
        // A Scene is a window container; WindowGroup makes one regular window.
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 640, height: 320)
    }
}
