# 01 — Architecture

> Built: the engine, the Claude Code plugin, the menu bar app with Connect for three agents, the icon pipeline. Current state: [Status](README.md#status).

## The lifecycle of one lock

```text
 agent (Claude Code / Codex / Gemini CLI / Cursor)
   │  hook event, JSON on stdin: {"session_id": "..."} or {"conversation_id": "..."}
   ▼
 nodoze.sh start <agent>
   │  1. read the id (plutil), reject unless ^[A-Za-z0-9_-]{1,128}$
   │  2. pid file = ~/.nodoze/<agent>.<id>.pid
   │  3. if it names a live /usr/bin/caffeinate, kill it (refresh, never stack)
   │  4. find the agent pid: $PPID, or its parent if $PPID is an `sh -c` wrapper
   │  5. nohup caffeinate -i -t <idle> -w <agent pid> &   → write its pid to the file
   ▼
 caffeinate  ──holds──►  PreventUserIdleSystemSleep assertion (visible in `pmset -g assertions`)
   │
   ├─ agent finishes  →  nodoze.sh stop <agent>  →  kill it, remove the pid file
   ├─ agent exits / crashes          →  -w: caffeinate exits by itself
   ├─ no hook for <idle> seconds     →  -t: caffeinate exits by itself
   └─ reboot                         →  gone
                                         (a stale pid file is removed by the next `status`)
```

Every refresh (each prompt and each tool call) restarts the `-t` countdown, because it replaces the process.

## The three rules

**Rule 1: no privilege, ever.** Everything runs as the user. `caffeinate -i` is an ordinary user process holding an idle-sleep assertion, the same mechanism a video player uses. The design gives up lid-closed operation to keep this rule ([08](08-implementation-notes.md) § 2). Why: a keep-awake tool that needs root becomes a way to get root ([02](02-security-model.md)).

**Rule 2: every lock ends on its own.** No lock depends on NoDoze, the app or a Stop hook ever running again:
- `-w` ties it to the agent's process.
- `-t` ties it to recent activity.
- Process lifetime ties it to the boot.

The original needed a running app with a 5-minute heartbeat poll and a crash handler to turn `disablesleep` back off. NoDoze has nothing that can be left in the "awake" state.

**Rule 3: touch only what NoDoze owns.**
- It kills a pid only if `ps` still reports it as `/usr/bin/caffeinate` (`nodoze.sh:22`).
- It writes files only under `~/.nodoze/`.
- In agent configs, it adds and removes only entries whose command contains `/.nodoze/nodoze.sh` ([03](03-agent-integrations.md)).
- For Claude Code, it uses the plugin system instead of editing `settings.json` at all.

## Components

| Component | Responsibility | Where | Notes |
| --- | --- | --- | --- |
| Engine | start / stop / hold / status / stop-all; id validation; agent-pid lookup | `skills/nodoze/nodoze.sh` | 85 lines of bash. Depends only on `caffeinate`, `plutil` and `ps`, all shipped with macOS. |
| Claude Code plugin | Hook wiring; the `nodoze` skill | `hooks/hooks.json`, `.claude-plugin/`, `skills/nodoze/SKILL.md` | Exec-form hooks (`args`), so no shell sits between Claude Code and the script |
| Menu bar app | Status view, holds, idle timeout, Install / Connect, Open at Login | `app/NoDoze.swift` | SwiftUI `MenuBarExtra`; calls the engine, never re-implements it |
| Connect logic | Add or remove hook entries in other agents' JSON configs | `app/NoDoze.swift` (`HookFile`) | Backup, atomic write, refuse anything unparseable |
| Installed engine copy | A stable path for other agents' hooks | `~/.nodoze/nodoze.sh` | Copied from the app bundle at every launch, so app updates reach the hooks |
| Icon pipeline | SVG → transparent PNG → `.icns` | `assets/` | `make-icon.sh`; the menu bar glyph is drawn in code (`MenuIcon`) |

## Where state lives

```text
~/.nodoze/                       mode 700
  nodoze.sh                      engine copy (installed by the app)
  idle-seconds                   optional; the idle timeout (60..86400), written by the app
  <agent>.<session>.pid          one per held lock; contents: the caffeinate pid
  manual.manual.pid              a manual hold from "Keep Awake For…"
  plugin/                        Claude Code plugin copy used as the marketplace source
```

You can delete the folder at any time. The worst case is that current locks stay until they hit `-w` or `-t`.

Precedence for the idle timeout: the `NODOZE_IDLE_SECONDS` environment variable, then `~/.nodoze/idle-seconds`, then 900 s. Anything outside 60–86400 falls back to 900.

## Repository layout

```text
skills/nodoze/nodoze.sh    engine
skills/nodoze/SKILL.md     Claude skill: status, sleep now, hold, closed-lid guidance
hooks/hooks.json           Claude Code hook wiring (exec form)
.claude-plugin/            plugin.json, marketplace.json (local marketplace "nodoze-local")
app/NoDoze.swift           app, Connect logic, MenuIcon, --self-test, --snapshot
build-app.sh               swiftc → build/NoDoze.app, bundles the engine, plugin and icon
assets/                    icon.svg (source), icon.png, AppIcon.icns, make-icon.sh/.swift
test.sh                    engine self-check
docs/                      this design record
```
