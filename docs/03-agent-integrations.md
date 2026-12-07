# 03 — Agent integrations

All agents use the same engine, `nodoze.sh start|stop <agent>`. What differs is how each agent learns to call it, which events it fires, and which field carries the session id.

## Summary

| Agent | Config | Start events | Stop events | Id field | Hook form | Live-tested |
| --- | --- | --- | --- | --- | --- | --- |
| Claude Code (CLI and Claude app Code tab) | Plugin `nodoze@nodoze-local`, user scope | `UserPromptSubmit`, `PreToolUse` (`*`) | `Stop`, `StopFailure`, `SessionEnd` | `session_id` | exec (`args`), no shell | **Yes** |
| Codex | `~/.codex/hooks.json` | `UserPromptSubmit`, `PreToolUse` (`.*`) | `Stop`, `Interrupt`, `SessionEnd` | `session_id` | shell command (`$SHELL -lc`) | Headless (`codex exec`) |
| agy (Antigravity CLI) | `~/.gemini/config/hooks.json` | `PreInvocation` | `Stop` | `conversationId` | shell command (`sh -c`) | Headless (`agy -p`) |
| Cursor (local agents) | `~/.cursor/hooks.json` | `beforeSubmitPrompt`, `afterFileEdit`, `afterMCPExecution` | `stop` | `conversation_id` | shell command | No **[verify]** |

Event names come from each tool's installed hook format on the development machine:
- **Codex:** codex-cli 0.166.0, existing `~/.codex/hooks.json` entries, `[[hooks.*]]` in `config.toml`, and the hook input schemas in the Codex source (`codex-rs/hooks/schema/generated`).
- **agy:** 1.5.24, the hooks reference built into the binary. Its global customization root is `~/.gemini/config/`; a workspace can also have `.agents/hooks.json`.
- **Cursor:** the existing `~/.cursor/hooks.json`, `version: 1`.

Codex and agy were then run headless with NoDoze's hooks (2026-12-07, [05](05-testing.md) § Manual checks): the lock was held during the turn and released on `Stop`. Cursor is still unverified **[verify]**.

## Claude Code

Installed as a plugin, so `~/.claude/settings.json` is never edited. User-scope plugins load in both the terminal CLI and the Claude app's Code tab, so one install covers both. This was confirmed live: a Code-tab session's lock showed up in `nodoze.sh status` after install ([05](05-testing.md)).

`hooks/hooks.json` uses the exec form (`"command"` plus `"args"`). Claude Code then spawns the script directly, so `$PPID` is the Claude Code process and `-w` follows it exactly. The plugin also ships the `nodoze` skill. Ask "is my Mac being kept awake?" or "let my Mac sleep now" and Claude runs `nodoze.sh status` or `stop-all`.

**Install:** the app's **Install** button does this:
1. Copies the bundled plugin to `~/.nodoze/plugin`, a stable source that survives moving the app.
2. Runs `claude plugin marketplace add`, or `marketplace update` if it's already added.
3. Runs `claude plugin install nodoze@nodoze-local`.

GUI apps don't inherit your shell `PATH`, so the app looks for `claude` in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and `~/.claude/local`. **Uninstall** reverses the steps. Sessions started before an install don't load the plugin until they restart.

## Codex, agy, Cursor

These tools run hook commands through a shell, so the script's parent is usually `sh -c …`, not the agent. `nodoze.sh` sees that `$PPID` is a shell and uses the shell's parent instead (`agent_pid`, tested with an `sh -c` wrapper in `test.sh`). If an agent ever ran a hook through two layers of shell, `-w` would follow a short-lived process. The lock would then end early, which is the safe failure: the Mac sleeps normally.

The hook command NoDoze writes is:

```text
"$HOME/.nodoze/nodoze.sh" start codex
```

`$HOME` keeps the entry portable across machines and usernames.

**Codex** runs a hook only after you've approved it: it stores a `trusted_hash` per hook under `[hooks.state]` in `~/.codex/config.toml`. An unapproved hook is **skipped silently** in `codex exec` and the desktop app; only the terminal UI tells you hooks need review. After connecting, run `codex` in a terminal, type `/hooks`, and trust the NoDoze entries. Until then Codex never calls `nodoze.sh`. This is why Codex looked connected but did nothing before 2026-12-07. The Settings window now shows **Needs approval** for Codex while any NoDoze hook lacks an approval: it builds each hook's key (`<hooks.json path>:<event_in_snake_case>:<group>:<handler>`) and looks for a `trusted_hash` under it, with `enabled = false` counting as not approved. It can't recompute the hash, so a hook changed after you approved it still reads as approved. Codex also fires `Interrupt` (Esc) and `SessionEnd`, so NoDoze releases on those too instead of waiting out the idle timeout.

**agy** reads named hooks: each top-level key of `hooks.json` is a hook name, not a `"hooks"` wrapper like Claude Code's. NoDoze writes one named hook, `nodoze`. `PreInvocation` and `Stop` take a flat list of handlers with no `matcher`. `PreInvocation` fires before every model call, so it refreshes the lock throughout a turn. `Stop` also fires on cancel (`USER_CANCELED`). The id arrives in camelCase as `conversationId`. agy loads hooks at startup, so sessions already running don't pick up a change.

### How Connect edits a config file

Implemented in `HookFile` in `app/NoDoze.swift`:

1. **Load.** A missing or empty file counts as `{}`. A file that isn't a plain JSON object is refused with a message and not touched. This includes JSON with comments, an array, and a `hooks` value that isn't an object.
2. **Strip.** Remove every hook entry whose JSON contains `/.nodoze/nodoze.sh`. Drop events left empty by that. Nothing else is removed.
3. **Add.** Append NoDoze's entries for each start and stop event. Claude-style files get `{"matcher": …, "hooks": [{"type": "command", "command": …}]}`. Cursor gets `{"command": …}` and `"version": 1` if missing. agy gets a top-level `"nodoze"` object; Disconnect removes just that key.
4. **Back up.** Copy the current file to `<file>.nodoze-backup`, replacing an older backup.
5. **Write** atomically, with pretty-printed, sorted keys.

Connecting twice gives the same result as connecting once. **Disconnect** runs steps 1, 2, 4 and 5. `NoDoze --self-test` checks every step on temporary files.

**Cost:** JSONSerialization doesn't preserve key order or formatting, so a connected file comes back sorted. Its content is the same apart from NoDoze's entries, and the backup has the original layout ([08](08-implementation-notes.md) § 7).

## Claude app chat and Cowork

These have no hook mechanism, so nothing tells NoDoze when they start or stop. Use **Keep Awake For** in the panel (30 min to 8 h), or `nodoze.sh hold <seconds>`. Each hold is one `caffeinate -i -t` with no `-w`, capped at 24 h.

## Adding another agent

An agent can be supported if its hooks can run a command, pass JSON with a stable per-session id on stdin, and fire on "working" and "done" events:
1. Add an `Agent` entry in `app/NoDoze.swift` with its config path, format, and start and stop events.
2. If its id field isn't `session_id`, `conversation_id` or `conversationId`, add it to `session_file` in `nodoze.sh`, and add a check to `test.sh`.
3. Add a name to `Lock.title`.
4. Verify in a live session, and record it in [05](05-testing.md).
