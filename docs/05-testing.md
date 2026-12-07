# 05 — Testing

Two automated suites and a short list of manual checks. Neither suite needs sudo, a network connection or an agent, and neither touches your real `~/.nodoze/` or agent configs.

```bash
./test.sh                                              # engine: 27 checks, ~10 s
build/NoDoze.app/Contents/MacOS/NoDoze --self-test     # Connect logic, sudoers rule, lock rows, plugin staleness, Codex approval: 28 checks, <1 s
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
| `{"conversationId": …}` with agent `agy` | agy's camelCase id field works |
| Lid-closed mode against a fake `pmset` (`NODOZE_PMSET`, `NODOZE_SUDO=""`): start with no sudoers rule | `disablesleep` never touched |
| With the rule: start on AC, then stop | `disablesleep` 1, a guard is running, then 0 |
| 15% battery; Low Power Mode; 60% battery; `CPU_Speed_Limit = 70` | Off, off, on, off |
| The stand-in agent dies with no stop hook | The guard sets `disablesleep` back to 0 within its poll interval |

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
| Lid-closed sudoers line, and usernames with spaces, quotes or nothing | Exactly the two `pmset` commands; unsafe names refused |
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
| 2026-12-07 | Codex 0.166.0, `codex exec` with the hooks approved in `/hooks` (no bypass) | Lock held mid-turn, released on `Stop` |
| 2026-12-07 | Codex in the ChatGPT app (desktop), a live chat with the hooks approved | Lock held and refreshed through the session, tied to the app's bundled `codex` process (`-w`), folder from the hook's `cwd`: the per-chat folder `~/Documents/Codex/<date>/<chat>`. Release at the end of a turn not yet observed **[verify]** |
| — | Codex terminal UI; agy interactive session | **Not done [verify]** |
| 2026-12-07 | Lid-closed mode on real hardware (rule installed, on AC): `pmset -g` with Claude Code locks held, then after `stop-all` | `SleepDisabled 1` with a `lid-guard` running; `SleepDisabled 0` once no lock was left |
| 2026-12-07 | Panel and Settings window, new build in `/Applications`: open the panel, click **Settings…** | Window opens in front at full height; lock times read "< 1 min", "2 min". Rendered in light and dark with `--snapshot` ([images](images/)) |
| 2026-12-07 | Folder per lock: Claude Code plugin 0.2.0, live Claude app Code-tab sessions | `status` shows `nodoze` and `Coding` in the 5th column, from the hook's `cwd`. agy and Cursor folders are tested with sample payloads only **[verify]**; Codex is confirmed above |
| 2026-12-07 | Plugin auto-refresh: a line appended to the cached `SKILL.md`, then the app relaunched | Reinstalled within 3 s, all four files match, plugin enabled, this session's hooks still take locks. A second launch with a current plugin left it alone (`installedAt` unchanged) |
| 2026-12-07 | Codex approval status against this Mac's real `config.toml` (all five NoDoze hooks approved) | Settings shows "Connected"; a separate Python check of the same keys agrees. The "Needs approval" state is covered by the self-test only |
| 2026-12-07 | New menu bar glyph in the real menu bar, locks held | Filled, steaming cup; idle outline seen only in `--snapshot` |
| — | Lid closed on battery with an agent working; the Settings toggle's admin dialog | **Not done [verify]** |
| — | Cursor live session | **Not done [verify]** |
| — | Open at Login on an ad-hoc-signed build | **Not done [verify]** |
| — | Intel Mac build | **Not done [verify]** |

**To verify an agent live:**
1. Connect it in NoDoze Settings and start a session.
2. While it works, run `~/.nodoze/nodoze.sh status`. You should see a line for that agent.
3. When it finishes, run status again. The line should be gone.
4. Record the result in this table.
