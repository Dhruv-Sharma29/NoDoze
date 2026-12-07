// Prototypes for a clearer awake/idle menu bar glyph (Phase 4 of 2026-12-07-menu-bar-ui.md).
// Renders each variant at real size on light and dark menu bars, next to system symbols for scale.
// Build: swiftc -O -o /tmp/glyphs glyph-prototype.swift && /tmp/glyphs out.png
import AppKit

struct Style {
    var name: String
    var outlineIdle = false        // idle cup drawn as an outline instead of filled
    var steamWidth: CGFloat = 2.6  // in 36-unit grid units (shown at half size)
    var steamBottom: CGFloat = 11
    var steamTops: [CGFloat] = [4, 1.5, 4]
}

let styles = [
    Style(name: "Today"),
    Style(name: "A  Bolder steam", steamWidth: 3.4, steamBottom: 12, steamTops: [2.5, 0.5, 2.5]),
    Style(name: "B  Outline when idle", outlineIdle: true),
    Style(name: "C  Outline when idle + bolder steam", outlineIdle: true, steamWidth: 3.4, steamBottom: 12, steamTops: [2.5, 0.5, 2.5]),
]

/// Same cup as MenuIcon in app/NoDoze.swift, parameterized.
func glyph(_ s: Style, awake: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        let t = NSAffineTransform(); t.scale(by: 0.5); t.concat()
        NSColor.black.set()
        func stroke(_ p: NSBezierPath, _ w: CGFloat = 2.6) { p.lineWidth = w; p.lineCapStyle = .round; p.lineJoinStyle = .round; p.stroke() }

        let outline = s.outlineIdle && !awake
        let inset: CGFloat = outline ? 1.3 : 0  // keep the stroked outline inside the filled cup's edge
        let cup = NSBezierPath()
        cup.move(to: NSPoint(x: 5 + inset, y: 14 + inset))
        cup.line(to: NSPoint(x: 27 - inset, y: 14 + inset))
        cup.line(to: NSPoint(x: 27 - inset, y: 19))
        cup.curve(to: NSPoint(x: 16, y: 30 - inset), controlPoint1: NSPoint(x: 27 - inset, y: 26), controlPoint2: NSPoint(x: 23, y: 30 - inset))
        cup.curve(to: NSPoint(x: 5 + inset, y: 19), controlPoint1: NSPoint(x: 9, y: 30 - inset), controlPoint2: NSPoint(x: 5 + inset, y: 26))
        cup.close()
        if outline { stroke(cup) } else { cup.fill() }

        NSBezierPath(ovalIn: NSRect(x: 1.5, y: 31, width: 29, height: 4)).fill()
        let handle = NSBezierPath()
        handle.move(to: NSPoint(x: 26.5, y: 16.5))
        handle.curve(to: NSPoint(x: 26, y: 26), controlPoint1: NSPoint(x: 33.5, y: 16), controlPoint2: NSPoint(x: 34, y: 26))
        stroke(handle)

        if awake {
            for (x, top) in zip([10.5, 16.0, 21.5], s.steamTops) {
                let p = NSBezierPath()
                p.move(to: NSPoint(x: x, y: s.steamBottom))
                p.curve(to: NSPoint(x: x, y: top), controlPoint1: NSPoint(x: x - 2.5, y: (s.steamBottom + top) / 2 + 1),
                        controlPoint2: NSPoint(x: x + 2.5, y: top + 3))
                stroke(p, s.steamWidth)
            }
        }
        return true
    }
    image.isTemplate = true
    return image
}

func tinted(_ img: NSImage, _ c: NSColor) -> NSImage {
    NSImage(size: img.size, flipped: false) { r in img.draw(in: r); c.set(); r.fill(using: .sourceAtop); return true }
}

func symbol(_ name: String) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
}

// One row per style: label, then a light and a dark menu bar, each with idle and awake cups next to system icons.
let scale: CGFloat = 2          // render at 2x, like a Retina menu bar
let rowH: CGFloat = 44, labelW: CGFloat = 250, barW: CGFloat = 230
let size = NSSize(width: labelW + barW * 2 + 30, height: rowH * CGFloat(styles.count) + 30)
let board = NSImage(size: size, flipped: true) { _ in
    NSColor(white: 0.93, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
    let head: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor(white: 0.45, alpha: 1)]
    ("Idle  ·  Awake  on a light menu bar" as NSString).draw(at: NSPoint(x: labelW + 10, y: 8), withAttributes: head)
    ("Idle  ·  Awake  on a dark menu bar" as NSString).draw(at: NSPoint(x: labelW + barW + 20, y: 8), withAttributes: head)
    for (i, s) in styles.enumerated() {
        let y = 26 + CGFloat(i) * rowH
        (s.name as NSString).draw(at: NSPoint(x: 12, y: y + 12),
                                  withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: i == 0 ? .regular : .semibold)])
        for (j, (bg, fg)) in [(NSColor(white: 0.97, alpha: 1), NSColor.black), (NSColor(white: 0.16, alpha: 1), NSColor.white)].enumerated() {
            let x = labelW + CGFloat(j) * (barW + 10)
            bg.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: barW, height: 38), xRadius: 6, yRadius: 6).fill()
            var cx = x + 16
            for img in [glyph(s, awake: false), glyph(s, awake: true)] + ["wifi", "battery.75percent", "switch.2"].compactMap(symbol) {
                let r = NSRect(x: cx, y: y + 19 - img.size.height / 2, width: img.size.width, height: img.size.height)
                tinted(img, fg).draw(in: r)
                cx += max(img.size.width, 18) + 18
            }
        }
    }
    return true
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
board.draw(in: NSRect(origin: .zero, size: size))
NSGraphicsContext.restoreGraphicsState()
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "glyphs.png"
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
