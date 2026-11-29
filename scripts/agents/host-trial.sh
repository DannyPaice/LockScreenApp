#!/usr/bin/env bash
# Unattended host trial runner (ORCH). Starts the real screen saver once per pacing variant,
# lets it run, dismisses it, and saves the saver's unified-log lines per variant.
# Usage: scripts/agents/host-trial.sh [-s seconds] variant [variant ...]
#   e.g. scripts/agents/host-trial.sh -s 40 v0 v6 v30 dl
# Notes:
# - Writes the token to ~/.pixelsaver/pacing before each run (read by the saver at activate()).
# - Keeps runs < 60 s so the "require password after 60 s" lock never engages.
# - Tries to dismiss via `caffeinate -u`. That does NOT work on macOS 27 (FINDINGS.md finding 12),
#   so a person must move the mouse. It never kills saver processes: that leaves macOS stuck in
#   "Screen Saver Already Running" (FINDINGS.md finding 11, Contract A14).
set -uo pipefail

SECS=40
if [ "${1:-}" == "-s" ]; then SECS="$2"; shift 2; fi
[ "$#" -gt 0 ] || { echo "usage: $0 [-s secs] variant..." >&2; exit 1; }
[[ -n "${HOME:-}" && -d "$HOME" ]] || { echo "HOME missing" >&2; exit 1; }

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/.agents/evidence/trials"
mkdir -p "$OUT" "$HOME/.pixelsaver"
LOG=/usr/bin/log
PRED='subsystem == "com.example.pixelsaver"'

for V in "$@"; do
  printf '%s\n' "$V" > "$HOME/.pixelsaver/pacing"
  START="$(date '+%Y-%m-%d %H:%M:%S')"
  echo "=== trial $V start=$START secs=$SECS"
  caffeinate -d -t $((SECS + 20)) &   # keep displays awake during the trial
  CAF=$!
  open -a /System/Library/CoreServices/ScreenSaverEngine.app
  sleep "$SECS"
  caffeinate -u -t 2                    # simulate user activity -> saver should get willstop
  sleep 8
  if "$LOG" show --start "$START" --style compact --predicate "$PRED" 2>/dev/null | grep -q 'trigger=willstop'; then
    echo "    dismissed via user-activity (willstop seen)"
  else
    echo "    no willstop after user-activity; waiting for a person to move the mouse (no kill, A14)"
    until "$LOG" show --start "$START" --style compact --predicate "$PRED" 2>/dev/null | grep -q 'trigger=willstop'; do sleep 5; done
  fi
  kill "$CAF" 2>/dev/null || true
  "$LOG" show --start "$START" --style compact --predicate "$PRED" > "$OUT/trial-$V.log" 2>/dev/null
  echo "    lines=$(wc -l < "$OUT/trial-$V.log" | tr -d ' ')"
  grep -E 'pacing file|:render\] heartbeat|occlusion' "$OUT/trial-$V.log" \
    | sed -E 's/^[0-9-]+ ([0-9:.]+) .*\] /\1 /' | sed -E 's/ (uuid|object)=[^ ]+//g' | head -40
  sleep 10                              # let the host settle between trials
done
rm -f "$HOME/.pixelsaver/pacing"
echo "=== done (pacing file removed; saver falls back to default)"
