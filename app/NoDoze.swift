// NoDoze menu bar app: shows what's keeping the Mac awake, offers timed holds,
// and connects coding agents' hooks to ~/.nodoze/nodoze.sh. Needs no root, except the
// opt-in lid-closed mode, which installs a sudoers rule for `pmset -a disablesleep 0|1` only.
// Build with ../build-app.sh. `NoDoze --self-test` checks the hook-file editing.
import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Paths and the shared script

let home = FileManager.default.homeDirectoryForCurrentUser
let stateDir = home.appendingPathComponent(".nodoze")
let installedScript = stateDir.appendingPathComponent("nodoze.sh")
let idleFile = stateDir.appendingPathComponent("idle-seconds")

/// Copies the bundled script to ~/.nodoze so agent hooks have a stable path that updates with the app.
func installScript() {
    guard let bundled = Bundle.main.url(forResource: "nodoze", withExtension: "sh"),
          let data = try? Data(contentsOf: bundled) else { return }
    let fm = FileManager.default
    try? fm.createDirectory(at: stateDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    if (try? Data(contentsOf: installedScript)) != data {
        try? data.write(to: installedScript, options: .atomic)
    }
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installedScript.path)
}

@discardableResult
func nodoze(_ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = [installedScript.path] + args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// MARK: - Agents and their hook files

struct Agent: Identifiable {
    enum Format { case claudeStyle, cursor, agy }
    let id: String          // also the agent name passed to nodoze.sh
    let name: String
    var file: URL
    let format: Format
    let startEvents: [(event: String, matcher: String?)]
    let stopEvents: [String]
    var note: String = ""

    static let all: [Agent] = [
        Agent(id: "codex", name: "Codex", file: home.appendingPathComponent(".codex/hooks.json"),
              format: .claudeStyle,
              startEvents: [("UserPromptSubmit", nil), ("PreToolUse", ".*")],
              stopEvents: ["Stop", "Interrupt", "SessionEnd"],
              note: "Codex skips new hooks until you approve them: run codex in a terminal, type /hooks and trust the NoDoze entries."),
        // agy reads named hooks from its global customization root; no "hooks" wrapper.
        Agent(id: "agy", name: "agy", file: home.appendingPathComponent(".gemini/config/hooks.json"),
              format: .agy,
              startEvents: [("PreInvocation", nil)], stopEvents: ["Stop"],
              note: "New agy sessions pick it up."),
        Agent(id: "cursor", name: "Cursor", file: home.appendingPathComponent(".cursor/hooks.json"),
              format: .cursor,
              startEvents: [("beforeSubmitPrompt", nil), ("afterFileEdit", nil), ("afterMCPExecution", nil)],
              stopEvents: ["stop"]),
    ]
}

enum HookFile {
    static let marker = "/.nodoze/nodoze.sh"

    struct Refused: LocalizedError {
        let errorDescription: String?
    }

    static func command(_ action: String, _ agent: String) -> String {
        "\"$HOME/.nodoze/nodoze.sh\" \(action) \(agent)"
    }

    static func isConnected(_ a: Agent) -> Bool {
        (try? String(contentsOf: a.file, encoding: .utf8))?.contains(marker) ?? false
    }

    /// Reads the file as a JSON object. A missing file is an empty object; anything we can't
    /// parse (JSON with comments, an array, another format) is refused so we never clobber it.
    static func load(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Refused(errorDescription: "\(url.lastPathComponent) isn't plain JSON, so NoDoze left it alone.")
        }
        if let h = obj["hooks"], !(h is [String: Any]) {
            throw Refused(errorDescription: "\(url.lastPathComponent) has an unexpected \"hooks\" value, so NoDoze left it alone.")
        }
        return obj
    }

    static func isOurs(_ entry: Any) -> Bool {
        guard let d = try? JSONSerialization.data(withJSONObject: entry) else { return false }
        return String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/").contains(marker)
    }

    /// Removes only entries that run nodoze.sh; drops events left empty by that.
    static func strip(_ hooks: inout [String: Any]) {
        for (event, value) in hooks {
            guard var list = value as? [Any] else { continue }
            list.removeAll(where: isOurs)
            hooks[event] = list.isEmpty ? nil : list
        }
    }

    static func entry(_ a: Agent, _ action: String, matcher: String?) -> [String: Any] {
        let cmd = command(action, a.id)
        switch a.format {
        case .cursor:
            return ["command": cmd]
        case .agy:
            return ["type": "command", "command": cmd]
        case .claudeStyle:
            var e: [String: Any] = ["hooks": [["type": "command", "command": cmd]]]
            if let matcher { e["matcher"] = matcher }
            return e
        }
    }

    static func connect(_ a: Agent) throws {
        var root = try load(a.file)
        if a.format == .agy {  // one named hook, "nodoze", holding flat handler lists
            var spec: [String: Any] = [:]
            for s in a.startEvents { spec[s.event] = [entry(a, "start", matcher: nil)] }
            for s in a.stopEvents { spec[s] = [entry(a, "stop", matcher: nil)] }
            root["nodoze"] = spec
            return try write(root, to: a.file, backup: true)
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        strip(&hooks)
        func add(_ event: String, _ e: [String: Any]) {
            hooks[event] = (hooks[event] as? [Any] ?? []) + [e]
        }
        for s in a.startEvents { add(s.event, entry(a, "start", matcher: s.matcher)) }
        for s in a.stopEvents { add(s, entry(a, "stop", matcher: nil)) }
        root["hooks"] = hooks
        if a.format == .cursor, root["version"] == nil { root["version"] = 1 }
        try write(root, to: a.file, backup: true)
    }

    static func disconnect(_ a: Agent) throws {
        guard FileManager.default.fileExists(atPath: a.file.path) else { return }
        var root = try load(a.file)
        if a.format == .agy {
            root["nodoze"] = nil
            return try write(root, to: a.file, backup: true)
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        strip(&hooks)
        root["hooks"] = hooks
        try write(root, to: a.file, backup: true)
    }

    static func write(_ root: [String: Any], to url: URL, backup: Bool) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if backup, fm.fileExists(atPath: url.path) {
            let bak = url.appendingPathExtension("nodoze-backup")
            try? fm.removeItem(at: bak)
            try fm.copyItem(at: url, to: bak)
        }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - Codex hook approval

/// Codex silently skips hooks you haven't approved in `/hooks`. Approvals live in config.toml as
/// `[hooks.state."<hooks file>:<event_snake>:<group>:<handler>"]` with a `trusted_hash`.
enum CodexTrust {
    static let config = home.appendingPathComponent(".codex/config.toml")

    /// The trust keys of NoDoze's own handlers in a Codex hooks.json.
    static func ourKeys(_ hooksFile: URL) -> [String] {
        guard let hooks = (try? HookFile.load(hooksFile))?["hooks"] as? [String: Any] else { return [] }
        var keys: [String] = []
        for (event, value) in hooks {
            let snake = event.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression).lowercased()
            for (g, group) in (value as? [[String: Any]] ?? []).enumerated() {
                for (h, handler) in (group["hooks"] as? [Any] ?? []).enumerated() where HookFile.isOurs(handler) {
                    keys.append("\(hooksFile.path):\(snake):\(g):\(h)")
                }
            }
        }
        return keys
    }

    /// True when some NoDoze handler has no approval, or one that is turned off.
    /// ponytail: can't recompute Codex's trusted_hash, so a hook changed after approval still passes.
    static func needsApproval(hooksFile: URL, config: String) -> Bool {
        ourKeys(hooksFile).contains { key in
            guard let start = config.range(of: "[hooks.state.\"\(key)\"]") else { return true }
            let rest = config[start.upperBound...]
            let section = rest[..<(rest.range(of: "\n[")?.lowerBound ?? rest.endIndex)]
            return !section.contains("trusted_hash") ||
                section.range(of: #"(?m)^\s*enabled\s*=\s*false"#, options: .regularExpression) != nil
        }
    }
}

// MARK: - Claude Code plugin (CLI and the Claude app's Code tab)

enum ClaudeCLI {
    static let pluginDir = stateDir.appendingPathComponent("plugin")

    /// GUI apps don't inherit the shell PATH, so look in the usual install spots.
    static func find() -> URL? {
        ["\(home.path)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home.path)/.claude/local/claude"]
            .map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func run(_ claude: URL, _ args: [String]) -> (ok: Bool, output: String) {
        let p = Process()
        p.executableURL = claude
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (false, error.localizedDescription) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func install(_ claude: URL) -> String {
        // Copy the plugin to a stable path so the marketplace source survives app moves/updates.
        let fm = FileManager.default
        guard let bundled = Bundle.main.resourceURL?.appendingPathComponent("plugin") else { return "Plugin files missing from the app." }
        try? fm.removeItem(at: pluginDir)
        do { try fm.copyItem(at: bundled, to: pluginDir) } catch { return "Couldn't copy plugin: \(error.localizedDescription)" }

        if !run(claude, ["plugin", "marketplace", "add", pluginDir.path]).ok {
            _ = run(claude, ["plugin", "marketplace", "update", "nodoze-local"])  // already added: refresh it
        }
        let r = run(claude, ["plugin", "install", "nodoze@nodoze-local"])
        return r.ok ? "Installed. New Claude Code sessions (terminal and the Claude app's Code tab) keep the Mac awake while working."
                    : "Install failed: \(r.output.suffix(200))"
    }

    /// Where Claude keeps its copy of the plugin, from installed_plugins.json.
    static func installPath() -> URL? {
        let file = home.appendingPathComponent(".claude/plugins/installed_plugins.json")
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = (root["plugins"] as? [String: Any])?["nodoze@nodoze-local"] as? [[String: Any]],
              let path = entries.first?["installPath"] as? String else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// The plugin runs its own copy of nodoze.sh from Claude's cache, so an app update doesn't
    /// reach Claude Code sessions until the plugin is reinstalled. Compares the files that matter.
    static func isStale(installed: URL, bundled: URL) -> Bool {
        ["skills/nodoze/nodoze.sh", "hooks/hooks.json", "skills/nodoze/SKILL.md", ".claude-plugin/plugin.json"].contains {
            (try? Data(contentsOf: installed.appendingPathComponent($0))) != (try? Data(contentsOf: bundled.appendingPathComponent($0)))
        }
    }

    static func uninstall(_ claude: URL) -> String {
        let r = run(claude, ["plugin", "uninstall", "nodoze@nodoze-local"])
        _ = run(claude, ["plugin", "marketplace", "remove", "nodoze-local"])
        return r.ok ? "Removed the Claude Code plugin." : "Uninstall failed: \(r.output.suffix(200))"
    }
}

// MARK: - Lid-closed mode (opt-in, needs an admin password once)

enum LidMode {
    static let rule = "/private/etc/sudoers.d/nodoze"
    static var isOn: Bool { FileManager.default.fileExists(atPath: rule) }

    /// The sudoers line: this user may run exactly these two pmset commands as root, nothing else.
    static func sudoersLine(_ user: String) -> String? {
        guard user.range(of: "^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$", options: .regularExpression) != nil else { return nil }
        return "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
    }

    /// Root shell run behind the macOS admin prompt. The temp file is made by root inside
    /// sudoers.d (names with a dot are skipped by sudo), checked by visudo, then moved in place.
    static func script(on: Bool, user: String) -> String? {
        guard on else { return "rm -f \(rule); /usr/bin/pmset -a disablesleep 0" }
        guard let line = sudoersLine(user) else { return nil }
        return """
        set -e; t=$(mktemp /private/etc/sudoers.d/.nodoze.XXXXXX); printf '%s\\n' '\(line)' > "$t"; \
        chmod 0440 "$t"; /usr/sbin/visudo -cf "$t" >/dev/null || { rm -f "$t"; exit 1; }; mv -f "$t" \(rule)
        """
    }

    /// Shows the standard macOS admin password dialog and blocks until it's answered. Runs the
    /// AppleScript in-process on the main thread: an `osascript` child of a menu-bar-only app
    /// never got to show the dialog.
    @MainActor static func set(on: Bool) -> String {
        guard let sh = script(on: on, user: NSUserName()) else { return "Your username can't be used in a sudoers rule." }
        let escaped = sh.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        activateApp()
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
        if error == nil {
            nodoze(["lid-sync"])
            return on ? "Lid-closed mode on. While an agent works, the Mac stays awake with the lid closed, until the battery drops below 20%."
                      : "Lid-closed mode off. Closing the lid sleeps the Mac again."
        }
        if error?[NSAppleScript.errorNumber] as? Int == -128 { return "Cancelled." }
        return "Couldn't change lid-closed mode: \(error?[NSAppleScript.errorMessage] as? String ?? "unknown error")"
    }
}

// MARK: - Model

struct Lock: Identifiable {
    let agent, session, elapsed: String
    var folder = ""       // the session's folder name, when the hook sent one
    var number: Int?      // set when two locks would otherwise look the same
    var id: String { agent + "." + session }

    /// What tells this lock apart from the others: "nodoze", "nodoze #2", "#2" or "".
    var detail: String { [folder, number.map { "#\($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }

    /// Numbers locks that share an agent and folder, in order: two sessions in one folder read "#1", "#2".
    static func numbered(_ locks: [Lock]) -> [Lock] {
        let key = { (l: Lock) in l.agent + "/" + l.folder }
        let counts = Dictionary(grouping: locks, by: key).mapValues(\.count)
        var seen: [String: Int] = [:]
        return locks.map { l in
            var l = l
            if counts[key(l)]! > 1 { seen[key(l), default: 0] += 1; l.number = seen[key(l)] }
            return l
        }
    }

    var title: String {
        switch agent {
        case "claude": return "Claude Code"
        case "codex": return "Codex"
        case "agy": return "agy"
        case "cursor": return "Cursor"
        case "manual": return "Manual hold"
        default: return agent.capitalized
        }
    }

    /// `ps -o etime` ([[dd-]hh:]mm:ss) as "< 1 min", "12 min", "1 hr 5 min": a clock-like
    /// "00:07" reads as a countdown.
    static func pretty(_ etime: String) -> String {
        let dayParts = etime.split(separator: "-")
        let days = dayParts.count == 2 ? Int(dayParts[0]) ?? 0 : 0
        let hms = (dayParts.last ?? "").split(separator: ":").compactMap { Int($0) }
        guard hms.count >= 2 else { return etime }
        let total = days * 1440 + (hms.count == 3 ? hms[0] : 0) * 60 + hms[hms.count - 2]
        if total < 1 { return "< 1 min" }
        if total < 60 { return "\(total) min" }
        return total % 60 == 0 ? "\(total / 60) hr" : "\(total / 60) hr \(total % 60) min"
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var locks: [Lock] = []
    @Published var connected: [String: Bool] = [:]
    @Published var claudePluginInstalled = false
    @Published var codexNeedsApproval = false
    @Published var message: String?
    @Published var idleMinutes: Int {
        didSet { try? String(idleMinutes * 60).write(to: idleFile, atomically: true, encoding: .utf8) }
    }
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled
    @Published var lidMode = LidMode.isOn
    @Published var lidBusy = false

    private var timer: Timer?

    init() {
        installScript()
        let secs = Int((try? String(contentsOf: idleFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 900
        idleMinutes = max(1, secs / 60)
        refresh()
        updateClaudePluginIfStale()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        locks = Lock.numbered(nodoze(["status"]).split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count >= 4 ? Lock(agent: f[0], session: f[1], elapsed: f[3], folder: f.count > 4 ? f[4] : "") : nil
        })
        for a in Agent.all { connected[a.id] = HookFile.isConnected(a) }
        if connected["codex"] == true, let codex = Agent.all.first(where: { $0.id == "codex" }) {
            let config = (try? String(contentsOf: CodexTrust.config, encoding: .utf8)) ?? ""
            codexNeedsApproval = CodexTrust.needsApproval(hooksFile: codex.file, config: config)
        } else {
            codexNeedsApproval = false
        }
        lidMode = LidMode.isOn
        if lidMode { nodoze(["lid-sync"]) }  // also clears a disablesleep left over from a reboot or crash
        let installed = home.appendingPathComponent(".claude/plugins/installed_plugins.json")
        claudePluginInstalled = ((try? String(contentsOf: installed, encoding: .utf8)) ?? "").contains("\"nodoze@")
    }

    func hold(minutes: Int) {
        nodoze(["hold", String(minutes * 60)])
        refresh()
    }

    func sleepNow() {
        nodoze(["stop-all"])
        refresh()
    }

    func toggle(_ a: Agent) {
        do {
            if connected[a.id] == true {
                try HookFile.disconnect(a)
                message = "\(a.name) disconnected."
            } else {
                try HookFile.connect(a)
                message = "\(a.name) connected. Backup saved next to \(a.file.lastPathComponent). \(a.note)"
            }
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    @Published var claudeBusy = false

    /// Installs or removes the NoDoze plugin for Claude Code. User-scope plugins load in the
    /// terminal CLI and in the Claude app's Code tab alike, so one install covers both.
    func setClaudePlugin(installed: Bool) {
        guard let claude = ClaudeCLI.find() else {
            message = "Couldn't find the claude command. Install Claude Code first."
            return
        }
        claudeBusy = true
        message = installed ? "Installing the Claude Code plugin…" : "Removing the Claude Code plugin…"
        Task.detached {
            let result = installed ? ClaudeCLI.install(claude) : ClaudeCLI.uninstall(claude)
            await MainActor.run {
                self.claudeBusy = false
                self.message = result
                self.refresh()
            }
        }
    }

    /// At launch: if the installed Claude Code plugin differs from the one in this app, reinstall it.
    /// `claude plugin update` only acts on a version change, so this uninstalls and installs.
    func updateClaudePluginIfStale() {
        guard let bundled = Bundle.main.resourceURL?.appendingPathComponent("plugin"),
              let installed = ClaudeCLI.installPath(),
              ClaudeCLI.isStale(installed: installed, bundled: bundled),
              let claude = ClaudeCLI.find() else { return }
        claudeBusy = true
        Task.detached {
            _ = ClaudeCLI.uninstall(claude)
            let result = ClaudeCLI.install(claude)
            let ok = ClaudeCLI.installPath().map { !ClaudeCLI.isStale(installed: $0, bundled: bundled) } ?? false
            await MainActor.run {
                self.claudeBusy = false
                self.message = ok ? "Updated the Claude Code plugin to match this version of NoDoze. Running sessions pick it up on their next restart."
                                  : "Couldn't update the Claude Code plugin: \(result) Try Uninstall, then Install."
                self.refresh()
            }
        }
    }

    func setLidMode(_ on: Bool) {
        lidBusy = true
        DispatchQueue.main.async {  // let the click finish before the modal admin dialog
            self.message = LidMode.set(on: on)
            self.lidBusy = false
            self.refresh()
        }
    }

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "Couldn't change Open at Login: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Menu bar glyph (the app logo as a one-color template; filled with steam = keeping awake, outline = idle)

enum MenuIcon {
    static let awake = make(steaming: true)
    static let idle = make(steaming: false)

    /// Drawn on a 36-unit grid, shown at 18pt. Vector drawing stays crisp on every display.
    static func make(steaming: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let t = NSAffineTransform()
            t.scale(by: 0.5)
            t.concat()
            NSColor.black.set()

            func stroke(_ path: NSBezierPath) {
                path.lineWidth = 2.6
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }
            // Awake: a filled cup. Idle: an outline, inset by half the stroke so both are the same size.
            let i: CGFloat = steaming ? 0 : 1.3
            let cup = NSBezierPath()
            cup.move(to: NSPoint(x: 5 + i, y: 14 + i))
            cup.line(to: NSPoint(x: 27 - i, y: 14 + i))
            cup.line(to: NSPoint(x: 27 - i, y: 19))
            cup.curve(to: NSPoint(x: 16, y: 30 - i), controlPoint1: NSPoint(x: 27 - i, y: 26), controlPoint2: NSPoint(x: 23, y: 30 - i))
            cup.curve(to: NSPoint(x: 5 + i, y: 19), controlPoint1: NSPoint(x: 9, y: 30 - i), controlPoint2: NSPoint(x: 5 + i, y: 26))
            cup.close()
            if steaming { cup.fill() } else { stroke(cup) }

            NSBezierPath(ovalIn: NSRect(x: 1.5, y: 31, width: 29, height: 4)).fill()  // saucer

            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 26.5, y: 16.5))
            handle.curve(to: NSPoint(x: 26, y: 26), controlPoint1: NSPoint(x: 33.5, y: 16), controlPoint2: NSPoint(x: 34, y: 26))
            stroke(handle)

            if steaming {
                for (x, top) in [(10.5, 4.0), (16.0, 1.5), (21.5, 4.0)] {
                    let s = NSBezierPath()
                    s.move(to: NSPoint(x: x, y: 11))
                    s.curve(to: NSPoint(x: x, y: top), controlPoint1: NSPoint(x: x - 2.5, y: 8.5), controlPoint2: NSPoint(x: x + 2.5, y: top + 3))
                    stroke(s)
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = steaming ? "NoDoze: keeping Mac awake" : "NoDoze: Mac sleeps normally"
        return image
    }
}

// MARK: - UI

/// macOS 14 ignores `ignoringOtherApps`; its cooperative `activate()` is the one that works there.
@MainActor func activateApp() {
    if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
}

/// The menu bar panel answers one question: is something keeping the Mac awake, and what?
/// Everything set once (agents, idle timeout, login, lid-closed mode) lives in SettingsView.
struct PanelView: View {
    @EnvironmentObject var model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if awake {
                ForEach(model.locks) { lock in
                    HStack {
                        Text(lock.title)
                        Text(lock.detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Lock.pretty(lock.elapsed)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
                .padding(.top, 8)
            }
            HStack(spacing: 8) {
                Menu("Keep Awake For") {
                    ForEach(Self.holdChoices, id: \.1) { choice in
                        Button(choice.0) { model.hold(minutes: choice.1) }
                    }
                }
                .fixedSize()
                Spacer()
                Button("Let Mac Sleep Now") { model.sleepNow() }
                    .disabled(!awake)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            HStack {
                Button("Settings…") {
                    openWindow(id: "settings")
                    activateApp()  // menu-bar-only app: bring the window forward; the panel closes as it loses key
                }
                .keyboardShortcut(",")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 340)
        .onAppear { model.refresh() }
    }

    private var awake: Bool { !model.locks.isEmpty }

    private static let holdChoices: [(String, Int)] =
        [("30 Minutes", 30), ("1 Hour", 60), ("2 Hours", 120), ("4 Hours", 240), ("8 Hours", 480)]

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .saturation(awake ? 1 : 0)
                .opacity(awake ? 1 : 0.6)
            VStack(alignment: .leading, spacing: 3) {
                Text(awake ? "Mac is staying awake" : "Mac sleeps normally").font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    /// The idle rule only applies to agent locks; a manual hold ends on its own timer.
    private var subtitle: String {
        if model.locks.contains(where: { $0.agent != "manual" }) {
            return "Released after \(model.idleMinutes) min with no activity"
        }
        return awake ? "Until the hold ends or you let it sleep" : "No agent is working"
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: Model
    @State private var showLidDetails = false

    var body: some View {
        Form {
            Section {
                AgentRow(name: "Claude Code", status: model.claudePluginInstalled ? "Installed" : "Not installed",
                         button: model.claudeBusy ? "Working…" : (model.claudePluginInstalled ? "Uninstall" : "Install"),
                         note: "Terminal and the Claude app's Code tab.") {
                    model.setClaudePlugin(installed: !model.claudePluginInstalled)
                }
                .disabled(model.claudeBusy)
                ForEach(Agent.all) { a in
                    let on = model.connected[a.id] == true
                    let pending = a.id == "codex" && on && model.codexNeedsApproval
                    AgentRow(name: a.name, status: pending ? "Needs approval" : (on ? "Connected" : "Not connected"),
                             warn: pending, button: on ? "Disconnect" : "Connect",
                             note: pending ? "Codex skips these hooks until you approve them: run codex in a terminal and type /hooks." : nil) {
                        model.toggle(a)
                    }
                }
            } header: {
                Text("Agents")
            } footer: {
                Text("Claude app chat and Cowork have no hooks. Use Keep Awake For in the menu bar panel.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("General") {
                Picker("Release after idle", selection: $model.idleMinutes) {
                    ForEach([5, 15, 30, 60], id: \.self) { m in Text("\(m) min").tag(m) }
                }
                Toggle("Open at login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Lid-closed mode", isOn: Binding(get: { model.lidMode }, set: { model.setLidMode($0) }))
                        .disabled(model.lidBusy)
                    Text("Keeps agents working with the lid closed. Asks for your admin password.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup("How it protects your Mac", isExpanded: $showLidDetails) {
                    Text("Turns off below 20% battery, in Low Power Mode, or when the Mac is hot. Sleep comes back as soon as no agent is working. A closed laptop cools poorly: don't run long tasks in a bag.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let msg = model.message {
                Section {
                    Text(msg).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 540)
        .onAppear { model.refresh() }
    }
}

struct AgentRow: View {
    let name: String
    let status: String
    var warn = false
    let button: String
    var note: String?
    let action: () -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Text(status).foregroundStyle(warn ? Color.orange : Color.secondary)
                Button(button, action: action).controlSize(.small)
            }
        } label: {
            Text(name)
            if let note { Text(note) }
        }
    }
}

struct NoDozeApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(model)
        } label: {
            Image(nsImage: model.locks.isEmpty ? MenuIcon.idle : MenuIcon.awake)
        }
        .menuBarExtraStyle(.window)

        Window("NoDoze Settings", id: "settings") {
            SettingsView().environmentObject(model)
        }
        .windowResizability(.contentSize)
    }
}

// MARK: - Entry point and self-test

@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--self-test") { exit(SelfTest.run()) }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            MainActor.assumeIsolated { SelfTest.snapshot(to: CommandLine.arguments[i + 1]) }
            exit(0)
        }
        NoDozeApp.main()
    }
}

enum SelfTest {
    /// Dev aid: renders the panel (or, for a path containing "settings", the Settings window) offscreen to a PNG so the layout can be checked without clicking the menu bar.
    @MainActor static func snapshot(to path: String) {
        _ = NSApplication.shared
        if path.contains("menu") {  // both menu bar glyphs at 1x and 4x, on light and dark strips
            let out = NSImage(size: NSSize(width: 260, height: 160), flipped: true) { _ in
                for (row, bg, fg) in [(0, NSColor.white, NSColor.black), (1, NSColor(white: 0.15, alpha: 1), NSColor.white)] {
                    bg.setFill(); NSRect(x: 0, y: row * 80, width: 260, height: 80).fill()
                    for (i, icon) in [MenuIcon.idle, MenuIcon.awake].enumerated() {
                        let tinted = NSImage(size: icon.size, flipped: false) { r in
                            icon.draw(in: r); fg.set(); r.fill(using: .sourceAtop); return true
                        }
                        tinted.draw(in: NSRect(x: 10 + i * 130, y: row * 80 + 31, width: 18, height: 18))
                        tinted.draw(in: NSRect(x: 44 + i * 130, y: row * 80 + 4, width: 72, height: 72))
                    }
                }
                return true
            }
            let rep = NSBitmapImageRep(data: out.tiffRepresentation!)!
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            return
        }
        let dark = path.contains("dark")
        let root = path.contains("settings") ? AnyView(SettingsView()) : AnyView(PanelView())
        let view = NSHostingView(rootView: root.environmentObject(Model())
            .background(Color(nsColor: .windowBackgroundColor)))
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.frame.size = view.fittingSize
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        window.backgroundColor = .windowBackgroundColor
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func run() -> Int32 {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nodoze-selftest-\(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); failures += 1 } }
        func json(_ url: URL) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
        }
        func agent(_ id: String, _ file: String) -> Agent {
            var a = Agent.all.first { $0.id == id }!
            a.file = dir.appendingPathComponent(file)
            return a
        }

        // Codex-style file with someone else's hooks and settings.
        let codex = agent("codex", "codex.json")
        let original = #"{"other":true,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"theirs"}]}]}}"#
        try! original.write(to: codex.file, atomically: true, encoding: .utf8)
        try! HookFile.connect(codex)
        try! HookFile.connect(codex)  // twice: must not duplicate
        var root = json(codex.file)
        var hooks = root["hooks"] as! [String: Any]
        check(root["other"] as? Bool == true, "kept unrelated settings")
        check((hooks["Stop"] as! [Any]).count == 2, "kept their Stop hook and added ours once")
        check((hooks["PreToolUse"] as! [Any]).count == 1, "added PreToolUse once")
        check(HookFile.isConnected(codex), "reports connected")
        check(FileManager.default.fileExists(atPath: codex.file.path + ".nodoze-backup"), "wrote a backup")
        // Codex approval: every NoDoze handler needs a trust entry that isn't turned off.
        let keys = CodexTrust.ourKeys(codex.file)
        check(keys.count == 5 && keys.contains("\(codex.file.path):user_prompt_submit:0:0")
              && keys.contains("\(codex.file.path):stop:1:0"), "codex trust keys: \(keys.sorted())")
        let trusted = keys.map { "[hooks.state.\"\($0)\"]\ntrusted_hash = \"sha256:x\"\n" }.joined(separator: "\n")
        check(!CodexTrust.needsApproval(hooksFile: codex.file, config: trusted), "all approved")
        check(CodexTrust.needsApproval(hooksFile: codex.file, config: trusted.replacingOccurrences(of: ":stop:1:0", with: ":stop:9:0")),
              "one missing needs approval")
        check(CodexTrust.needsApproval(hooksFile: codex.file, config: trusted + "enabled = false\n"),
              "a turned-off approval needs approval")
        try! HookFile.disconnect(codex)
        root = json(codex.file); hooks = root["hooks"] as! [String: Any]
        check(Set(hooks.keys) == ["Stop"] && (hooks["Stop"] as! [Any]).count == 1, "disconnect removes only ours")
        check(!HookFile.isConnected(codex), "reports disconnected")

        // Cursor format, file missing at first.
        let cursor = agent("cursor", "sub/cursor.json")
        try! HookFile.connect(cursor)
        root = json(cursor.file); hooks = root["hooks"] as! [String: Any]
        check(root["version"] as? Int == 1, "cursor version set")
        check(((hooks["stop"] as! [Any])[0] as! [String: Any])["command"] as? String == HookFile.command("stop", "cursor"),
              "cursor stop command")

        // agy: a named hook next to the user's own, flat handler lists, no "hooks" wrapper.
        let agy = agent("agy", "agy.json")
        try! #"{"theirs":{"Stop":[{"command":"x"}]}}"#.write(to: agy.file, atomically: true, encoding: .utf8)
        try! HookFile.connect(agy)
        try! HookFile.connect(agy)
        root = json(agy.file)
        let ours = root["nodoze"] as? [String: Any] ?? [:]
        check(root["theirs"] != nil && root["hooks"] == nil, "agy kept their hook, no hooks wrapper")
        check(Set(ours.keys) == ["PreInvocation", "Stop"], "agy events")
        check((ours["Stop"] as? [[String: Any]])?.first?["command"] as? String == HookFile.command("stop", "agy"),
              "agy stop command")
        try! HookFile.disconnect(agy)
        root = json(agy.file)
        check(Set(root.keys) == ["theirs"] && !HookFile.isConnected(agy), "agy disconnect removes only ours")

        // Files we can't parse are refused and left byte-for-byte unchanged.
        let jsonc = "{\n  // a comment\n  \"theme\": \"dark\"\n}\n"
        try! jsonc.write(to: agy.file, atomically: true, encoding: .utf8)
        check((try? HookFile.connect(agy)) == nil, "refused JSON with comments")
        check((try? String(contentsOf: agy.file, encoding: .utf8)) == jsonc, "left unparseable file untouched")
        try! #"{"hooks":[1,2]}"#.write(to: codex.file, atomically: true, encoding: .utf8)
        check((try? HookFile.connect(codex)) == nil, "refused odd hooks shape")

        // Lid-closed mode: the sudoers rule allows exactly two pmset commands, and odd usernames are refused.
        check(LidMode.sudoersLine("dhruv") == "dhruv ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1",
              "sudoers line")
        check(LidMode.sudoersLine("a b") == nil && LidMode.sudoersLine("x'; rm -rf /") == nil && LidMode.sudoersLine("") == nil,
              "refused unsafe usernames")
        check(LidMode.script(on: true, user: "dhruv")?.contains("visudo -cf") == true, "install checks with visudo")

        // A Claude Code plugin copy is stale when any file that matters differs or is missing.
        let inst = dir.appendingPathComponent("inst"), bund = dir.appendingPathComponent("bund")
        for d in [inst, bund] {
            try! FileManager.default.createDirectory(at: d.appendingPathComponent("skills/nodoze"), withIntermediateDirectories: true)
            try! "v1".write(to: d.appendingPathComponent("skills/nodoze/nodoze.sh"), atomically: true, encoding: .utf8)
        }
        check(!ClaudeCLI.isStale(installed: inst, bundled: bund), "same plugin copy is current")
        try! "v2".write(to: bund.appendingPathComponent("skills/nodoze/nodoze.sh"), atomically: true, encoding: .utf8)
        check(ClaudeCLI.isStale(installed: inst, bundled: bund), "changed script makes it stale")

        // Locks that would look the same get numbers; distinct folders don't.
        let n = Lock.numbered([Lock(agent: "claude", session: "a", elapsed: "", folder: "x"),
                               Lock(agent: "claude", session: "b", elapsed: "", folder: "y"),
                               Lock(agent: "claude", session: "c", elapsed: "", folder: "x"),
                               Lock(agent: "codex", session: "d", elapsed: "")]).map(\.detail)
        check(n == ["x #1", "y", "x #2", ""], "lock details")

        // Lock times read as durations, not clocks.
        check(Lock.pretty("00:07") == "< 1 min" && Lock.pretty("12:30") == "12 min", "minutes")
        check(Lock.pretty("01:05:00") == "1 hr 5 min" && Lock.pretty("1-02:00:00") == "26 hr", "hours and days")

        print(failures == 0 ? "PASS: app self-test" : "\(failures) failure(s)")
        return failures == 0 ? 0 : 1
    }
}
