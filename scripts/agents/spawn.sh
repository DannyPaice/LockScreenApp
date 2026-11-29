#!/usr/bin/env bash
# Project-local wrapper around the interactive-subagents tmux pattern.
# Usage: scripts/agents/spawn.sh [--no-attach] <model>:<prompt-file> [<model>:<prompt-file> ...]
#   e.g. scripts/agents/spawn.sh --no-attach sonnet:scripts/agents/prompts/B1.md
# Each pane runs: claude --model <model> "<contents of prompt-file>"
# The prompt is passed via a file, so apostrophes/quotes in prompts are safe.
set -euo pipefail

SESSION="interactive-subagents"
ATTACH=true
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

if [ "${1:-}" == "--no-attach" ]; then
  ATTACH=false
  shift
fi

if [ "$#" -eq 0 ]; then
  echo "Usage: $0 [--no-attach] <model>:<prompt-file> ..." >&2
  exit 1
fi

# Validate all specs before touching tmux.
for SPEC in "$@"; do
  MODEL="${SPEC%%:*}"
  FILE="${SPEC#*:}"
  case "$MODEL" in opus|sonnet|haiku|fable) ;; *) echo "Unknown model '$MODEL' in '$SPEC'" >&2; exit 1 ;; esac
  [ -f "$ROOT/$FILE" ] || [ -f "$FILE" ] || { echo "Prompt file not found: $FILE" >&2; exit 1; }
done

if tmux has-session -t "$SESSION" 2>/dev/null; then
  echo "tmux session '$SESSION' already exists. Close it first (tmux kill-session -t $SESSION) so running agents aren't lost." >&2
  exit 1
fi

mkdir -p "$ROOT/.agents/done"

pane_cmd() {
  local model="$1" file="$2"
  [ -f "$ROOT/$file" ] && file="$ROOT/$file"
  # printf %q quotes the path safely for the pane's shell.
  printf 'cd %q && claude --model %q "$(cat %q)"' "$ROOT" "$model" "$file"
}

FIRST=true
for SPEC in "$@"; do
  MODEL="${SPEC%%:*}"
  FILE="${SPEC#*:}"
  CMD="$(pane_cmd "$MODEL" "$FILE")"
  if $FIRST; then
    tmux new-session -d -s "$SESSION" -n "workers" "$CMD"
    FIRST=false
  else
    tmux split-window -t "$SESSION:workers" "$CMD"
    tmux select-layout -t "$SESSION:workers" tiled
  fi
done

tmux set-option -t "$SESSION" mouse on >/dev/null

if $ATTACH; then
  tmux -CC attach-session -t "$SESSION"
else
  echo "Subagents spawned in tmux session '$SESSION'. Run 'tmux attach -t $SESSION' in Warp to interact (Ctrl-b d to detach; -CC control mode does not pass keys through in Warp)."
fi
