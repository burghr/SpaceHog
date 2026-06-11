// Renders AppIcon.icns: a treemap mosaic where the biggest tile is the hog.
// Run from the project root:  swift Assets/make-icon.swift
import AppKit

func hex(_ value: UInt32) -> NSColor {
    NSColor(
        calibratedRed: CGFloat((value >> 16) & 0xFF) / 255,
        green: CGFloat((value >> 8) & 0xFF) / 255,
        blue: CGFloat(value & 0xFF) / 255,
        alpha: 1
    )
}

// All geometry is in 1024-point canvas coordinates, scaled per output size.
func draw1024() {
    // Background: macOS rounded-rect icon shape, dark gradient.
    let plate = NSBezierPath(
        roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
        xRadius: 185, yRadius: 185
    )
    NSGradient(starting: hex(0x2A2A38), ending: hex(0x16161E))!.draw(in: plate, angle: -90)

    func tile(_ rect: NSRect, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18).fill()
    }

    // Treemap tiles: one fat pink "hog" tile plus a column of smaller files.
    let pink = NSRect(x: 156, y: 156, width: 427, height: 712)
    tile(pink, hex(0xF2A0AE))
    tile(NSRect(x: 597, y: 588, width: 271, height: 280), hex(0x2AA9A0))
    tile(NSRect(x: 597, y: 404, width: 271, height: 170), hex(0x3B7DD8))
    tile(NSRect(x: 597, y: 270, width: 271, height: 120), hex(0xE08A3C))
    tile(NSRect(x: 597, y: 156, width: 271, height: 100), hex(0x8762C9))

    // Pig face on the big tile: two eyes and a snout with nostrils.
    let eye = hex(0x4A2230)
    eye.setFill()
    NSBezierPath(ovalIn: NSRect(x: 251.5, y: 612, width: 56, height: 56)).fill()
    NSBezierPath(ovalIn: NSRect(x: 431.5, y: 612, width: 56, height: 56)).fill()

    hex(0xD96F85).setFill()
    NSBezierPath(ovalIn: NSRect(x: 249.5, y: 427, width: 240, height: 170)).fill()
    eye.setFill()
    NSBezierPath(roundedRect: NSRect(x: 294.5, y: 467, width: 40, height: 90), xRadius: 20, yRadius: 20).fill()
    NSBezierPath(roundedRect: NSRect(x: 404.5, y: 467, width: 40, height: 90), xRadius: 20, yRadius: 20).fill()
}

func render(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    draw1024()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let assetsDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Assets")
let iconset = assetsDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let rep = render(pixels: points * scale)
    let suffix = scale == 2 ? "@2x" : ""
    let file = iconset.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
    try rep.representation(using: .png, properties: [:])!.write(to: file)
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", assetsDir.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote Assets/AppIcon.icns")
