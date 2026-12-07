# 04 — Menu bar app

The app is a view and a set of buttons on top of the engine. It never holds a sleep assertion itself, and quitting it changes nothing about current or future locks.

## The panel

Clicking the menu bar cup opens a small panel that answers one question: is something keeping the Mac awake, and what? Everything you set once lives in the Settings window.

| Idle | Keeping awake (light) | Keeping awake (dark) |
| --- | --- | --- |
| <img src="images/panel-idle-light.png" width="260" alt="Panel when idle: Mac sleeps normally, no agent is working; Let Mac Sleep Now disabled"> | <img src="images/panel-light.png" width="260" alt="Panel with four locks, each showing agent and folder: agy nodoze, Claude Code Coding, Claude Code nodoze, Claude Code api-server"> | <img src="images/panel-dark.png" width="260" alt="The same panel in dark mode"> |

| Part | What it shows or does |
| --- | --- |
| Header | The logo (faded when idle), "Mac is staying awake" or "Mac sleeps normally". Under it: "Released after N min with no activity" while an agent holds a lock; for a manual hold only, "Until the hold ends or you let it sleep"; idle, "No agent is working". |
| Lock rows | One row per lock: agent name, the session's folder (from the hook's `cwd`, or Cursor's `workspace_roots[0]`), and how long it has been held ("< 1 min", "12 min", "1 hr 5 min", from `ps -o etime`). Two sessions in the same folder read "nodoze #1", "nodoze #2". |
| Actions | **Keep Awake For**: 30 minutes, 1, 2, 4 or 8 hours (`nodoze.sh hold`). **Let Mac Sleep Now** (`stop-all`), disabled when nothing holds the Mac. |
| Footer | **Settings…** (⌘,) and **Quit** (⌘Q) |

## The Settings window

| Light | Dark |
| --- | --- |
| <img src="images/settings-light.png" width="380" alt="Settings window: Agents section with Claude Code installed, Codex and agy connected, Cursor not connected; General section with Release after idle, Open at login, Lid-closed mode"> | <img src="images/settings-dark.png" width="380" alt="The same Settings window in dark mode"> |

| Section | What it holds |
| --- | --- |
| Agents | Claude Code: Install / Uninstall. Codex, agy, Cursor: Connect / Disconnect. Each row says its state in words ("Connected", "Not connected"). Codex shows **Needs approval** (orange) while any NoDoze hook lacks an approval in `~/.codex/config.toml`, with how to fix it: run `codex`, type `/hooks` ([03](03-agent-integrations.md)). The footer says Claude app chat and Cowork have no hooks. |
| General | **Release after idle**: 5, 15, 30 or 60 min, written to `~/.nodoze/idle-seconds`. **Open at login**. **Lid-closed mode**: installs or removes the sudoers rule behind the macOS admin dialog ([02](02-security-model.md) § Lid-closed mode). **How it protects your Mac** expands to the battery, Low Power Mode and heat limits. |
| Last result | The outcome of the last Connect, Install or toggle, at the bottom |

**Keeping the Claude Code plugin current.** The plugin runs its own copy of `nodoze.sh` from Claude's plugin cache. At launch, if that copy differs from the one in the app, the app reinstalls the plugin and says so under Last result. Running sessions pick up the new hooks when they restart.

It's a SwiftUI `Window` scene opened with `openWindow`, not the `Settings` scene: `showSettingsWindow:` no longer opens a `Settings` scene from macOS 14, and `SettingsLink` needs 14. The app targets 13.

The screenshots come from `NoDoze --snapshot` against real state. The Coding and nodoze Claude Code rows are live sessions; the agy and api-server rows are hook calls run by hand for the picture. The idle shot uses an empty state folder (`NODOZE_DIR`).

The app refreshes every 5 seconds by running `nodoze.sh status`, plus `nodoze.sh lid-sync` while lid-closed mode is on. Each is one short bash process, so the cost is negligible.

## The icon

- **App icon** (`assets/icon.svg`): a cream cup and saucer with steam, on a caramel tile in the standard macOS icon shape (an 824 pt body on a 1024 canvas). `assets/make-icon.sh` renders it to a transparent `icon.png` and builds `AppIcon.icns`. AppKit's SVG renderer skips SVG filters, so the tile shadow is added in `make-icon.swift` ([08](08-implementation-notes.md) § 9).
<img src="images/menu-glyphs.png" width="390" alt="Menu bar glyphs at 18 pt and enlarged, on light and dark menu bars: an outline cup (idle) and a filled cup with steam (keeping awake)">

- **Menu bar glyph** (`MenuIcon` in `app/NoDoze.swift`): the same cup, drawn as a one-color template image on a 36-unit grid and shown at 18 pt. macOS tints it for light menu bars, dark menu bars and colored wallpapers. **Idle, the cup is an outline; while a lock is held, it is filled and steaming**, so the whole silhouette changes and the state reads at a glance without opening the panel. The outline is inset by half its stroke so both cups are the same size. Chosen from four prototypes in `design-plans/images/glyph-options.png`; thin steam alone was easy to miss at 18 pt. Each state has an accessibility description.

## Building

```bash
./build-app.sh
```

This compiles `app/NoDoze.swift` with `swiftc -O -swift-version 5 -parse-as-library` for the host architecture, targeting macOS 13. It then:
- bundles `nodoze.sh`, `AppIcon.icns` and a copy of the plugin into `Contents/Resources`
- writes `Info.plist` (`LSUIElement`, so there's no Dock icon)
- ad-hoc signs the app

It was built and tested with Swift 6.4.2 on macOS 27.2.1 (arm64).

The binary has two developer modes:
- `--self-test`: runs the Connect checks ([05](05-testing.md)).
- `--snapshot <path.png>`: renders the panel offscreen. A path containing `settings` renders the Settings window instead, `dark` uses dark mode, and `menu` renders both menu bar glyphs on light and dark strips. Use it to check layout without clicking the menu bar.

## Signing, Gatekeeper, Open at Login

The build is ad-hoc signed, not notarized.
- **First launch:** macOS may block it. Allow it in **System Settings → Privacy & Security → Open Anyway**.
- **Open at Login:** uses `SMAppService.mainApp`. On an ad-hoc-signed build, registration may fail. The Settings window then shows the error instead of pretending it worked **[verify]**.

Both go away with a Developer ID signature and notarization ([06](06-roadmap.md)).
