# 08 — Implementation notes

Decisions made while building, each with its reason and its cost. Dates are when the decision was made.

### 1. A shell script, not an app with a daemon (2026-11-30)

The original's engine is a Swift app that polls session files every few seconds, tracks heartbeats and holds IOKit assertions itself. NoDoze's engine is `caffeinate` plus pid files. `-w` and `-t` give every lock an end without a running process to enforce it.

**Cost:** less control over the assertion's details, which nothing needs. Bash and `plutil` instead of a JSON library.

### 2. No lid-closed mode (2026-11-30, reversed as opt-in in § 12)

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

### 12. Lid-closed mode, opt-in (2026-12-07)

Reverses § 2 as an opt-in, at the user's request: keeping an agent working with the lid closed on battery. The original's two problems (S1, S2 in [02](02-security-model.md)) are narrowed, not avoided:
- **Root:** a sudoers rule for exactly `/usr/bin/pmset -a disablesleep 0` and `1`, not a user-writable script.
- **Persistence:** the setting follows the locks on every hook, and a guard process plus the app turn it off when none is left. The original relied on its app being alive.
- **Battery and heat:** off below 20% battery, in Low Power Mode, or under a thermal limit. Everything else about saving battery is left to macOS: the display is off with the lid closed, and App Nap slows background apps. Suspending other apps was considered and dropped: it saves little and risks breaking them.

**Cost:** the mode breaks Rule 2 of [01](01-architecture.md) (every lock ends on its own) while it's on, with the guard as the backstop. The 20% cutoff is fixed (`LID_MIN_BATTERY`); make it a setting if it's wrong for someone.

### 13. Panel for status, Settings window for setup (2026-12-07)

The panel had grown to hold agent connections, settings and a lid-closed caption, so the idle panel was nearly as tall as the busy one. Now the panel shows only state, locks, the two actions, Settings… and Quit; everything set once moved to a Settings window. Plan and mockups: `design-plans/2026-12-07-menu-bar-ui.md`.

- **A trimmed panel, not a native menu.** Apple's guidance prefers a menu for menu bar extras (HIG, *The menu bar › Menu bar extras*). The panel was kept for live-updating lock times and the app icon, at the user's choice.
- **`Window` scene, not `Settings`.** `showSettingsWindow:` no longer opens a SwiftUI `Settings` scene from macOS 14, and `SettingsLink` needs 14 while the app targets 13. `openWindow(id:)` works on both.
- **Activation.** The app is `LSUIElement`. `NSApp.activate(ignoringOtherApps:)` is ignored from macOS 14, so `activateApp()` uses `NSApp.activate()` there. Hiding the panel in the same click as `openWindow` stopped the window from appearing, so the panel is left to close when it loses key.

### 14. A folder per lock, and a stale plugin copy (2026-12-07)

Three "Claude Code" rows couldn't be told apart. `start` now stores the last path component of the hook's `cwd` (Cursor: `workspace_roots[0]`) in `<agent>.<session>.dir`, and `status` prints it as a 5th column. The file name comes from the session id, never from `cwd`, and the stored name is refused if it is longer than 64 characters, is `.` or `..`, or contains a control character, so a hostile `cwd` can't add a column or escape the folder. The app numbers rows that would still look the same ("nodoze #1", "nodoze #2").

Found while checking it live: the Claude Code plugin runs its own copy of `nodoze.sh` from Claude's plugin cache, and the app never refreshed it. This Mac was still on plugin 0.1.0, without lid-mode syncing in its hooks (the app's 5 s `lid-sync` had covered for it). Fixed by hand with `claude plugin marketplace update nodoze-local` and `claude plugin update nodoze@nodoze-local`, or **Uninstall** then **Install** in Settings. The app now does this itself at launch (`updateClaudePluginIfStale`): if the plugin copy in Claude's cache differs from the app's in `nodoze.sh`, `hooks.json`, `SKILL.md` or `plugin.json`, it uninstalls and reinstalls it. A content check rather than a version check, because `claude plugin update` only acts when the version number changes and engine fixes don't always bump it.

### 15. Codex "Needs approval" (2026-12-07)

Codex runs only hooks you approved in `/hooks` and skips the rest without a word, so "Connected" could be shown for hooks that never ran. `CodexTrust` reads `~/.codex/config.toml` as text (no TOML parser): for each NoDoze handler in `hooks.json` it builds the key Codex uses, `<path>:<event_snake>:<group>:<handler>`, and requires a `[hooks.state."<key>"]` section with a `trusted_hash` and without `enabled = false`. Group indexes move when hooks are added or removed, so a reconnect that shifts them shows Needs approval again, which matches what Codex does.

**Ceiling:** the hash itself isn't checked, since Codex's hashing isn't documented. A hook edited after approval reads as approved here while Codex skips it.
