// Saver/AgentStatusReader.swift
// PROTOTYPE (branch prototype/agent-status). Reads the per-session status files that Claude Code hooks write
// (prototypes/agent-status/agent-hook.sh) and boils them down to one scene state. READ ONLY, like SharedReader.
//
// Files: SharedPaths.agentsDir/<session_id>.json, each {"schemaVersion":1,"state":"working","updatedAt":"…"}.
// Polled every 1 s from the heartbeat. Each file is opened with RegularFileReader (non-blocking, regular files
// only), the same safe read as SharedReader, so a FIFO or a huge file can't hang or bloat the saver.

import Foundation

/// The scene-wide state. Ordered by priority: if any session needs you, that wins.
enum AgentSceneState: Int, Comparable {
    case none = 0, done, working, needsInput

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    init?(fileState: String) {
        switch fileState {
        case "working": self = .working
        case "needs_input": self = .needsInput
        case "done": self = .done
        default: return nil
        }
    }
}

/// The aggregate the scene shows: the highest-priority state plus how many sessions are in each.
struct AgentSummary: Equatable {
    var state: AgentSceneState = .none
    var needsInput = 0
    var working = 0
    var done = 0

    /// e.g. "agents: 1 needs you · 2 working", or "" when there are no live sessions.
    var label: String {
        var parts: [String] = []
        if needsInput > 0 { parts.append("\(needsInput) needs you") }
        if working > 0 { parts.append("\(working) working") }
        if done > 0 { parts.append("\(done) done") }
        return parts.isEmpty ? "" : "agents: " + parts.joined(separator: " · ")
    }
}

@MainActor
final class AgentStatusReader {
    /// A file not updated for this long is ignored (a crashed session must not show "working" forever).
    static let staleAfter: TimeInterval = 30 * 60
    static let maxBytes = 4 * 1024
    static let maxFiles = 32

    private let instanceTag: String
    private var last: AgentSummary?

    init(instanceTag: String) {
        self.instanceTag = instanceTag
    }

    /// Reads every status file and returns the summary. Logs only when the summary changes.
    func poll(now: Date = Date()) -> AgentSummary {
        let dir = SharedPaths.agentsDir
        // A missing folder just means no sessions. Listing a directory never blocks, unlike opening a FIFO.
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
            .sorted()
            .prefix(Self.maxFiles)

        var summary = AgentSummary()
        let decoder = SharedState.makeDecoder()
        for name in names {
            guard let data = Self.readSmallFile(dir + "/" + name),
                  let status = try? decoder.decode(AgentStatus.self, from: data),
                  now.timeIntervalSince(status.updatedAt) < Self.staleAfter,
                  let state = AgentSceneState(fileState: status.state)
            else { continue }
            switch state {
            case .needsInput: summary.needsInput += 1
            case .working: summary.working += 1
            case .done: summary.done += 1
            case .none: break
            }
            summary.state = max(summary.state, state)
        }

        if summary != last {
            last = summary
            Log.shared.notice("agent summary state=\(String(describing: summary.state), privacy: .public) needsInput=\(summary.needsInput, privacy: .public) working=\(summary.working, privacy: .public) done=\(summary.done, privacy: .public) files=\(names.count, privacy: .public) inst=\(self.instanceTag, privacy: .public)")
        }
        return summary
    }

    /// Non-blocking read of a small regular file, or nil.
    private static func readSmallFile(_ path: String) -> Data? {
        let opened = RegularFileReader.open(path)
        guard let fd = opened.fd else { return nil }
        defer { close(fd) }
        guard opened.kind == "file", opened.size <= Int64(maxBytes) else { return nil }
        var buffer = [UInt8](repeating: 0, count: maxBytes + 1)
        let n = Foundation.read(fd, &buffer, buffer.count)
        guard n > 0, n <= maxBytes else { return nil }
        return Data(buffer[0..<n])
    }
}
