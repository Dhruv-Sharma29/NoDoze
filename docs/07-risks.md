# 07 — Risks and limits

Two kinds of risk:
- **Limits:** NoDoze works as designed, but the design doesn't cover a case.
- **Delivery risks:** a claim in these docs turns out not to hold.

Security risks have their own doc: [02](02-security-model.md).

## Limits

### L1 — The Mac can sleep during one long tool call *(likely, for long builds)*

Hooks fire when a tool *starts* (and on prompts). Inside a single command that runs longer than the idle timeout (default 15 min), nothing refreshes the lock. `-t` then ends it, and the Mac may idle-sleep mid-command.

**Bound:** only when one tool call outlasts the timeout, and only if the Mac is truly idle (no input).
**Workaround:** raise **Release after idle** to 30 or 60 min, or use **Keep Awake For** for a known long job.
**Fix:** [06](06-roadmap.md) N2.

### L2 — Lid-closed operation needs opt-in root *(by design)*

macOS sleeps on lid close regardless of idle assertions, unless it's in clamshell mode (power and an external display). On battery, only lid-closed mode keeps it awake, and it needs the sudoers rule and the admin password once ([02](02-security-model.md) § Lid-closed mode). It also stops below 20% battery, in Low Power Mode and when the Mac is hot, so a long task on a low battery stops when the Mac sleeps.

### L6 — `disablesleep` can outlive its lock *(lid-closed mode only)*

If the guard process is killed while the app isn't running, or the Mac loses power while the setting is on, sleep stays disabled until the next hook or app launch.

**Bound:** the next `start`, `stop` or `lid-sync`, or app launch.
**Workaround:** `sudo pmset -a disablesleep 0`.

### L3 — No signal from surfaces without hooks *(by design)*

Claude app chat and Cowork can't tell NoDoze when they're working. Manual holds cover them.

### L4 — `-w` follows the wrong process if an agent wraps hooks in two shells *(unlikely)*

`agent_pid` skips one `sh -c` layer. With two layers, `-w` would follow a short-lived shell and the lock would end almost at once.

**Failure direction:** safe. The Mac sleeps normally.
**Detection:** the live check in [05](05-testing.md) would show no lock while the agent works.

### L5 — Stop fires while background work continues *(edge case)*

If an agent fires `Stop` while it still has background subagents running, the lock is released early. It comes back on their next tool call.

## Delivery risks

### D1 — An agent's hook events don't fire as assumed *(medium: three agents are unverified)*

Event names come from each tool's config format, not from observed sessions ([03](03-agent-integrations.md)). If one is wrong:
- If a start event never fires, there's no lock.
- If a stop event never fires, `-t` and `-w` still release it.

Either way the failure is bounded and visible. **Detection:** [05](05-testing.md) § To verify an agent live.

### D2 — An agent changes its hook format *(medium over time)*

Hook systems are new and moving. A format change would most likely make the agent ignore NoDoze's entries (no lock) or refuse its config. NoDoze's entries are kept apart from yours, and Disconnect removes them cleanly.

### D3 — Open at Login fails on unsigned builds *(likely until N3)*

The panel reports the error. Workaround: add NoDoze in **System Settings → General → Login Items** yourself.

## Claim hygiene

- "Verified live" is used only where a real session was observed. Each such observation is dated in [05](05-testing.md).
- Severity ratings in [02](02-security-model.md) are for a single-user Mac unless stated otherwise.
- Line numbers for the original refer to commit `c124886`, and may have moved since.
