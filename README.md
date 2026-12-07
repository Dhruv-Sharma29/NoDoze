<p align="center"><img src="assets/icon.png" width="128" alt="NoDoze icon: a coffee cup with steam"></p>

# NoDoze

NoDoze keeps your Mac awake while an AI coding agent is working, then lets it sleep the moment the agent stops. It works with Claude Code (in the terminal and in the Claude app's Code tab), Codex, agy (Antigravity CLI) and Cursor. A menu bar app shows what's keeping the Mac awake.

The whole engine is an 85-line shell script around macOS's built-in `caffeinate`. It needs **no admin password, no sudoers entry and no background daemon**, and every lock it takes ends on its own even if nothing calls it back.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-dark.png">
    <img src="docs/images/panel-light.png" width="340" alt="NoDoze menu bar panel: Mac is staying awake, 2 locks held (Claude Code and a manual hold), with Keep Awake For, Let Mac Sleep Now, agent connections and settings">
  </picture>
</p>

> **Status (2026-12-07):**
> - The script, the Claude Code plugin and the menu bar app work and are tested: 17 script checks and 17 app checks pass (`./test.sh`, `NoDoze --self-test`).
> - **Verified live:** Claude Code in the Claude app's Code tab holds a lock while it works, seen in the app panel and in `nodoze.sh status`.
> - **Verified headless:** Codex (`codex exec`) and agy (`agy -p`) hold a lock during a turn and release it on `Stop`. Not yet checked in their interactive TUIs or desktop apps.
> - **Not yet verified live:** Cursor. Its hooks are wired to the event names in its installed hook format, but no real session has run against it yet.
>
> Details: [docs/README.md § Status](docs/README.md#status).

## The problem

You start an agent on a long task and walk away. macOS idle-sleeps after a few minutes, and the agent stops mid-task. Leaving "prevent sleep" on all day wastes battery and keeps a laptop warm for nothing.

[jmslau/claude-caffeine](https://github.com/jmslau/claude-caffeine) solved this for Claude Code and Cursor, including with the lid closed. Getting the lid-closed part needs root, and the way it gets root leaves a password-free path to root for anything running as you ([docs/02](docs/02-security-model.md)). NoDoze is a rewrite with no code taken from it. It keeps the useful part (awake only while an agent works) and drops everything that needs privilege.

## How it works

```mermaid
flowchart LR
    subgraph Agents
        CC["Claude Code<br/>terminal + Claude app Code tab"]
        CX[Codex]
        AG[agy]
        CU[Cursor]
    end
    CC -- "plugin hooks" --> S
    CX -- "~/.codex/hooks.json" --> S
    AG -- "~/.gemini/config/hooks.json" --> S
    CU -- "~/.cursor/hooks.json" --> S
    S["nodoze.sh<br/>start / stop"] --> L["caffeinate -i -t idle -w agent-pid<br/>one per session"]
    L --> M[macOS idle-sleep assertion]
    APP[Menu bar app] -- "status / hold / stop-all" --> S
```

- **Start:** when you send a prompt or the agent runs a tool, the hook calls `nodoze.sh start <agent>`. That starts, or refreshes, one `caffeinate` process for that session.
- **Stop:** when the agent finishes, `nodoze.sh stop <agent>` ends it.
- **If no hook fires**, the lock still ends by itself:
  - `-w <agent pid>`: when the agent exits or crashes.
  - `-t <idle>`: after 15 minutes with no activity, for example if you press Esc or the agent hangs.
  - A reboot clears every lock.

Locks only prevent **idle** sleep. Closing the lid still sleeps the Mac, and macOS's low-battery and thermal protection still apply. Design detail: [docs/01](docs/01-architecture.md).

## Supported agents

| Agent | How NoDoze connects | Events that hold / release the lock | Live-tested |
| --- | --- | --- | --- |
| Claude Code (terminal and the Claude app's Code tab) | Claude Code plugin, user scope | `UserPromptSubmit`, `PreToolUse` / `Stop`, `StopFailure`, `SessionEnd` | Yes |
| Codex | `~/.codex/hooks.json` (approve once with `/hooks` in `codex`) | `UserPromptSubmit`, `PreToolUse` / `Stop`, `Interrupt`, `SessionEnd` | Headless (`codex exec`) |
| agy (Antigravity CLI) | `~/.gemini/config/hooks.json` | `PreInvocation` / `Stop` | Headless (`agy -p`) |
| Cursor (local agents) | `~/.cursor/hooks.json` | `beforeSubmitPrompt`, `afterFileEdit`, `afterMCPExecution` / `stop` | Not yet |
| Claude app chat, Cowork | No hooks exist, so nothing to connect | Use **Keep Awake For…** (30 min to 8 h) | n/a |

Per-agent detail, including the hook payload field each one sends: [docs/03](docs/03-agent-integrations.md).

## Install

Requires macOS 13 or later. Building the app needs Xcode or the Command Line Tools.

```bash
git clone https://github.com/Dhruv-Sharma29/NoDoze.git
cd NoDoze
./build-app.sh                       # builds build/NoDoze.app
cp -R build/NoDoze.app /Applications/
open /Applications/NoDoze.app
```

Click the cup in the menu bar. Then click **Install** next to Claude Code, or **Connect** next to each other agent you use, and open a new agent session.

The app isn't notarized, so the first launch may need **System Settings → Privacy & Security → Open Anyway**. Don't use `xattr` to strip quarantine from a build you didn't make yourself.

**Claude Code only, without the app:**

```bash
claude plugin marketplace add /path/to/NoDoze
claude plugin install nodoze@nodoze-local
```

## Using it

| You want to | Do this |
| --- | --- |
| See whether the Mac is being kept awake | Look at the menu bar cup: with steam, an agent is holding a lock; without steam, the Mac sleeps normally. Click it for the list of locks. |
| Let the Mac sleep right now | **Let Mac Sleep Now** in the panel, or ask Claude "let my Mac sleep now" |
| Keep it awake for a chat or Cowork task | **Keep Awake For…** in the panel |
| Change how long an idle lock lasts | **Release after idle** (5, 15, 30 or 60 min) |
| Keep it awake with the lid closed | Use clamshell mode: connect power and an external display, then close the lid |

From a terminal:

```bash
~/.nodoze/nodoze.sh status          # agent  session  pid  elapsed
~/.nodoze/nodoze.sh hold 3600       # manual lock for an hour (60..86400 s)
~/.nodoze/nodoze.sh stop-all
```

## What changed from claude-caffeine, and why

| claude-caffeine (commit `c124886`) | Risk | NoDoze |
| --- | --- | --- |
| A `NOPASSWD` sudoers rule runs `~/Library/ClaudeCaffeine/claude-sleep-control.sh` as root | **Critical.** The script is in your home folder, so anything running as you (an npm postinstall script, a prompt-injected agent) can rewrite it and run as root without a password | No root anywhere |
| `pmset -a disablesleep 1` with the lid closed | The setting persists if the app dies, so the Mac never sleeps until you fix it by hand. A closed laptop in a bag can't cool itself. | Not done. Clamshell mode covers the safe case. |
| sudoers file staged at the fixed path `/tmp/claude_caffeine_sudoers` | **Medium, on shared Macs.** Another user who pre-creates that file can change it between the `visudo` check and the root `cp` | No sudoers file at all |
| Rewrites `~/.claude/settings.json` with a non-atomic write; if a type cast fails, your existing `hooks` are replaced | Low likelihood, high cost: lost hooks | The Claude Code side ships as a plugin and never edits settings. Other agents' files get a backup, an atomic write, and a refusal for anything unparseable. |
| Uses `session_id` from hook input as a file name, then deletes that file | Low: a crafted id could point outside the folder | ids must match `^[A-Za-z0-9_-]{1,128}$` |
| Auto-resume adds an alias to `~/.zshrc` / `~/.bash_profile` and wraps `claude` in a pty that types for you | Silent edits to your shell profile; input sent without you | Not included |
| Treats `SubagentStop` as idle | Can release the lock while the main agent is still working | Not hooked |

File and line references for each row: [docs/02](docs/02-security-model.md).

## Tests

```bash
./test.sh                                              # 16 checks on nodoze.sh, about 6 s
build/NoDoze.app/Contents/MacOS/NoDoze --self-test     # 12 checks on config-file editing
```

Neither test needs sudo or touches your real agent configs. What they cover, and what is still verified only by hand: [docs/05](docs/05-testing.md).

## Docs

The design record is in [docs/](docs/README.md). Read it in order the first time.

| # | Doc | What it settles |
| --- | --- | --- |
| 00 | [Charter](docs/00-charter.md) | The problem, scope, non-goals, what "done" means |
| 01 | [Architecture](docs/01-architecture.md) | How a lock is taken and released, the three rules, components, layout |
| 02 | [Security model](docs/02-security-model.md) | What NoDoze can and can't do, the original's issues with references, what's left |
| 03 | [Agent integrations](docs/03-agent-integrations.md) | Per-agent events, payloads, config files, how Connect edits them |
| 04 | [Menu bar app](docs/04-menu-bar-app.md) | The panel, the icon, state, building and signing |
| 05 | [Testing](docs/05-testing.md) | What each check proves, what is only verified by hand |
| 06 | [Roadmap](docs/06-roadmap.md) | What's done, what's next, acceptance criteria |
| 07 | [Risks and limits](docs/07-risks.md) | Known limits and how they're bounded |
| 08 | [Implementation notes](docs/08-implementation-notes.md) | Decisions made while building, and why |

## Repository layout

```text
skills/nodoze/nodoze.sh    the engine: start / stop / hold / status / stop-all
skills/nodoze/SKILL.md     lets Claude answer "is my Mac being kept awake?"
hooks/hooks.json           Claude Code plugin hooks
.claude-plugin/            plugin and local marketplace manifests
app/NoDoze.swift           menu bar app (SwiftUI), agent Connect logic, self-test
build-app.sh               builds build/NoDoze.app
assets/                    icon source (icon.svg), renders, make-icon.sh
test.sh                    script self-check
docs/                      design record
```

## License

[MIT](LICENSE).
