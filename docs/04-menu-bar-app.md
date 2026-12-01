# 04 — Menu bar app

The app is a view and a set of buttons on top of the engine. It never holds a sleep assertion itself, and quitting it changes nothing about current or future locks.

## The panel

| Idle | Keeping awake (light) | Keeping awake (dark) |
| --- | --- | --- |
| <img src="images/panel-idle-light.png" width="260" alt="Panel when idle: Mac sleeps normally; Let Mac Sleep Now disabled"> | <img src="images/panel-light.png" width="260" alt="Panel with two locks: Claude Code and a manual hold"> | <img src="images/panel-dark.png" width="260" alt="The same panel in dark mode"> |

The screenshots come from `NoDoze --snapshot` against real state. The Claude Code lock is a live Claude app Code-tab session. The idle shot uses an empty state folder (`NODOZE_DIR`).

| Section | What it shows or does |
| --- | --- |
| Header | The logo (faded when idle), "Mac is staying awake" or "Mac sleeps normally", the lock count and idle timeout |
| Keeping awake for | One row per lock: agent name and elapsed time from `ps -o etime` |
| Keep awake | **Keep Awake For…**: 30 min, 1, 2, 4 or 8 h (`nodoze.sh hold`). **Let Mac Sleep Now** (`stop-all`). |
| Agents | Claude Code: Install / Uninstall. Codex, Gemini CLI, Cursor: Connect / Disconnect. Claude app chat and Cowork: a note to use holds. |
| Settings | **Release after idle**: 5, 15, 30 or 60 min, written to `~/.nodoze/idle-seconds`. **Open at Login**. |
| Footer | The last action's result, a clamshell-mode reminder, Quit |

The app refreshes every 5 seconds by running `nodoze.sh status`. That's one short bash process, so the cost is negligible.

## The icon

- **App icon** (`assets/icon.svg`): a cream cup and saucer with steam, on a caramel tile in the standard macOS icon shape (an 824 pt body on a 1024 canvas). `assets/make-icon.sh` renders it to a transparent `icon.png` and builds `AppIcon.icns`. AppKit's SVG renderer skips SVG filters, so the tile shadow is added in `make-icon.swift` ([08](08-implementation-notes.md) § 9).
<img src="images/menu-glyphs.png" width="390" alt="Menu bar glyphs at 18 pt and enlarged, on light and dark menu bars: a cup without steam (idle) and with steam (keeping awake)">

- **Menu bar glyph** (`MenuIcon` in `app/NoDoze.swift`): the same cup, drawn as a one-color template image on a 36-unit grid and shown at 18 pt. macOS tints it for light menu bars, dark menu bars and colored wallpapers. **Steam appears only while a lock is held**, so the menu bar shows the state without opening the panel. Each state has an accessibility description.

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
- `--snapshot <path.png>`: renders the panel offscreen. A path containing `dark` uses dark mode, and one containing `menu` renders both menu bar glyphs on light and dark strips. Use it to check layout without clicking the menu bar.

## Signing, Gatekeeper, Open at Login

The build is ad-hoc signed, not notarized.
- **First launch:** macOS may block it. Allow it in **System Settings → Privacy & Security → Open Anyway**.
- **Open at Login:** uses `SMAppService.mainApp`. On an ad-hoc-signed build, registration may fail. The panel then shows the error instead of pretending it worked **[verify]**.

Both go away with a Developer ID signature and notarization ([06](06-roadmap.md)).
