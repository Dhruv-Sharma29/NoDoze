# Make the menu bar extra answer one question, and move setup to Settings

Written against: `e81abbe` plus the uncommitted lid-closed mode work (2026-12-07). Line numbers refer to that tree.

Sources for this plan:
- Rendered panel, light / dark / idle, from `NoDoze --snapshot` (2026-12-07). Same states as `docs/images/`.
- Apple HIG pages, quoted below with file and heading (copies in the `apple-hig` skill).
- An independent critique by Codex (codex-cli 0.166.0, read-only, given the same screenshots and source). Where it agrees with the HIG review, it's noted as **[both]**. Where this plan overrides it, the reason is given.

## Evidence chain

- Surface: the `MenuBarExtra` panel, `PanelView` in `app/NoDoze.swift` (`.menuBarExtraStyle(.window)`, line 627), 340 pt wide.
- Problem: the panel's job is to answer "is something keeping my Mac awake, and what?". In the awake screenshot, three lock rows sit above five agent rows, three settings and a three-line lid-closed caption. The idle panel is almost as tall as the awake one, because only `locksSection` is conditional (line 494). Codex reached the same conclusion on its own and ranked it its top issue. **[both]**
- Design evidence:
  - `the-menu-bar.md › Menu bar extras`: "Display a menu — not a popover — when people click your menu bar extra. Unless the app functionality you want to expose is too complex for a menu, avoid presenting it in a popover."
  - `settings.md › General settings`: "Put general, infrequently changed settings in your custom settings area." Agents are connected once, and idle timeout, Open at Login and lid-closed mode are set once.
  - `settings.md › Desktop (macOS)`: the Settings item in the app menu opens a settings window.
- Owner: `app/NoDoze.swift` (`NoDozeApp`, `PanelView`, `AgentRow`, `SectionLabel`, `Model`).
- Scope and affected surfaces: the menu bar extra, a new Settings window, `--snapshot`, `docs/04-menu-bar-app.md`, `docs/images/`.
- Uncertainty:
  - Refresh while the menu is open. An `NSMenu` tracks in its own run-loop mode, so the 5 s `Timer` (scheduled in the default mode) may not fire while the menu is open. Elapsed times would then freeze until it reopens. Validate in Phase 1.
  - The Settings window on macOS 13. `SettingsLink` needs macOS 14. On 13, open it with `NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)`, after `NSApp.activate(ignoringOtherApps: true)`, because the app is `LSUIElement`. This needs a decision (below).

## Design decision

Split the app into two surfaces with one job each:

1. **The menu bar extra becomes a real menu** (`.menuBarExtraStyle(.menu)`): state, who is holding the Mac awake, the two actions, Settings…, Quit. It answers the glance question in one look.
2. **A Settings window** (SwiftUI `Settings` scene) holds everything set once: agent connections, Release after idle, Open at Login, lid-closed mode.

This removes most of the length, the idle-state clutter and the dense lid-closed caption at once, because each of those is a symptom of settings living in the glance surface. The app's identity stays: the cup glyph, the steam signal, the plain "Mac is staying awake / Mac sleeps normally" wording **[Codex: keep]**.

Target menu (awake):

```text
Mac is staying awake                      (disabled item, bold)
  Claude Code · nodoze        12 min      (disabled items, one per lock)
  Claude Code · api-server     3 min
  agy · nodoze                 1 min
  Released after 5 min with no activity   (disabled, secondary; only if an agent lock exists)
─────────────
Keep Awake For                        ▸  30 Minutes / 1 Hour / 2 Hours / 4 Hours / 8 Hours
Let Mac Sleep Now
─────────────
Settings…                            ⌘,
Quit NoDoze                          ⌘Q
```

Idle: the first line reads "Mac sleeps normally", and the lock rows and the release line are omitted. **Let Mac Sleep Now stays visible but disabled**. This overrides Codex's "visible only while awake", per `the-menu-bar.md › Best practices`: "Always show the same set of menu items… disable the action instead of hiding it from the menu."

## Reuse

- `MenuBarExtra` (already used), `.menuBarExtraStyle(.menu)`, SwiftUI `Settings { }` scene, `Form`, `Toggle`, `Picker`, `Menu` (all system components, no new primitives).
- `Model` stays the single source of state. Both scenes take it with `.environmentObject(model)`.
- `MenuIcon.idle` / `.awake` unchanged in Phase 1.
- Exemplar for the menu's shape: macOS's own Battery and Focus menu bar extras (state first, actions, then a settings link last).

## Changes

### Phase 1: structure (the change everything else depends on)

