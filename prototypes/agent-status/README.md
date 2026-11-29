# Prototype: the saver shows what Claude Code is doing

A throwaway prototype on the branch `prototype/agent-status`; it isn't in `main`. It tests whether the saver can be a "your agent needs you" signal you can see from across the room.

## How it works

```
Claude Code hook ──▶ agent-hook.sh <state> ──▶ ~/Library/Application Support/PixelSaver/agents/<session_id>.json
                                                         │ saver polls every 1 s (AgentStatusReader.swift)
                                                         ▼
                                              the square changes colour and motion
```

| Hook event | State | Square |
|---|---|---|
| `UserPromptSubmit`, `PreToolUse`, `PostToolUse` | `working` | orange ("cooking") |
| `PermissionRequest`, `Notification` (permission prompt, elicitation) | `needs_input` | red, gentle pulse, slower |
| `Stop` | `done` | green, slow |
| `SessionEnd` | file deleted | back to rainbow |
| no live sessions | none | rainbow (the spike's normal look) |

- **Idle prompts are left out on purpose.** Claude Code also fires `Notification` with `idle_prompt` about 60 s after every finished reply. Mapping that to red made every finished session turn red, so red now means only "blocked on you", and a finished session stays green.
- **Several sessions:** the most urgent one wins (needs you > working > done). The third label line shows the counts, e.g. `agents: 1 needs you · 1 working`.
- **Privacy:** each file holds only the state and a timestamp. Nothing from the prompt, the files or the tools is written.
- **Stale files:** a file not updated for 30 minutes is ignored.

## Enabling it

- The hooks are in `.claude/settings.local.json` in this repo. That file is git-ignored, and it only affects Claude Code sessions run in this folder.
- The hooks are `async`, so they never slow Claude Code down.
- To use it from every project, copy the `hooks` block into `~/.claude/settings.json`, with the script's absolute path in place of `$CLAUDE_PROJECT_DIR`.

## Faking states by hand

```bash
H=~/Documents/ScreenSaver/prototypes/agent-status/agent-hook.sh   # full path: works from any folder
echo '{"session_id":"fake"}' | $H needs_input   # red pulse
echo '{"session_id":"fake"}' | $H working       # orange
echo '{"session_id":"fake"}' | $H done          # green
echo '{"session_id":"fake"}' | $H end           # removed
/usr/bin/log show --predicate 'subsystem == "com.example.pixelsaver"' --last 5m | grep "agent summary"
```

## Tested on 2026-11-29 (real host, macOS 27.2.1)

- **Orange** while Claude was working, and **green** after the reply finished, both shown behind the lock screen.
- A **red pulse** appeared, but it came from this session's idle notification rather than a permission prompt, which led to dropping `idle_prompt` (above).
- **After that change, both passed:** a finished session stays `done` (green) past the 60 s idle notification, and a real permission prompt shows red.
- Added to the Notion PRD as a P2 future feature ("Agent status").

## Known gaps

- **Sleep:** if the Mac sleeps, Claude Code stops too. The display-off timer has to be longer than the saver delay, and system sleep has to be prevented while a task runs. `caffeinate` was out of scope.
- **Long tool calls:** a single tool call longer than 30 minutes sends no hooks, so its session drops to stale.
- **Signal only:** the saver can't take a reply, because any input dismisses it. You still unlock and answer.
- **Auto mode:** in auto or accept-edits mode most tool calls don't ask permission, so `needs_input` only shows for real questions and for prompts that are still asked.
- **Crashes:** a session that crashes leaves its last state showing for up to 30 minutes.
