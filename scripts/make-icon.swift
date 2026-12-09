// Draws the app icon (a pilcrow on a note-yellow squircle) from paths and writes
// App/AppIcon.icns. Run: swift scripts/make-icon.swift
//
// Drawn by hand rather than from the `paragraphsign` SF Symbol: SF Symbols may be used in
// an app's UI (the menu bar icon) but not in app icons.
import AppKit

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(size) / 1024
    ctx.scaleBy(x: s, y: s)
    // Flip to top-left coordinates for readability.
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)

    // Squircle on the macOS icon grid (824 pt content, 100 pt margin), with a soft shadow.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 28, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor(red: 0.98, green: 0.80, blue: 0.22, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(red: 1.00, green: 0.88, blue: 0.40, alpha: 1).cgColor,
        NSColor(red: 0.97, green: 0.74, blue: 0.10, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    // Faint ruled lines, like a note page.
    ctx.setStrokeColor(NSColor(red: 0.80, green: 0.55, blue: 0.05, alpha: 0.18).cgColor)
    ctx.setLineWidth(6)
    for y in stride(from: 300, through: 840, by: 90) {
        ctx.move(to: CGPoint(x: 100, y: CGFloat(y)))
        ctx.addLine(to: CGPoint(x: 924, y: CGFloat(y)))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // The pilcrow: a bowl, a top bar and two stems.
    ctx.setFillColor(NSColor(red: 0.20, green: 0.15, blue: 0.08, alpha: 1).cgColor)
    let top: CGFloat = 250, bottom: CGFloat = 790, bar: CGFloat = 62
    ctx.fillEllipse(in: CGRect(x: 300, y: top, width: 300, height: 320))      // bowl
    ctx.fill(CGRect(x: 450, y: top, width: 290, height: bar))                 // top bar
    ctx.fill(CGRect(x: 538, y: top, width: 62, height: bottom - top))         // left stem
    ctx.fill(CGRect(x: 678, y: top, width: 62, height: bottom - top))         // right stem

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(size: base).write(to: iconset.appending(path: "icon_\(base)x\(base).png"))
    try render(size: base * 2).write(to: iconset.appending(path: "icon_\(base)x\(base)@2x.png"))
}
let out = URL(fileURLWithPath: "App/AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try task.run()
task.waitUntilExit()
try render(size: 1024).write(to: URL(fileURLWithPath: "docs/icon.png"))
print(task.terminationStatus == 0 ? "wrote \(out.path) and docs/icon.png" : "iconutil failed")
