// Mockups of the two menu bar options from design-plans/2026-12-07-menu-bar-ui.md, plus the shared
// Settings window. Rendered offscreen with real AppKit/SwiftUI controls. Usage: mock <out.png> [dark]
import AppKit
import SwiftUI

let icon = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../assets/icon.png")) ?? NSImage()
struct Lock { let name, folder, time: String; var id: String { name + folder } }
let locks = [Lock(name: "Claude Code", folder: "nodoze", time: "12 min"),
             Lock(name: "Claude Code", folder: "api-server", time: "3 min"),
             Lock(name: "agy", folder: "nodoze", time: "1 min")]

// MARK: Option A: native menu (drawn to match an NSMenu)

struct MenuRow: View {
    var text: String; var detail: String? = nil; var disabled = false; var bold = false
    var submenu = false; var indent: CGFloat = 0; var highlighted = false
    var body: some View {
        HStack(spacing: 6) {
            Text(text).fontWeight(bold ? .semibold : .regular)
                .foregroundStyle(highlighted ? Color.white : (disabled && !bold ? Color.secondary : Color.primary))
            Spacer(minLength: 24)
            if let detail { Text(detail).foregroundStyle(highlighted ? Color.white.opacity(0.8) : Color.secondary) }
            if submenu { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(highlighted ? Color.white : Color.secondary) }
        }
        .font(.system(size: 13))
        .padding(.leading, 14 + indent).padding(.trailing, 12).frame(height: 22)
        .background(highlighted ? RoundedRectangle(cornerRadius: 4).fill(Color.accentColor).padding(.horizontal, 5) : nil)
    }
}
struct MenuSep: View { var body: some View { Divider().padding(.horizontal, 14).padding(.vertical, 5) } }

struct MenuMock: View {
    var awake: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuRow(text: awake ? "Mac is staying awake" : "Mac sleeps normally", disabled: true, bold: true)
            if awake {
                ForEach(locks, id: \.id) { l in
                    MenuRow(text: "\(l.name) · \(l.folder)", detail: l.time, disabled: true, indent: 10)
                }
                MenuRow(text: "Released after 5 min with no activity", disabled: true, indent: 10)
                    .font(.system(size: 11))
            }
            MenuSep()
            MenuRow(text: "Keep Awake For", submenu: true, highlighted: awake)
            MenuRow(text: "Let Mac Sleep Now", disabled: !awake)
            MenuSep()
            MenuRow(text: "Settings…", detail: "⌘,")
            MenuRow(text: "Quit NoDoze", detail: "⌘Q")
        }
        .padding(.vertical, 5)
        .frame(width: 290)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
    }
}

struct SubmenuMock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(["30 Minutes", "1 Hour", "2 Hours", "4 Hours", "8 Hours"], id: \.self) { MenuRow(text: $0) }
        }
        .padding(.vertical, 5).frame(width: 140)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
    }
}

// MARK: Option B: trimmed panel (today's look, setup moved out)

struct PanelMock: View {
    var awake: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: icon).resizable().frame(width: 40, height: 40)
                    .saturation(awake ? 1 : 0).opacity(awake ? 1 : 0.6)
                VStack(alignment: .leading, spacing: 3) {
                    Text(awake ? "Mac is staying awake" : "Mac sleeps normally").font(.headline)
                    Text(awake ? "Released after 5 min with no activity" : "No agent is working")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(16)
            Divider()
            if awake {
                ForEach(locks, id: \.id) { l in
                    HStack {
                        Text(l.name)
                        Text(l.folder).foregroundStyle(.secondary)
                        Spacer()
                        Text(l.time).monospacedDigit().foregroundStyle(.secondary)
                    }.padding(.horizontal, 16).padding(.vertical, 4)
                }.padding(.top, 8)
            }
            HStack(spacing: 8) {
                Menu("Keep Awake For") { Button("1 Hour") {} }.fixedSize()
                Spacer()
                Button("Let Mac Sleep Now") {}.disabled(!awake)
            }.padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            HStack {
                Button("Settings…") {}
                Spacer()
                Button("Quit") {}
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
    }
}

