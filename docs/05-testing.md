# 05 — Testing

Two automated suites and a short list of manual checks. Neither suite needs sudo, a network connection or an agent, and neither touches your real `~/.nodoze/` or agent configs.

```bash
./test.sh                                              # engine: 16 checks, ~6 s
build/NoDoze.app/Contents/MacOS/NoDoze --self-test     # Connect logic: 12 checks, <1 s
```

## `test.sh`: the engine

It runs against a temporary `NODOZE_DIR`. A stand-in agent (a `perl` process that runs the hook through `sh -c`, then stays alive) gives `-w` a real process to follow.

| Check | What it proves |
| --- | --- |
| start writes a pid file, which is `/usr/bin/caffeinate` | The lock is taken by the right program |
| `pmset -g assertions` shows `PreventUserIdleSystemSleep` for that pid | macOS actually honours it |
| `caffeinate` args contain `-w <stand-in agent pid>` | The `sh -c` wrapper is skipped, so the lock follows the agent, not the shell |
| `status` prints `claude <tab> test-sess_1 <tab> <pid> <tab> …` | The app's parser gets the format it expects |
| A second start gives a new pid and the old one is gone | Refresh replaces, never stacks |
| stop kills it and removes the file | Normal release |
| Killing the stand-in agent ends `caffeinate` within 1.5 s | **Release with no Stop hook** (charter MUST 2) |
| `status` then prints nothing | Stale pid files are cleaned up |
| `{"conversation_id": …}` with agent `cursor` | Cursor's id field works |
| `stop-all` leaves no locks | |
| `hold 120` takes a manual lock; `hold 999999` is refused | Holds are bounded (charter MUST 3) |
| `../../escape`, non-JSON input, agent `Bad/Agent` | Nothing escapes `NODOZE_DIR`, and a bad agent name becomes `agent` (MUST 4) |
| A pid file pointing at a live `sleep` process, then stop | The `sleep` survives (**PID-reuse guard**, MUST 5) |

## `--self-test`: Connect

It runs `HookFile` against files in a temporary folder.

| Check | What it proves |
| --- | --- |
| Codex-style file with an existing `Stop` hook and an unrelated key, connected twice | Unrelated settings kept; their hook kept; NoDoze's added exactly once |
| `isConnected` before and after | Panel status is right |
| `*.nodoze-backup` exists | A backup is written before any change |
| Disconnect | Only NoDoze's entries removed; their `Stop` hook is back to one entry |
| Cursor file that doesn't exist yet, in a missing folder | Created with `version: 1` and the right `stop` command |
| JSON with `//` comments | Refused, and **left byte for byte** (MUST 6) |
| `{"hooks": [1, 2]}` | Refused |
| agy file with someone else's named hook, connected twice, then disconnected | One `nodoze` named hook with flat `PreInvocation` / `Stop` handlers, no `hooks` wrapper; theirs kept; disconnect removes only ours |

## Manual checks

These need a real agent or the real menu bar, so they're recorded here with dates.

| Date | Check | Result |
| --- | --- | --- |
| 2026-12-01 | `claude plugin validate .` and `--profile directory` | Both pass, with only advisory warnings (no author field) |
| 2026-11-30 | Plugin installed with `claude plugin install nodoze@nodoze-local` | Installed at user scope |
| 2026-11-30 | Claude app Code tab session after install: panel lists "Claude Code" | Lock held, elapsed counting |
| 2026-12-01 | `nodoze.sh status` during a Code-tab session's tool call | `claude <session> <pid> 00:00`: refreshed by the call |
| 2026-11-30 | Panel and menu bar glyphs rendered with `--snapshot` in light and dark mode | Layout and contrast OK ([images](images/)) |
| 2026-12-07 | Codex 0.166.0, `codex exec` with NoDoze's hooks (`--dangerously-bypass-hook-trust` for the test run only) | Lock held mid-turn, released on `Stop`. Without trust, Codex silently skips the hooks |
| 2026-12-07 | agy 1.5.24, `agy -p` with NoDoze's hook shape in a workspace `.agents/hooks.json` | Lock held mid-turn with `-w <agy pid>`, released on `Stop` |
| — | Codex and agy interactive sessions (TUI / desktop app) | **Not done [verify]** |
| — | Cursor live session | **Not done [verify]** |
| — | Open at Login on an ad-hoc-signed build | **Not done [verify]** |
| — | Intel Mac build | **Not done [verify]** |

**To verify an agent live:**
1. Connect it in the panel and start a session.
2. While it works, run `~/.nodoze/nodoze.sh status`. You should see a line for that agent.
3. When it finishes, run status again. The line should be gone.
4. Record the result in this table.
