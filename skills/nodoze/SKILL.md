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

**Closed lid:** by default macOS sleeps when the lid closes. Two ways to keep working:
- **Clamshell mode:** plug in power, connect an external display, then close the lid. No setup.
- **Lid-closed mode** (on battery): the user turns it on in the NoDoze menu bar app, which asks for their admin password once. It stays off below 20% battery, in Low Power Mode or when the Mac is hot. Warn that a closed laptop cools poorly.

Never ask for or run `sudo`, and never suggest editing sudoers or `pmset` settings by hand. Lid-closed mode is only turned on from the app, by the user. Exception: if sleep is stuck disabled after a crash, tell the user they can run `sudo pmset -a disablesleep 0` themselves.