// MARK: Shared Settings window

struct AgentLine: View {
    let name, status: String; let warn: Bool; let button: String; var note: String? = nil
    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Text(status).foregroundStyle(warn ? Color.orange : Color.secondary)
                Button(button) {}.controlSize(.small)
            }
        } label: {
            Text(name)
            if let note { Text(note) }
        }
    }
}

struct SettingsMock: View {
    @State var open = true
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12, height: 12) } }
                Spacer()
                Text("NoDoze Settings").font(.system(size: 13, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 52, height: 1)
            }.padding(.horizontal, 14).frame(height: 38)
            Form {
                Section {
                    AgentLine(name: "Claude Code", status: "Installed", warn: false, button: "Uninstall")
                    AgentLine(name: "Codex", status: "Needs approval", warn: true, button: "Disconnect", note: "Run codex in a terminal and type /hooks to approve.")
                    AgentLine(name: "agy", status: "Connected", warn: false, button: "Disconnect")
                    AgentLine(name: "Cursor", status: "Not connected", warn: false, button: "Connect")
                } header: { Text("Agents") } footer: {
                    Text("Claude app chat and Cowork have no hooks. Use Keep Awake For in the menu.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("General") {
                    Picker("Release after idle", selection: .constant(5)) {
                        ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    Toggle("Open at login", isOn: .constant(false))
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Lid-closed mode", isOn: .constant(false))
                        Text("Keeps agents working with the lid closed. Asks for your admin password.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    DisclosureGroup("How it protects your Mac", isExpanded: $open) {
                        Text("Turns off below 20% battery, in Low Power Mode, or when the Mac is hot. Sleep comes back as soon as no agent is working. A closed laptop cools poorly: don't run long tasks in a bag.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 548)
        }
        .frame(width: 480)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }
}

// MARK: Board

struct Caption: View {
    let title, sub: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 17, weight: .bold))
            Text(sub).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Board: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("NoDoze menu bar: two options").font(.system(size: 22, weight: .bold))
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 14) {
                    Caption(title: "Option A — Native menu (recommended)",
                            sub: "Follows Apple's guidance for menu bar extras. Awake, with the Keep Awake For submenu open.")
                    HStack(alignment: .top, spacing: -6) {
                        MenuMock(awake: true)
                        SubmenuMock().padding(.top, 109)
                    }
                    Text("Idle").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 6)
                    MenuMock(awake: false)
                }.frame(width: 450, alignment: .leading)
                VStack(alignment: .leading, spacing: 14) {
                    Caption(title: "Option B — Trimmed panel",
                            sub: "Today's look, with setup moved to Settings. Times update live while open.")
                    PanelMock(awake: true)
                    Text("Idle").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 6)
                    PanelMock(awake: false)
                }.frame(width: 360, alignment: .leading)
                VStack(alignment: .leading, spacing: 14) {
                    Caption(title: "Settings window — shared by both",
                            sub: "Opened from Settings… in either option. Everything you set once lives here.")
                    SettingsMock()
                }.frame(width: 500, alignment: .leading)
            }
        }
        .padding(36)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

let args = CommandLine.arguments
let dark = args.count > 2 && args[2] == "dark"
_ = NSApplication.shared
NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
let view = NSHostingView(rootView: Board())
view.appearance = NSApp.appearance
view.frame = NSRect(origin: .zero, size: view.fittingSize)
let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView = view
window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
window.orderFrontRegardless()
RunLoop.main.run(until: Date().addingTimeInterval(0.8))
let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
view.cacheDisplay(in: view.bounds, to: rep)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
print("wrote \(args[1]) \(Int(view.bounds.width))x\(Int(view.bounds.height))")
