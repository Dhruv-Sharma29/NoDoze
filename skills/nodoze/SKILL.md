---
name: nodoze
description: Check or release the keep-awake lock that NoDoze holds while Claude Code or another coding agent is working on this Mac. Use when the user asks whether their Mac will sleep, wants it to sleep now, asks why it stayed awake, wants to keep it awake for a while, or asks about keeping it awake with the lid closed.
---

# NoDoze

NoDoze's hooks hold a macOS idle-sleep lock (`caffeinate -i`) while an agent is working and release it when the agent stops. `nodoze.sh` sits in this skill's base directory.

- **Status:** run `"<base dir>/nodoze.sh" status`. Each line is `agent  session  pid  elapsed`. No lines means the Mac sleeps normally.
- **Let the Mac sleep now:** run `"<base dir>/nodoze.sh" stop-all`. The next prompt or tool call takes the lock again.
- **Keep awake for a while** (for example during a long Claude app or Cowork task, which have no hooks): `"<base dir>/nodoze.sh" hold SECONDS` (60–86400).
- **Idle timeout:** a lock lapses after 15 min with no hook activity. The NoDoze menu bar app changes this, or the user can write a number of seconds to `~/.nodoze/idle-seconds`.

**Closed lid:** NoDoze cannot keep the Mac awake with the lid shut, and that's on purpose: it would need root and it blocks cooling. The native way is clamshell mode: plug in power, connect an external display, then close the lid; the lock holds there. Never suggest `pmset disablesleep`, a sudoers entry, or any other root-level workaround.

Never ask for or run `sudo`.
