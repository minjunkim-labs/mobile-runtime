// Regenerates packaging/Runstir.icns: swirl (stir) + play triangle (run) on an ink rounded square.
// Usage (macOS, no downloads): swift packaging/make-icon.swift packaging/Runstir.icns
// The output is regenerable, not byte-reproducible across macOS versions; commit the result.
import AppKit

// Mirrors the light values of RunstirPalette.accent and onAccent (Sources/RunstirDesign/DesignTokens.swift).
let accent = NSColor(srgbRed: 0x1F / 255, green: 0x23 / 255, blue: 0x28 / 255, alpha: 1)
let onAccent = NSColor.white
// onAccent at 50% over accent, written as an opaque color.
let swirlColor = NSColor(srgbRed: 0x8F / 255, green: 0x91 / 255, blue: 0x94 / 255, alpha: 1)
// onAccent at 25% over accent, opaque: the edge that keeps the square's shape visible on a dark background.
let edgeColor = NSColor(srgbRed: 0x57 / 255, green: 0x5A / 255, blue: 0x5E / 255, alpha: 1)

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    // Draw on a 1024-point canvas; the square keeps the macOS icon grid margin (100 of 1024 per side).
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    context.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                           cornerWidth: 185, cornerHeight: 185, transform: nil))
    context.setFillColor(accent.cgColor)
    context.fillPath()

    // Edge: a 12-point line just inside the square, so the outer shape does not grow.
    context.addPath(CGPath(roundedRect: CGRect(x: 106, y: 106, width: 812, height: 812),
                           cornerWidth: 179, cornerHeight: 179, transform: nil))
    context.setStrokeColor(edgeColor.cgColor)
    context.setLineWidth(12)
    context.strokePath()

    // Swirl: an Archimedean spiral, 1.25 turns from radius 170 to 330 around the centre.
    let swirl = CGMutablePath()
    let turns = 2.5 * Double.pi
    for step in 0...200 {
        let angle = turns * Double(step) / 200
        let radius = 170 + 160 * angle / turns
        let point = CGPoint(x: 512 + radius * cos(angle + .pi / 2), y: 512 + radius * sin(angle + .pi / 2))
        if step == 0 { swirl.move(to: point) } else { swirl.addLine(to: point) }
    }
    context.addPath(swirl)
    context.setStrokeColor(swirlColor.cgColor)
    context.setLineWidth(64)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()

    // Play triangle, optically centred.
    let play = CGMutablePath()
    play.addLines(between: [CGPoint(x: 455, y: 405), CGPoint(x: 455, y: 619), CGPoint(x: 640, y: 512)])
    play.closeSubpath()
    context.addPath(play)
    context.setFillColor(onAccent.cgColor)
    context.fillPath()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2, CommandLine.arguments[1].hasSuffix(".icns") else {
    FileHandle.standardError.write(Data("Usage: swift packaging/make-icon.swift <output.icns>\n".utf8))
    exit(64)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString).appendingPathComponent("Runstir.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset.deletingLastPathComponent()) }
for size in [16, 32, 128, 256, 512] {
    try png(pixels: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(pixels: size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
