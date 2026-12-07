# 00 — Charter

## The problem

AI coding agents now run unattended for many minutes: a refactor, a test-fix loop, a long build. macOS idle-sleeps after a few minutes without keyboard or mouse input, and sleep pauses the agent. The usual workarounds each fail in their own way:
- Running `caffeinate` by hand: you forget to stop it, and the laptop stays awake all night.
- An always-on keep-awake app: the Mac never sleeps, even when nothing is running.
- Walking around with the lid open.

What's wanted is narrow: **awake exactly while an agent is working, and asleep otherwise, with no way to get stuck awake.**

[jmslau/claude-caffeine](https://github.com/jmslau/claude-caffeine) (commit `c124886`, 2026-08-22) does this for Claude Code and Cursor and adds lid-closed mode. Lid-closed mode needs root. The way it gets root (a passwordless sudoers rule for a script in the user's home folder) means anything running as the user can run commands as root without a password. That's a bigger problem than the one being solved ([02](02-security-model.md)).

## What it does

**Input:** hook events from a coding agent ("prompt submitted", "tool about to run", "agent stopped"), each carrying a session id on stdin.

**Output:**
1. While a session is working, exactly one `caffeinate -i` process for it, which prevents idle sleep only.
2. When the session stops, exits, crashes, or goes quiet for longer than the idle timeout, no process for it.
3. A menu bar view of which sessions hold locks and for how long, with manual controls.

## Scope

### In
- macOS 13 or later, on Apple silicon (tested) and Intel (should work; not tested **[verify]**).
- Agents with lifecycle hooks:
  - Claude Code, as a plugin. This covers the terminal CLI and the Claude app's Code tab.
  - Codex, agy (Antigravity CLI) and Cursor, through hook entries in their user config files.
- Manual timed holds for surfaces without hooks (Claude app chat, Cowork).
- A menu bar app: status, holds, idle timeout, connecting agents.

### Out (deliberately)
- **Lid-closed operation without an external display.** It needs `pmset disablesleep`, which needs root, and it stops a closed laptop from cooling. Clamshell mode (power plus an external display) already keeps a closed Mac awake with no privilege ([08](08-implementation-notes.md) § 2).
- **Anything that needs root, a privileged helper or a sudoers entry.** This is the project's main constraint, not a temporary gap.
- **Editing shell profiles, or typing into the agent.** The original's auto-resume does both. Out.
- **Preventing display sleep.** The screen can turn off; only system idle sleep is held (`caffeinate -i`, not `-d`).
- **Cost tracking.** The original estimates API spend from session logs. It's unrelated to keeping the Mac awake.
- **Linux and Windows.** `caffeinate` and its `-w` and `-t` behaviour are what make the design simple.

### Why this scoping holds up
Every narrowing serves one rule: **every lock MUST have an end that doesn't depend on NoDoze running correctly later.** Root-level settings like `disablesleep` persist past a crash. A `caffeinate` process does not. One small script with no daemon and no shared state beyond pid files leaves nothing to fail into the "stuck awake" state.

## Non-goals

- Matching the original feature for feature. Lid-closed mode and cost tracking are dropped on purpose.
- Supporting every agent. An agent without hooks gets manual holds, not process-watching heuristics ([08](08-implementation-notes.md) § 6).
- Notarized distribution. It's a build-it-yourself tool for now ([06](06-roadmap.md)).

## Success criteria

NoDoze is done for a release when all of these hold:

1. **MUST:** No code path runs as root or asks for a password. Checked by reading: `grep -rn 'sudo\|osascript\|administrator' skills app` finds only comments and the skill's "never run sudo" rule.
2. **MUST:** A lock ends when its agent exits, with no Stop hook (`test.sh`: "lock outlived the agent").
3. **MUST:** A lock ends after the idle timeout with no hook activity (`caffeinate -t`, bounded to 60–86400 s by `nodoze.sh`).
4. **MUST:** Hook input can't reach outside `~/.nodoze/` (`test.sh`: bad id and bad agent name cases).
5. **MUST:** NoDoze never kills a process it didn't start (`test.sh`: PID-reuse guard).
6. **MUST:** Connecting an agent never loses existing config:
   - a backup is written first
   - only NoDoze's entries change
   - an unparseable file is left byte for byte (`NoDoze --self-test`)
7. **SHOULD:** Each supported agent verified in a live session ([05](05-testing.md)). Done for Claude Code; Codex and agy verified headless; Cursor is open.
8. **SHOULD:** The menu bar shows the state at a glance (steam means a lock is held) and works in light and dark mode.
