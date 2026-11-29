#!/bin/bash
# prototypes/agent-status/agent-hook.sh: a Claude Code hook that tells the saver what this session is doing.
#
# Usage (from a hook in .claude/settings.local.json): agent-hook.sh working|needs_input|done|end
# Claude Code passes the event as JSON on stdin; only `session_id` is used.
#
# Writes ~/Library/Application Support/PixelSaver/agents/<session_id>.json:
#   {"schemaVersion":1,"state":"working","updatedAt":"2026-11-29T10:00:00Z"}
# Privacy: the state only. No prompt text, paths, tool input or project name ever leaves the hook payload.
# `end` deletes the file. It always exits 0 and prints nothing, so it can never block or clutter Claude Code.

state="$1"
dir="$HOME/Library/Application Support/PixelSaver/agents"

# plutil (ships with macOS) reads JSON too, so there is no jq dependency.
sid=$(plutil -extract session_id raw -o - - 2>/dev/null)
sid=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9-' | cut -c1-64)
[ -n "$sid" ] || exit 0

case "$state" in
  working|needs_input|done) ;;
  end) rm -f "$dir/$sid.json"; exit 0 ;;
  *) exit 0 ;;
esac

mkdir -p "$dir" 2>/dev/null || exit 0
tmp="$dir/.$sid.$$.tmp"
printf '{"schemaVersion":1,"state":"%s","updatedAt":"%s"}\n' "$state" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$tmp" 2>/dev/null \
  && mv -f "$tmp" "$dir/$sid.json" 2>/dev/null   # rename is atomic: the saver never sees a half-written file
rm -f "$tmp" 2>/dev/null
exit 0
