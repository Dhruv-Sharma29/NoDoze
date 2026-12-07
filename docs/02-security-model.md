# 02 — Security model

NoDoze exists because the most convenient way to build this tool is also an easy way to hand out root. This doc sets out what NoDoze trusts, what it can do, what the original did and why that mattered, and what risk is left.

## Trust boundaries

| Input | Comes from | Trusted? | How NoDoze treats it |
| --- | --- | --- | --- |
| Hook JSON on stdin | The agent (Claude Code, Codex, agy, Cursor) | **No.** It's data. A prompt-injected agent or a buggy hook could send anything. | Reads only `session_id` / `conversation_id` / `conversationId` with `plutil`, rejects ids outside `^[A-Za-z0-9_-]{1,128}$`, reads at most 1 MB |
| Agent name argument | The hook command NoDoze wrote | Partly | Must match `^[a-z]{1,20}$`, or it becomes `agent` |
| `~/.nodoze/*.pid` contents | Written by NoDoze, but anything running as you can edit them | **No** | Kills a pid only if `ps` reports `/usr/bin/caffeinate` |
| `~/.nodoze/idle-seconds`, `NODOZE_IDLE_SECONDS` | You or the app | Partly | Must be an integer from 60 to 86400, or it falls back to 900 |
| Agent config files | You and other tools | Yes, as your files | Never parsed leniently: anything that isn't plain JSON is refused and left byte for byte |

## What NoDoze can do, at most

Everything runs as you. A complete compromise of NoDoze, such as someone rewriting `~/.nodoze/nodoze.sh`, gets an attacker exactly what they already had by being able to write to your home folder. **NoDoze adds no privilege boundary to cross.** The worst outcomes it can cause on its own are:
- **The Mac stays awake longer than it should.** This is bounded by `-t`, at most 24 hours (the 86400 s cap), or by the agent's lifetime through `-w`.
- **The Mac sleeps during a long tool call.** See [07](07-risks.md) § L1.
- **A connected agent's config gets reformatted.** A backup is kept ([03](03-agent-integrations.md)).

## The original's issues

Every reference below is to [jmslau/claude-caffeine](https://github.com/jmslau/claude-caffeine) at commit `c124886`, under `Sources/ClaudeCaffeine/`. Severity is rated for a single-user Mac unless stated otherwise.

### S1 — Password-free root through a user-writable script *(critical)*

`HelperInstaller.swift:30` installs this sudoers rule:

```text
<user> ALL = (root) NOPASSWD: /Users/<user>/Library/ClaudeCaffeine/claude-sleep-control.sh
```

The script lives in the user's home folder and is owned and writable by the user. sudo checks the *path*, not the contents. So any process running as the user can rewrite the script and run `sudo -n` on it to execute anything as root, with no password. That includes an npm `postinstall` script, a VS Code extension, or a coding agent that a prompt injection has talked into running a shell command. The rule stays in place until the helper is uninstalled.

**NoDoze:** no sudoers entry, no root.

### S2 — `disablesleep` survives the app *(high, physical)*

`HelperInstaller.swift:23` runs `pmset -a disablesleep 1`. That is a system setting, not a per-process assertion. If the app crashes, is force-quit or is deleted while it's on, the Mac won't sleep at all, even with the lid closed and the laptop in a bag, until someone runs `sudo pmset -a disablesleep 0`. The original's README documents that manual fix. A closed MacBook can't shed heat well, and the original warns about it.

**NoDoze:** uses only per-process assertions (`caffeinate`), which die with their process.

### S3 — Race on a fixed path in /tmp *(medium on shared Macs, low otherwise)*

`HelperInstaller.swift:17` stages the sudoers content at `/tmp/claude_caffeine_sudoers`:
- Line 76 checks it with `visudo -csf`.
- Line 87 copies it into `/private/etc/sudoers.d/` as root.

`/tmp` is shared by every user. Suppose another local user pre-creates that path, writable by everyone. The app then writes into the attacker's file, the check passes, and the attacker swaps the contents before the root `cp`. The result is a sudoers rule of the attacker's choosing.

**NoDoze:** writes nothing outside `~/.nodoze/` and agent configs.

### S4 — Hooks can be lost on settings rewrite *(low likelihood, high cost)*

In `HookInstaller.swift`:
- Line 98 reads `dict["hooks"] as? [String: [[String: Any]]] ?? [:]`. If any existing hook entry doesn't match that exact shape, the cast fails, and every existing hook is replaced by NoDoze's.
- Lines 146 and 176 write `settings.json` without `.atomic`, so a crash mid-write can truncate it.

**NoDoze:**
- Doesn't edit `~/.claude/settings.json` at all; Claude Code gets a plugin.
- For other agents, a shape it doesn't recognise is refused, not replaced.
- Writes are atomic, after a backup ([03](03-agent-integrations.md)).

### S5 — Session id used as a path *(low)*

The hook scripts embedded in `HookInstaller.swift` (lines 32 and 46 of the generated JS) build a path with `path.join(sessionsDir, sessionId)`, then write or `unlink` it. The idle hook would delete whatever `../../…` points at. Real Claude Code session ids are UUIDs, so exploiting this needs control of the hook input.

**NoDoze:** rejects any id outside `[A-Za-z0-9_-]`.

### S6 — Shell profile edits and unattended input *(policy)*

`AutoResumeManager.swift` (around line 245, `injectAlias`) appends an alias to `~/.zshrc` and `~/.bash_profile`. That alias wraps `claude` in a Python pty that types into the session when a rate limit resets. Neither change is visible where you'd look for it, and sending input to an agent without you there is a decision NoDoze leaves to you.

**NoDoze:** not included.

### S7 — `SubagentStop` treated as idle *(correctness)*

`HookInstaller.swift:138` hooks `SubagentStop` to the idle script. A subagent finishing while the main agent keeps working releases the lock early. The next tool call takes it back, but the gap can let the Mac sleep.

**NoDoze:** doesn't hook `SubagentStop`.

### Not an issue: liveness via `kill(pid, 0)`

`ClaudeHookMonitor.swift:122` checks liveness with `kill(pid, 0)`. A reused pid would read as alive, but the 300 s stale-heartbeat check bounds that, and nothing is ever killed. It's noted here only because NoDoze *does* kill pids, which is why it has the `is_ours` guard.

## Residual risk

| Risk | Bound | Where |
| --- | --- | --- |
| Something running as you rewrites `~/.nodoze/nodoze.sh`, so every connected agent runs its code | No escalation: it already runs as you and could edit your shell profile just as easily | — |
| A hook floods `start` | Each call replaces the session's single lock, so locks never stack | `test.sh` refresh check |
| A connected agent's config is reformatted (sorted keys) | Only on Connect or Disconnect, with `*.nodoze-backup` written first | [03](03-agent-integrations.md) |
| An unsigned app is replaced on disk | Same as any unsigned app you built yourself. Build from source, or wait for notarization | [06](06-roadmap.md) |