1. `app/NoDoze.swift`, `NoDozeApp.body`
   - Change: switch `.menuBarExtraStyle(.window)` to `.menu`. Replace `PanelView` with a `StatusMenu` view of `Text` / `Button` / `Menu` / `Divider` items in the order above. Add a `Settings { SettingsView().environmentObject(model) }` scene.
   - Change: "Settings…" item. On macOS 14+, `SettingsLink`. On 13, a `Button` that activates the app, then sends `showSettingsWindow:`.
   - Preserve: the menu bar label (`MenuIcon` by lock state), every existing action, the 5 s refresh.
   - Verify: clicking the glyph shows a native menu. Every item from the target layout is present and enabled exactly as described, in light and dark mode.
2. `app/NoDoze.swift`, new `SettingsView`
   - Change: a `Form` (`.formStyle(.grouped)`), about 460 pt wide, with two sections:
     - **Agents:** the current agent rows.
     - **General:** Release after idle, Open at login, Lid-closed mode.
     - Settings this small need no toolbar panes: one window, two sections.
   - Preserve: Connect / Disconnect, Install / Uninstall, and the message text, now under the section it belongs to instead of the panel footer.
   - Verify: every control that was in the panel works from the window, and the window comes to the front when opened from the menu.
3. `app/NoDoze.swift`, `Model.refresh` timer
   - Change: schedule the timer in `.common` run-loop modes (`RunLoop.main.add(timer, forMode: .common)`), so it fires while the menu is open.
   - Verify: open the menu for 70 s with an agent working, and the elapsed time advances.
4. `app/NoDoze.swift`, `SelfTest.snapshot`
   - Change: snapshot the Settings window (light, dark). A SwiftUI `.menu` can't render offscreen: for the menu, record a real screenshot by hand in `docs/images/`.
   - Verify: `--snapshot` still produces PNGs; the docs table points at the new images.

### Phase 2: status that reads correctly at a glance

5. Lock rows say *which* session **[both]**
   - Problem: two identical "Claude Code" rows (screenshot, `Text(lock.title)` line 499). The header's "3 locks held" can't be matched to them.
   - Change: in `skills/nodoze/nodoze.sh` `start`, also read the hook's `cwd`. That's `cwd` for Claude Code, Codex and agy; `workspace_roots[0]` for Cursor. Store its last path component next to the pid, in a `<agent>.<sid>.dir` file (validated: no `/`, at most 64 characters). `status` gains a fifth column. Rows show `Claude Code · nodoze`. With no folder, rows fall back to `Claude Code`, then `· 2`, `· 3` for duplicates.
   - Preserve: older readers of `status`. The app's parser (`Model.refresh`) requires `f.count == 4` today: change it to `>= 4` in the same commit. Cursor's `workspace_roots` field is from its hook docs, not yet seen live **[verify]**.
   - Verify: `test.sh` gains a check for the folder column and for a hostile `cwd` (`../../x`, 1 MB).
6. Elapsed times say what they are **[Codex]**
   - Problem: `00:07` (from `ps -o etime`, line 501) reads like a countdown or a clock.
   - Change: format as `12 min`, `1 hr 5 min`, `< 1 min`, right-aligned and secondary.
   - Verify: a lock over an hour shows `1 hr …`, not `01:02:03`.
7. The release line is true for the locks shown
   - Problem: the subtitle always says "released after N min idle" (line 490). A manual hold (`hold`, `-t <seconds>`) isn't released by idle time. With only a hold active, the line is false.
   - Change: show "Released after N min with no activity" only when at least one agent lock exists. Give the manual hold row its end time instead: `Manual hold · until 7:30 PM`, from the hold's start plus its duration, stored by `hold` in `manual.manual.until`.
   - Verify: hold-only state shows no idle line; mixed state shows both.

### Phase 3: Settings window content and copy

8. Status by text, not just a green circle **[both]**
   - Problem: a green check means "connected", but sits next to a lock list where green reads as "working". The empty circle means both "Cursor: not connected" and "Claude app chat: can't connect" (line 544).
   - Change: in `SettingsView`, each agent row is a `LabeledContent`-style row: name, status text (`Connected` / `Not connected` / `Needs approval`), and the button. Drop the circle icons. Move "Claude app chat and Cowork have no hooks; use Keep Awake For" to the section's footer text, not a row.
