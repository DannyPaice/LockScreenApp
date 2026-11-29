// Saver/Pacing.swift
// Runtime pacing switch (B2 fix rounds 4–5).
//
// Contract A12: the default render path is `dl` (our own display link driving SKRenderer, MetalSceneView.swift).
// The other variants stay selectable for experiments through a one-token file. Each activate() re-reads it, so
// ORCH can switch variants between saver runs without rebuilding:
//
//     <realHome>/.pixelsaver/pacing      e.g. "v0\n"
//
// Missing, unreadable, not a regular file, empty, or an unknown token → `dl` (the default). With no Metal device,
// PixelSaverView falls back to the SKView `v0` path and logs it (PacingVariant.noMetalFallback).
//
// realHome comes from getpwuid (SharedPaths.realHome, Contract §3), never NSHomeDirectory(), which points into the
// sandboxed host's container.
//
// A13.5: the file is opened with O_NONBLOCK and must be a regular file (fstat). A FIFO or device at that path would
// otherwise block the main thread in open(2)/read(2); a directory would fail later anyway. Anything that isn't a
// regular file counts as unreadable and is logged with `kind=`.
//
// Harness builds only (compile flag PIXELSAVER_HARNESS, A13.2; NOT DEBUG, because the installed build is Debug):
// the environment variable PIXELSAVER_PACING_FILE, if set and non-empty, replaces the path. It exists for the
// out-of-host harness, which can't move getpwuid's home. legacyScreenSaver never sets it, and in a normal build
// the code reading it doesn't exist.

import Foundation

/// The pacing strategies. `rawValue` is the token in the pacing file (like a Java enum with a string value).
enum PacingVariant: String {
    /// Per-display A1 rule (25 on 100 Hz, 30 on 60 Hz) with SKView's own loop. The first host build's behaviour.
    case v0
    /// A11 "common cadence": all active instances share one rate (100 + 60 Hz → 20), via preferredFramesPerSecond.
    case v6
    /// preferredFramesPerSecond = 30 on every SKView.
    case v30
    /// We drive the frames: a per-view NSView.displayLink, gated to every ceil(screenMax/30)-th tick, renders the
    /// scene through SKRenderer into a CAMetalLayer (MetalSceneView.swift). No SKView at all.
    case dl
    /// Fix 5 experiment lever (not the default): exactly `dl`, but with 2 frames in flight instead of 1. Still
    /// released by the presented handler, so nextDrawable still can't block (2 pending + 1 on screen = the layer's
    /// 3 drawables, and a new one is only requested with ≤ 1 pending). Use it only if the host shows `dl` skipping
    /// frames because presentation latency exceeds one frame (heartbeat dl: skippedNoSlot > 0, slotHoldMaxMs near
    /// 1000/target). Not verifiable in the harness this round: the screen was locked, every frame was dropped.
    case dl2

    /// True for the variants rendered by MetalSceneView (our display link + SKRenderer), false for SKView ones.
    var usesMetal: Bool { self == .dl || self == .dl2 }
    /// Frames allowed in flight (not yet presented or dropped) on the Metal path. A13.1: 1 for `dl`.
    var maxInFlight: Int { self == .dl2 ? 2 : 1 }

    /// A12: used when the file is missing, unreadable, not a regular file, empty or holds an unknown token.
    static let defaultVariant: PacingVariant = .dl
    /// A12: used when `dl` was chosen but no Metal device / command queue exists. The SKView path.
    static let noMetalFallback: PacingVariant = .v0
}

/// The result of one read of the pacing file. A `struct` is a value type (like a Java record).
struct PacingConfig {
    let path: String
    /// "realHome" normally; "env" when the harness-only PIXELSAVER_PACING_FILE override supplied the path.
    let source: String
    let readable: Bool
    /// errno from open(2), fstat(2) or read(2); 0 when the read succeeded or the file wasn't a regular file.
    let errnoValue: Int32
    /// File type from fstat: "file", "dir", "fifo", "chr", "blk", "sock", "link", "other"; "nil" if open failed.
    let kind: String
    /// The trimmed token, or nil if the file couldn't be read or was empty.
    let token: String?
    let variant: PacingVariant
    /// True when a token was read but isn't a known variant (it then falls back to the default, dl).
    let unknownToken: Bool

