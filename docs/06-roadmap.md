# 06 — Roadmap

## Done (v0.2.0, 2026-12-01)

| Milestone | Acceptance criteria | Evidence |
| --- | --- | --- |
| M1 Engine | Charter MUSTs 2–5 hold | `./test.sh`: 16/16 |
| M2 Claude Code plugin | Validates; holds a lock in a live session, including the Claude app Code tab | `claude plugin validate .`; [05](05-testing.md) § Manual checks |
| M3 Multi-agent | Codex, agy and Cursor wired through one engine; Cursor's and agy's id fields handled | `test.sh` Cursor and agy checks; [03](03-agent-integrations.md) |
| M4 Menu bar app | Status, holds, idle timeout, Install / Connect with backup and refusal | `--self-test`: 28/28; screenshots in [images](images/) |
| M5 Identity | App icon, matching menu bar glyph with a state signal | `assets/`, `MenuIcon` |

## Next

### N1 — Live-verify Codex, agy and Cursor in their interactive apps *(SHOULD, before calling them supported)*
For each agent: connect, run a session, confirm the lock appears and disappears ([05](05-testing.md) § To verify an agent live). If an event name is wrong, fix it in `Agent.all` and add the finding to [08](08-implementation-notes.md). Codex and agy already pass headless runs (2026-12-07), and Codex in the ChatGPT app held a lock live; its release is still to confirm. **Done when** all three rows in the manual-check table have a date and a pass.

### N2 — Long single tool calls *(SHOULD)*
No hook fires during one long command, so a build longer than the idle timeout can let the Mac sleep ([07](07-risks.md) § L1). The best option is the agents' own "tool finished" events (`PostToolUse`), which shrink but don't close the gap. Watching the agent's child processes would close it, but brings in heuristics. **Done when** a 30-minute `sleep 1800` tool call under a 15-minute timeout keeps the Mac awake, with no root and no polling daemon.

### N3 — Signed and notarized release *(SHOULD, before sharing builds)*
Developer ID signing, notarization, and a universal binary (`-target arm64` and `x86_64`, merged with `lipo`). This also fixes Open at Login. **Done when** a downloaded build opens with no Gatekeeper prompt and Open at Login survives a reboot.

### N4 — Plugin directory listing *(MAY)*
Submit the plugin to the Claude Code plugin directory once N1 is done. `claude plugin validate . --profile directory` already passes (2026-12-01). **Done when** the listing is accepted.

### N5 — CI *(MAY)*
A macOS GitHub Actions job running `test.sh`, `build-app.sh` and `--self-test` on every push.

## Not planned

- Anything needing root beyond lid-closed mode's two `pmset` commands ([00](00-charter.md) § Out).
- Cost tracking, auto-resume.
