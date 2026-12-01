# 08 — Implementation notes

Decisions made while building, each with its reason and its cost. Dates are when the decision was made.

### 1. A shell script, not an app with a daemon (2026-11-30)

The original's engine is a Swift app that polls session files every few seconds, tracks heartbeats and holds IOKit assertions itself. NoDoze's engine is `caffeinate` plus pid files. `-w` and `-t` give every lock an end without a running process to enforce it.

**Cost:** less control over the assertion's details, which nothing needs. Bash and `plutil` instead of a JSON library.

### 2. No lid-closed mode (2026-11-30)

The original's headline feature. Keeping a closed MacBook awake without an external display needs `pmset disablesleep`, which needs root. That setting also persists past a crash ([02](02-security-model.md) S1, S2). Clamshell mode already covers the case where the Mac can cool.

**Cost:** you can't close a laptop on battery and walk away with the agent still running. Stated in the charter as out of scope.

### 3. A plugin for Claude Code, not `settings.json` edits (2026-11-30)

Plugins are self-contained, show up in `/plugin`, uninstall cleanly, and load in the Claude app's Code tab too. Editing `settings.json` is where the original could lose a user's hooks.

**Cost:** you need `claude plugin install`; the app's Install button runs it.

### 4. Exec-form hooks for Claude Code (2026-11-30)

`"command"` plus `"args"` makes Claude Code spawn the script directly. `$PPID` is then Claude Code itself, so `-w` follows exactly the right process, and the plugin path needs no shell quoting.

### 5. Renamed from `claude-caffeine-safe` (2026-11-30)

`claude plugin validate` rejects names starting with `claude-` as reserved. Renamed first to `keep-awake`, then to NoDoze.

### 6. No process-watching for agents without hooks (2026-11-30)

Watching CPU use or process names could detect a "working" chat app, but it would guess wrong in both directions. Manual holds are explicit and bounded.

**Cost:** one click for the Claude app's chat and Cowork.

### 7. JSONSerialization for agent configs (2026-11-30)

It's built in and strict: it refuses comments and trailing commas, so anything NoDoze doesn't fully understand is left alone.

**Cost:** key order and formatting aren't preserved, so a connected file comes back sorted. Mitigated with a backup before every write ([03](03-agent-integrations.md)).

### 8. Engine copied to `~/.nodoze/` at launch (2026-11-30)

Other agents' hooks need a path that doesn't change when the app moves or updates. The app copies its bundled script at every launch, only when the contents differ. The Claude Code plugin keeps its own copy inside the plugin, because plugins MUST be self-contained.

**Cost:** two copies of the engine on disk. Both come from `skills/nodoze/nodoze.sh` at build time.

### 9. Icon rendered with AppKit, not Quick Look (2026-11-30)

Quick Look (`qlmanage -t`) renders the SVG onto an opaque white background, which left white corners on the rounded tile. AppKit's `NSImage` keeps transparency but skips SVG filters, so `make-icon.swift` adds the tile shadow itself.

### 10. The menu bar glyph is drawn in code (2026-11-30)

A template `NSImage` drawn with `NSBezierPath` stays crisp at every scale and is tinted by macOS for light and dark menu bars. Steam appears only while a lock is held, so the glyph doubles as a status indicator.

### 11. Correction: the original doesn't kill pids (2026-12-01)

An early README said the original "kills whatever PID a session file names". It doesn't: it only checks liveness with `kill(pid, 0)`. The claim was removed. NoDoze's `is_ours` guard exists because NoDoze *does* kill pids ([02](02-security-model.md)).