    static var defaultPath: String { SharedPaths.realHome + "/.pixelsaver/pacing" }

    /// Where to read from. `#if PIXELSAVER_HARNESS` is compile-time (like a C #ifdef): the override only exists in
    /// harness builds (`OTHER_SWIFT_FLAGS=-D PIXELSAVER_HARNESS`), never in the installed Debug build (A13.2).
    private static var pathAndSource: (String, String) {
        #if PIXELSAVER_HARNESS
        if let override = ProcessInfo.processInfo.environment["PIXELSAVER_PACING_FILE"], !override.isEmpty {
            return (override, "env")
        }
        #endif
        return (defaultPath, "realHome")
    }

    /// Reads the file with plain POSIX calls (like Python's os.open/os.fstat/os.read), so errno is exact.
    static func read() -> PacingConfig {
        let (path, source) = pathAndSource
        func unreadable(_ err: Int32, kind: String) -> PacingConfig {
            PacingConfig(path: path, source: source, readable: false, errnoValue: err, kind: kind, token: nil,
                         variant: .defaultVariant, unknownToken: false)
        }
        let opened = RegularFileReader.open(path)
        guard let fd = opened.fd else { return unreadable(opened.errnoValue, kind: opened.kind) }
        defer { close(fd) }
        guard opened.kind == "file" else { return unreadable(0, kind: opened.kind) }
        var buffer = [UInt8](repeating: 0, count: 256) // one short token; anything longer is not a valid variant
        let count = Foundation.read(fd, &buffer, buffer.count)
        guard count >= 0 else { return unreadable(errno, kind: opened.kind) }
        let text = String(decoding: buffer[0..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let token: String? = text.isEmpty ? nil : text
        let known = token.flatMap { PacingVariant(rawValue: $0.lowercased()) } // flatMap: nil stays nil
        return PacingConfig(path: path, source: source, readable: true, errnoValue: 0, kind: opened.kind, token: token,
                            variant: known ?? .defaultVariant, unknownToken: token != nil && known == nil)
    }
}

/// A13.5: open a path without ever blocking, and say what kind of file it is. Shared by the pacing file and the
/// Goal 3 shared-state reader (SharedReader.swift).
enum RegularFileReader {
    /// `fd` is nil when open(2) or fstat(2) failed (errnoValue says why). When `fd` is non-nil the CALLER closes it,
    /// whatever `kind` is; only `kind == "file"` should be read.
    struct Opened {
        let fd: Int32?
        let errnoValue: Int32
        let kind: String
        let size: Int64
    }

    static func open(_ path: String) -> Opened {
        // O_NONBLOCK: opening a FIFO for reading returns at once instead of waiting for a writer. O_CLOEXEC: the fd
        // never leaks into a child process. Neither changes how a regular file is read.
        let fd = Foundation.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return Opened(fd: nil, errnoValue: errno, kind: "nil", size: 0) }
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            let err = errno
            close(fd)
            return Opened(fd: nil, errnoValue: err, kind: "nil", size: 0)
        }
        // Swift doesn't import the S_ISREG() macro, so compare the file-type bits directly.
        let kind: String
        switch st.st_mode & S_IFMT {
        case S_IFREG: kind = "file"
        case S_IFDIR: kind = "dir"
        case S_IFIFO: kind = "fifo"
        case S_IFCHR: kind = "chr"
        case S_IFBLK: kind = "blk"
        case S_IFSOCK: kind = "sock"
        case S_IFLNK: kind = "link"
        default: kind = "other"
        }
        return Opened(fd: fd, errnoValue: 0, kind: kind, size: Int64(st.st_size))
    }
}
