// NoDoze menu bar app: shows what's keeping the Mac awake, offers timed holds,
// and connects coding agents' hooks to ~/.nodoze/nodoze.sh. Needs no root.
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

    static func uninstall(_ claude: URL) -> String {
        let r = run(claude, ["plugin", "uninstall", "nodoze@nodoze-local"])
        _ = run(claude, ["plugin", "marketplace", "remove", "nodoze-local"])
        return r.ok ? "Removed the Claude Code plugin." : "Uninstall failed: \(r.output.suffix(200))"
    }
}

// MARK: - Model

struct Lock: Identifiable {
    let agent, session, elapsed: String
    var id: String { agent + "." + session }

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
}

@MainActor
final class Model: ObservableObject {
    @Published var locks: [Lock] = []
    @Published var connected: [String: Bool] = [:]
    @Published var claudePluginInstalled = false
    @Published var message: String?
    @Published var idleMinutes: Int {
        didSet { try? String(idleMinutes * 60).write(to: idleFile, atomically: true, encoding: .utf8) }
    }
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled

    private var timer: Timer?

    init() {
        installScript()
        let secs = Int((try? String(contentsOf: idleFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 900
        idleMinutes = max(1, secs / 60)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        locks = nodoze(["status"]).split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count == 4 ? Lock(agent: f[0], session: f[1], elapsed: f[3]) : nil
        }
        for a in Agent.all { connected[a.id] = HookFile.isConnected(a) }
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

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "Couldn't change Open at Login: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Menu bar glyph (the app logo as a one-color template; steam = keeping awake)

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

            let cup = NSBezierPath()
            cup.move(to: NSPoint(x: 5, y: 14))
            cup.line(to: NSPoint(x: 27, y: 14))
            cup.line(to: NSPoint(x: 27, y: 19))
            cup.curve(to: NSPoint(x: 16, y: 30), controlPoint1: NSPoint(x: 27, y: 26), controlPoint2: NSPoint(x: 23, y: 30))
            cup.curve(to: NSPoint(x: 5, y: 19), controlPoint1: NSPoint(x: 9, y: 30), controlPoint2: NSPoint(x: 5, y: 26))
            cup.close()
            cup.fill()

            NSBezierPath(ovalIn: NSRect(x: 1.5, y: 31, width: 29, height: 4)).fill()  // saucer

            func stroke(_ path: NSBezierPath) {
                path.lineWidth = 2.6
                path.lineCapStyle = .round
                path.stroke()
            }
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

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.medium))
            .tracking(1)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }
}

struct PanelView: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            locksSection
            keepAwakeSection
            agentsSection
            settingsSection
            footer
        }
        .frame(width: 340)
        .onAppear { model.refresh() }
    }

    private var awake: Bool { !model.locks.isEmpty }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .saturation(awake ? 1 : 0)
                .opacity(awake ? 1 : 0.6)
            VStack(alignment: .leading, spacing: 4) {
                Text(awake ? "Mac is staying awake" : "Mac sleeps normally").font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    private var subtitle: String {
        let n = model.locks.count
        return awake ? "\(n) lock\(n == 1 ? "" : "s") held · released after \(model.idleMinutes) min idle"
                     : "NoDoze takes a lock when an agent starts working"
    }

    @ViewBuilder private var locksSection: some View {
        if awake {
            SectionLabel(text: "Keeping awake for")
            ForEach(model.locks) { lock in
                HStack {
                    Text(lock.title)
                    Spacer()
                    Text(lock.elapsed).monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
    }

    private static let holdChoices: [(String, Int)] =
        [("30 minutes", 30), ("1 hour", 60), ("2 hours", 120), ("4 hours", 240), ("8 hours", 480)]

    @ViewBuilder private var keepAwakeSection: some View {
        SectionLabel(text: "Keep awake")
        HStack(spacing: 8) {
            Menu("Keep Awake For…") {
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
        .padding(.vertical, 4)
    }

    @ViewBuilder private var agentsSection: some View {
        SectionLabel(text: "Agents")
        AgentRow(name: "Claude Code",
                 caption: model.claudePluginInstalled ? "Installed · terminal and Claude app Code tab"
                                                      : "Terminal and Claude app Code tab",
                 on: model.claudePluginInstalled,
                 buttonTitle: model.claudeBusy ? "Working…" : (model.claudePluginInstalled ? "Uninstall" : "Install")) {
            model.setClaudePlugin(installed: !model.claudePluginInstalled)
        }
        .disabled(model.claudeBusy)
        ForEach(Agent.all) { a in
            let on = model.connected[a.id] == true
            AgentRow(name: a.name, caption: on ? "Connected" : "Not connected", on: on,
                     buttonTitle: on ? "Disconnect" : "Connect") { model.toggle(a) }
        }
        AgentRow(name: "Claude app chat & Cowork", caption: "No hooks to connect · use Keep Awake For…",
                 on: false, buttonTitle: nil) {}
    }

    @ViewBuilder private var settingsSection: some View {
        SectionLabel(text: "Settings")
        Picker("Release after idle", selection: $model.idleMinutes) {
            ForEach([5, 15, 30, 60], id: \.self) { m in Text("\(m) min").tag(m) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        Toggle("Open at Login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
    }

    @ViewBuilder private var footer: some View {
        if let msg = model.message {
            Text(msg)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.top, 8)
        }
        Divider().padding(.top, 12)
        HStack {
            Text("Lid closed? Use clamshell mode: power + external display.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct AgentRow: View {
    let name: String
    let caption: String
    let on: Bool
    let buttonTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(on ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let buttonTitle {
                Button(buttonTitle, action: action).controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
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
    /// Dev aid: renders the panel offscreen to a PNG so the layout can be checked without clicking the menu bar.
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
        let view = NSHostingView(rootView: PanelView().environmentObject(Model())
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

        print(failures == 0 ? "PASS: app self-test" : "\(failures) failure(s)")
        return failures == 0 ? 0 : 1
    }
}
