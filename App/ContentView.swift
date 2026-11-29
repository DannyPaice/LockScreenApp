// App/ContentView.swift
// The single window: message field, write button, one result row per candidate path.

import SwiftUI
import AppKit

struct ContentView: View {
    // @State: SwiftUI-owned mutable storage. Changing it re-runs `body` to redraw the UI
    // (similar to a reactive variable in a UI framework; views themselves are immutable structs).
    @State private var message = "hello"
    @State private var results: [WriteResult] = []

    // `body` describes the UI declaratively; SwiftUI calls it whenever state changes.
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                // `$message` is a Binding: a two-way link so typing updates `message`.
                TextField("message", text: $message)
                    .textFieldStyle(.roundedBorder)
                Button("Write shared state") {
                    results = writeSharedState(message: message)
                }
                .keyboardShortcut(.defaultAction)
            }

            if results.isEmpty {
                Text("Nothing written yet.").foregroundStyle(.secondary)
            }
            // ForEach builds one row view per element (WriteResult is Identifiable).
            ForEach(results) { r in
                ResultRow(result: r)
            }
            Spacer()
        }
        .padding()
        .frame(minWidth: 560, minHeight: 240)
    }
}

struct ResultRow: View {
    let result: WriteResult

    var body: some View {
        HStack(alignment: .top) {
            Text(result.error == nil ? "✅" : "❌")
            VStack(alignment: .leading, spacing: 2) {
                Text(result.id).bold()
                Text(result.path).font(.caption).textSelection(.enabled)
                if let e = result.error {
                    Text("\(e.localizedDescription) [\(e.domain) \(e.code)]")
                        .font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            Button("Reveal") { reveal() }
        }
    }

    /// Opens the containing folder in Finder, selecting the file if it exists.
    private func reveal() {
        let url = URL(fileURLWithPath: result.path)
        if FileManager.default.fileExists(atPath: result.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }
}
