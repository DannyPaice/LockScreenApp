// Shared/SharedState.swift
// Compiled into BOTH targets (saver + container app). Owner: ORCH. See Shared/Contract.md §2–3.

import Foundation

/// The JSON document the container app writes and the saver reads.
/// `Codable` is Swift's built-in (de)serialisation protocol — think Jackson/Gson annotations, but compiler-generated.
struct SharedState: Codable, Equatable {
    var schemaVersion: Int
    var message: String
    var updatedAt: Date
    var writer: String

    static let currentSchemaVersion = 1

    static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// One candidate location for the shared file (Contract §3).
struct SharedPathCandidate {
    let id: String
    let path: String
}

enum SharedPaths {
    /// The user's REAL home directory (e.g. /Users/alice), even inside the sandboxed saver host.
    /// NSHomeDirectory() would return the host's container instead, so never use it here.
    static var realHome: String {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else {
            return "/Users/\(NSUserName())"
        }
        return String(cString: dir)
    }

    /// Candidates in priority order. The app writes all of them; the saver tries all of them.
    static var candidates: [SharedPathCandidate] {
        let home = realHome
        return [
            SharedPathCandidate(id: "appSupport", path: home + "/Library/Application Support/PixelSaver/state.json"),
            SharedPathCandidate(id: "homeDot", path: home + "/.pixelsaver/state.json"),
            SharedPathCandidate(id: "usersShared", path: "/Users/Shared/PixelSaver/state-\(getuid()).json"),
        ]
    }
}

// MARK: - Prototype (branch prototype/agent-status): coding-agent status

/// One agent session's status file, written by prototypes/agent-status/agent-hook.sh (a Claude Code hook) as
/// `<agentsDir>/<session_id>.json`. State only, by design: the saver is a public display.
struct AgentStatus: Codable, Equatable {
    var schemaVersion: Int
    var state: String   // "working" | "needs_input" | "done"
    var updatedAt: Date
}

extension SharedPaths {
    /// Folder of per-session agent status files, next to state.json.
    static var agentsDir: String { realHome + "/Library/Application Support/PixelSaver/agents" }
}
