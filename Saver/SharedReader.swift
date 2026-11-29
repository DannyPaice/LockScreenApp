// Saver/SharedReader.swift
// Goal 3: read the container app's shared JSON (Contract §2) from every candidate path (Contract §3) and turn the
// result into the on-screen `shared: …` line. READ ONLY: the saver never writes, creates or deletes anything.
//
// Every candidate is tried on every read, because the point of the spike is to find out which paths the sandboxed
// host (legacyScreenSaver) can actually read. Per candidate it records: id, path, readable, errno from open(2),
// decode success, message, updatedAt and an error string. The display uses the FIRST candidate (priority order)
// that decoded.
//
// How a file is read (A13.5, like the pacing file): open(O_RDONLY | O_NONBLOCK | O_CLOEXEC), fstat, regular files
// only, at most 64 KiB, read from that same fd. Re-opening by path with Data(contentsOf:) or FileManager would
// block the main thread forever if someone put a FIFO at a candidate path, and this runs every 5 s on the main
// thread. For a regular file the errno values are the ones open(path, O_RDONLY) gives (ENOENT 2, EACCES 13,
// EPERM 1 for a sandbox denial).
//
// Harness builds only (compile flag PIXELSAVER_HARNESS, never the installed build): the environment variable
// PIXELSAVER_SHARED_DIR_OVERRIDE=<dir> swaps the candidate list for the same three ids under <dir>:
//   <dir>/appSupport/state.json, <dir>/homeDot/state.json, <dir>/usersShared/state-<uid>.json
// so the harness can test missing / bad / changing files without touching the user's real files.

import Foundation

/// One candidate's read result. `Equatable` (compiler-generated ==, like a Java record's equals) lets the reader
/// log a candidate again only when its result changed.
struct CandidateResult: Equatable {
    let id: String
    let path: String
    /// open(2) and fstat(2) succeeded, it is a regular file, and read(2) succeeded.
    let readable: Bool
    /// errno from open(2) (or fstat/read if those failed); 0 otherwise.
    let errnoValue: Int32
    /// fstat file type ("file", "dir", "fifo", …) or "nil" when open failed.
    let kind: String
    let decoded: Bool
    let message: String?
    let updatedAt: Date?
    /// nil when the candidate decoded; otherwise a short reason.
    let error: String?
}

/// Reads all candidates and remembers the last results, so it logs only what changed. One per active instance:
/// created in activate(), dropped in teardown, so a restart logs a fresh first read.
@MainActor
final class SharedReader {
    /// Contract §2's document is ~130 bytes; anything this big is not ours.
    static let maxBytes = 64 * 1024

    private let instanceTag: String
    private var lastResults: [CandidateResult]?
    private var lastSummary: String?

    init(instanceTag: String) {
        self.instanceTag = instanceTag
    }

    // MARK: - Candidates

    /// Contract §3's list (SharedPaths.candidates, realHome from getpwuid), or the harness-only override.
    static var candidatesAndSource: (candidates: [SharedPathCandidate], source: String) {
        #if PIXELSAVER_HARNESS
        if let dir = ProcessInfo.processInfo.environment["PIXELSAVER_SHARED_DIR_OVERRIDE"], !dir.isEmpty {
            return ([
                SharedPathCandidate(id: "appSupport", path: dir + "/appSupport/state.json"),
                SharedPathCandidate(id: "homeDot", path: dir + "/homeDot/state.json"),
                SharedPathCandidate(id: "usersShared", path: dir + "/usersShared/state-\(getuid()).json"),
            ], "env")
        }
        #endif
        return (SharedPaths.candidates, "realHome")
    }

    // MARK: - Reading (no logging, no state)

    /// Tries every candidate, in priority order.
    static func readAll() -> [CandidateResult] {
        candidatesAndSource.candidates.map(read)
    }