8a. Codex "Needs approval" (new, from this session's bug)
   - Problem: Codex skips unreviewed hooks without telling anyone, so "Connected" was shown while nothing worked.
   - Change: if `~/.codex/config.toml` has no `[hooks.state."<…>/hooks.json:user_prompt_submit:…"]` entry with a `trusted_hash`, show `Needs approval: run codex, type /hooks`. This is read-only, a substring check, with no TOML library.
   - Verify: remove the trust entries from a copy of the file in a test, and the status shows Needs approval.
9. Lid-closed mode: one line plus a disclosure **[both]**
   - Change: `Toggle("Lid-closed mode")` with one caption line: "Keeps agents working with the lid closed. Asks for your admin password." Below it, a `DisclosureGroup("How it protects your Mac")` with the battery, Low Power Mode and heat limits, and the ventilation warning. Remove the panel-footer lid text (line 582) entirely.
   - Preserve: the toggle's admin-dialog behavior, and the toggle reflects `LidMode.isOn` after refresh.
   - Verify: toggling from the Settings window shows the macOS admin dialog. Clicking the toggle in a frontmost window is also the cleanest fix for the dialog issue seen on 2026-12-07.
10. One capitalization style per control type
   - Problem: checkbox labels mix title style ("Open at Login", line 555) and sentence style ("Lid-closed mode", line 559).
   - Change: sentence style for checkbox and picker labels ("Open at login", "Lid-closed mode", "Release after idle"); title style for buttons and menu items ("Keep Awake For", "Let Mac Sleep Now"), per `writing.md`: "Choose a style for each UI element type and use it consistently." Menu items that open a submenu drop the ellipsis (`Keep Awake For ▸`). `buttons.md` reserves the ellipsis for controls that open another window or need more input.

### Phase 4: glyph (judgment; prototype before committing)

11. Active glyph distinct at 18 pt **[Codex]**
   - Problem: steam is the only state difference. In `menu-glyphs.png` at 1×, the steam is three thin strokes about 5 pt tall.
   - Change: prototype two options at 1× and 2× on light and dark bars: (a) heavier, taller steam; (b) a filled cup when awake and an outline cup when idle. Pick one by looking at real menu bars, not by argument.
   - Preserve: template image, accessibility descriptions, the cup.
   - Prototype (2026-12-07): `glyph-prototype.swift` renders today's glyph and three variants at 2× on light and dark bars next to system symbols (`images/glyph-options.png`). A: bolder, taller steam. B: outline cup when idle, filled with steam when awake. C: both. Bolder steam crowds at 18 pt; the outline/filled change is the biggest silhouette difference and follows the SF Symbols habit of fill for "on". Recommended: **B**. The user chose B, and it shipped in `MenuIcon` the same day.

## Scope

- Inherit: everything in the current panel, regrouped. No feature is removed.
- Verify: `--self-test`, `--snapshot`, `test.sh`, the Claude Code plugin skill text (it mentions "the NoDoze menu bar app"), and the README's "Using it" table.
- Exclude: engine behavior beyond the `status` folder column, the hold end time, and the Codex trust read. The lid-closed mode logic stays as is.

## Validation

- Product: with an agent working, one click on the glyph shows which agent, in which folder, for how long, and the two actions, with no scrolling. Idle, the menu is 6 items.
- Interface: light, dark and increased contrast. Menu open for more than 60 s (times advance). 0, 1 and 5 locks. Hold only; agent only; both. Settings window opened from the menu while another app is frontmost. Lid-closed toggle on and off.
- System: no custom-drawn controls added. Settings uses `Form`, and the menu uses standard items.
- Repository: `./test.sh` → `PASS: all nodoze.sh checks`; `build/NoDoze.app/Contents/MacOS/NoDoze --self-test` → `PASS: app self-test`.

## Stop conditions

- Stop Phase 1 if the `.menu` style can't refresh while open, even in `.common` mode. Then keep `.window`, but cut it down to the menu's content and move setup to Settings anyway. The split is the important half.
- Stop if `showSettingsWindow:` fails on macOS 13 and raising the minimum to macOS 14 isn't approved.
- Stop item 8a if the Codex trust key format can't be matched reliably. Show nothing rather than a wrong "Needs approval".

## Design documentation

After acceptance and validation, rewrite `docs/04-menu-bar-app.md` § The panel as two sections (Menu, Settings window) with new screenshots. Record the decision in `docs/08-implementation-notes.md`: "Menu bar extra is a menu, settings in a Settings window (HIG `the-menu-bar.md › Menu bar extras`)."

## Decisions (2026-12-07)

The user chose **Option B, the trimmed panel**, after comparing mockups (`images/menu-bar-options-*.png`). Phase 1 was built that way: the panel keeps `.window` style with only state, locks, Keep Awake For, Let Mac Sleep Now, Settings… and Quit, and a `Window` scene (not `Settings`, see below) holds the rest. macOS 13 stays the minimum. Items 6, 7, 8, 9 and 10 came along with the new views. Item 5 (folder per lock) followed the same day. 8a (Codex "Needs approval") followed too. Phase 4 followed with variant B (outline when idle). Nothing in this plan is open. See `docs/08-implementation-notes.md` § 13.

Original questions:

1. Menu vs a trimmed panel. This plan recommends a real menu (HIG). A trimmed `.window` panel keeps live-updating times without run-loop concerns, but goes against the HIG line above.
2. macOS 13 support. Keep it (use the `showSettingsWindow:` fallback), or raise the minimum to 14 and use `SettingsLink`.
