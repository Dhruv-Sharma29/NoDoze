# NoDoze: documentation

NoDoze keeps a Mac awake while an AI coding agent is working and lets it sleep when the agent stops. It uses only macOS's own `caffeinate`, with no root.

These docs are the design record. Read them in order the first time, then use them as reference. To install and use NoDoze, start at the [top-level README](../README.md).

## Reading order

| # | Doc | What it settles |
|---|---|---|
| 00 | [Charter](00-charter.md) | The problem, scope, non-goals, what "done" means |
| 01 | [Architecture](01-architecture.md) | How a lock is taken and released, the three rules it rests on, components, layout |
| 02 | [Security model](02-security-model.md) | Trust boundaries, what NoDoze can and can't do, the original's issues with file and line references, residual risk |
| 03 | [Agent integrations](03-agent-integrations.md) | Per-agent hook events, payload fields, config files, how Connect edits them safely |
| 04 | [Menu bar app](04-menu-bar-app.md) | The panel, the Settings window, the icon, where state lives, building, signing, Open at Login |
| 05 | [Testing](05-testing.md) | What each automated check proves, what is verified only by hand |
| 06 | [Roadmap](06-roadmap.md) | Done, next, and the acceptance criteria for each |
| 07 | [Risks and limits](07-risks.md) | Known limits, how each is bounded, what would detect it |
| 08 | [Implementation notes](08-implementation-notes.md) | Decisions made while building, with the reason and the cost |

## The one-paragraph version

Keeping a Mac awake for an agent is a one-line problem (`caffeinate`) with one hard part: knowing when to stop. Stop too late and a laptop runs warm all night. Stop too early and the agent dies mid-task. The original project answered this with a background app, a 5-minute heartbeat, and a root helper for lid-closed mode. NoDoze answers it with the agent's own hooks and two limits built into `caffeinate`:
- `-w <agent pid>` ends the lock when the agent process ends.
- `-t <idle>` ends it after a stretch with no hook activity.

So every lock has a guaranteed end that needs no cooperation from anything: no daemon, no cleanup job, no root. The menu bar app is a view and a convenience on top. Quit it and locks still start, stop and expire exactly as before.

## Status

**As of 2026-12-07: the engine, the Claude Code plugin and the menu bar app are built and tested. Codex and agy are verified with real sessions; Cursor is wired but not yet live-tested. Lid-closed mode is opt-in and tested against a fake `pmset`.**

- **Engine (`nodoze.sh`):** done. 27 checks pass in `./test.sh`:
  - taking, refreshing and releasing a lock
  - release when the agent dies
  - an `sh -c` wrapper between the agent and the hook
  - Cursor's `conversation_id` and agy's `conversationId`
  - bounded manual holds
  - hostile session ids
  - the PID-reuse guard
- **Claude Code plugin:** done, and verified live in the Claude app's Code tab. After installing, the lock showed up in the panel and in `nodoze.sh status` for a Code-tab session, and each tool call refreshed it (see [05](05-testing.md) § Manual checks).
- **Lid-closed mode:** opt-in, tested against a fake `pmset` (on with the rule, off without it, off at 15% battery, in Low Power Mode, under a thermal limit, and when the agent dies with no stop hook). Live check on real hardware: see [05](05-testing.md).
- **Menu bar app:** done, and 28 checks pass in `NoDoze --self-test` (config editing, Codex approval, the sudoers rule, lock rows, plugin staleness). The panel, the Settings window and the menu bar glyphs were checked as offscreen renders in light and dark mode.
- **Codex, agy:** verified with headless runs (`codex exec`, `agy -p`, 2026-12-07): lock held during the turn, tied to the agent's pid, released on `Stop`. Codex in the ChatGPT app also held a lock live (2026-12-07); its release at turn end, the Codex terminal UI and agy's interactive mode are not yet checked **[verify]**.
- **Cursor:** the Connect logic is tested on sample files. No real session has run yet **[verify]**. See [06](06-roadmap.md).
- **Not done:** notarization, Open at Login on an unsigned build, a universal (Intel + Apple silicon) build.

## Conventions used in these docs

- **MUST / SHOULD / MAY** are load-bearing. MUST items are acceptance criteria.
- File references are repo-relative, with line numbers where it helps (`skills/nodoze/nodoze.sh:40`). References to the original project name its commit (`c124886`).
- **[verify]** marks a claim not yet confirmed by a run on a real system: usually something about another tool's hook behaviour, taken from its config format rather than observed.
- "Lock" means one `caffeinate -i` process that NoDoze started and tracks with a pid file in `~/.nodoze/`.
