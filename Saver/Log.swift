// Saver/Log.swift
// Unified-logging loggers for the saver (Contract §1/§4). Read them with:
//   log show --last 5m --style compact --predicate 'subsystem == "com.example.pixelsaver"'
//
// os.Logger is Apple's structured logger (think SLF4J/Python `logging`, but the OS stores it).
// Interpolated values are redacted as <private> by default; every value here is marked
// `privacy: .public` at the call site so `log show` can read it.
// Always log at `.notice` (or higher): `.info`/`.debug` lines are not persisted, so `log show` would drop them.

import os

enum Log {
    // An `enum` with no cases is Swift's idiom for a namespace (like a Java class with only static members).
    static let subsystem = "com.example.pixelsaver"

    static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
    static let render = Logger(subsystem: subsystem, category: "render")
    static let shared = Logger(subsystem: subsystem, category: "shared") // used from Goal 3
}