    static func read(_ candidate: SharedPathCandidate) -> CandidateResult {
        func result(readable: Bool, errno err: Int32, kind: String, error: String) -> CandidateResult {
            CandidateResult(id: candidate.id, path: candidate.path, readable: readable, errnoValue: err, kind: kind,
                            decoded: false, message: nil, updatedAt: nil, error: error)
        }
        let opened = RegularFileReader.open(candidate.path)
        guard let fd = opened.fd else {
            return result(readable: false, errno: opened.errnoValue, kind: opened.kind,
                          error: "open: " + String(cString: strerror(opened.errnoValue)))
        }
        defer { close(fd) }
        guard opened.kind == "file" else {
            return result(readable: false, errno: 0, kind: opened.kind, error: "not a regular file (\(opened.kind))")
        }
        guard opened.size <= Int64(maxBytes) else {
            return result(readable: true, errno: 0, kind: opened.kind, error: "too large (\(opened.size) bytes)")
        }

        // Read from the vetted fd until EOF (at most maxBytes + 1, so a file that grew is still caught).
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count <= maxBytes {
            let n = Foundation.read(fd, &buffer, buffer.count)
            if n < 0 {
                let err = errno
                return result(readable: false, errno: err, kind: opened.kind, error: "read: " + String(cString: strerror(err)))
            }
            if n == 0 { break }
            data.append(contentsOf: buffer[0..<n])
        }
        guard data.count <= maxBytes else {
            return result(readable: true, errno: 0, kind: opened.kind, error: "too large (> \(maxBytes) bytes)")
        }

        do {
            let state = try SharedState.makeDecoder().decode(SharedState.self, from: data)
            return CandidateResult(id: candidate.id, path: candidate.path, readable: true, errnoValue: 0,
                                   kind: opened.kind, decoded: true, message: state.message,
                                   updatedAt: state.updatedAt, error: nil)
        } catch {
            return result(readable: true, errno: 0, kind: opened.kind, error: "decode: " + Self.describe(error))
        }
    }

    // MARK: - Poll (logging + label text)

    /// Reads every candidate, logs (per-candidate lines on the first read and then only for candidates whose result
    /// changed; the summary whenever it changes) and returns the text for the on-screen shared line.
    func poll() -> String {
        let results = Self.readAll()
        let previous = lastResults
        lastResults = results

        for (index, r) in results.enumerated() {
            let changed = previous.map { index >= $0.count || $0[index] != r } ?? true // `?? true`: first read
            guard changed else { continue }
            let message = r.message.map { "\"\(Self.oneLine($0, max: 200))\"" } ?? "nil"
            let updatedAt = r.updatedAt.map { Self.iso.string(from: $0) } ?? "nil"
            let err = r.error.map { "\"\(Self.oneLine($0, max: 200))\"" } ?? "nil"
            Log.shared.notice("shared read id=\(r.id, privacy: .public) path=\(r.path, privacy: .public) readable=\(r.readable, privacy: .public) errno=\(r.errnoValue, privacy: .public) decoded=\(r.decoded, privacy: .public) message=\(message, privacy: .public) updatedAt=\(updatedAt, privacy: .public) err=\(err, privacy: .public) kind=\(r.kind, privacy: .public) inst=\(self.instanceTag, privacy: .public)")
        }

        let first = results.first { $0.decoded }
        let okIds = results.filter { $0.decoded }.map { $0.id }
        let summary = "first=\(first?.id ?? "none") okIds=\(okIds.isEmpty ? "none" : okIds.joined(separator: ","))"
        if summary != lastSummary || previous.map({ $0 != results }) ?? true {
            // Logged when the summary changes, and also with each batch of changed lines (e.g. a new updatedAt),
            // so every change has a summary right after it.
            lastSummary = summary
            Log.shared.notice("shared summary \(summary, privacy: .public) host=\(Bundle.main.bundleIdentifier ?? "nil", privacy: .public) source=\(Self.candidatesAndSource.source, privacy: .public) inst=\(self.instanceTag, privacy: .public)")
        }

        guard let first, let message = first.message, let updatedAt = first.updatedAt else {
            return "shared: none (see log)"
        }
        return "shared: \"\(Self.oneLine(message, max: 80))\" · \(Self.clock.string(from: updatedAt)) · via \(first.id)"
    }

    // MARK: - Formatting helpers

    /// ISO-8601 in UTC for the log, e.g. 2026-11-28T14:28:36Z (the JSON's own format).
    private static let iso = ISO8601DateFormatter()

    /// Local wall-clock time for the label, e.g. 01:28:36. en_US_POSIX keeps the 24-hour pattern fixed.
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// Newlines and tabs become spaces; longer text is cut with "…".
    private static func oneLine(_ text: String, max: Int) -> String {
        let flat = text.map { $0.isNewline || $0 == "\t" ? " " : String($0) }.joined()
        return flat.count > max ? String(flat.prefix(max)) + "…" : flat
    }

    /// A short, single-line description of a decoding error (DecodingError's default text is long and nested).
    private static func describe(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else { return String(describing: error) }
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.stringValue }.joined(separator: ".")
        }
        switch decodingError {
        case .dataCorrupted(let c): return "dataCorrupted at '\(path(c))': \(c.debugDescription)"
        case .keyNotFound(let key, let c): return "keyNotFound '\(key.stringValue)' at '\(path(c))'"
        case .typeMismatch(let type, let c): return "typeMismatch \(type) at '\(path(c))': \(c.debugDescription)"
        case .valueNotFound(let type, let c): return "valueNotFound \(type) at '\(path(c))'"
        @unknown default: return String(describing: decodingError)
        }
    }
}
