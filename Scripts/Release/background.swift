import AppKit

// Draw in Finder points. dmgbuild combines both scales into a Retina TIFF.
let canvas = NSRect(x: 0, y: 0, width: 640, height: 356)
let directory = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
for scale in 1...2 {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 640 * scale, pixelsHigh: 356 * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    bitmap.size = canvas.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGradient(colors: [
        NSColor(srgbRed: 0.88, green: 0.96, blue: 1, alpha: 1),
        .white, NSColor(srgbRed: 0.92, green: 0.92, blue: 1, alpha: 1)
    ])!.draw(in: canvas, angle: -32)

    // Three overlapping curves echo the wing in the app icon.
    for (index, color) in [NSColor.systemCyan, .systemBlue, .systemIndigo].enumerated() {
        let shift = CGFloat(index) * 18
        let ribbon = NSBezierPath()
        ribbon.move(to: NSPoint(x: 0, y: 92 - shift))
        ribbon.curve(to: NSPoint(x: 640, y: 14 + shift),
                     controlPoint1: NSPoint(x: 200, y: -70 + shift),
                     controlPoint2: NSPoint(x: 475, y: 70 - shift))
        ribbon.line(to: NSPoint(x: 640, y: 0))
        ribbon.line(to: .zero)
        color.withAlphaComponent(0.10).setFill()
        ribbon.fill()
    }

    for (text, y, font) in [
        ("Bitwing", 300.0, NSFont.systemFont(ofSize: 28, weight: .bold)),
        ("Drag Bitwing to Applications", 72.0, NSFont.systemFont(ofSize: 16, weight: .medium))
    ] {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor(srgbRed: 0.12, green: 0.18, blue: 0.29, alpha: 1)
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (canvas.width - size.width) / 2, y: y - size.height / 2),
                  withAttributes: attributes)
    }
    let arrow = NSBezierPath()
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 6
    arrow.move(to: NSPoint(x: 284, y: 194))
    arrow.line(to: NSPoint(x: 356, y: 194))
    arrow.move(to: NSPoint(x: 337, y: 213))
    arrow.line(to: NSPoint(x: 356, y: 194))
    arrow.line(to: NSPoint(x: 337, y: 175))
    NSColor(srgbRed: 0.15, green: 0.46, blue: 0.97, alpha: 1).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let path = directory.appending(path: scale == 1 ? "background.png" : "background@2x.png")
    try bitmap.representation(using: .png, properties: [:])!.write(to: path)
}
