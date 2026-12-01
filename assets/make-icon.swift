// Renders icon.svg to a transparent 1024px icon.png (AppKit skips SVG filters, so the tile
// shadow is added here). Run via ./assets/make-icon.sh, which also builds AppIcon.icns.
import AppKit

let a = CommandLine.arguments
guard a.count == 3, let svg = NSImage(contentsOf: URL(fileURLWithPath: a[1])) else {
    print("usage: make-icon.swift icon.svg icon.png"); exit(1)
}
let px = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let shadow = NSShadow()
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 28
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
shadow.set()
svg.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
