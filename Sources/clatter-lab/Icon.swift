import AppKit

/// Draws the app icon, a keycap with a sound wave on it, at every size macOS wants.
func drawIcon(to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = points * scale
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                          bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
            drawKeycap()
            let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
        }
    }
}

/// On a 1024-point canvas, origin at the bottom left. The tile follows Apple's macOS icon template.
private func drawKeycap() {
    func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    func shape(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius)
    }
    func fill(_ path: NSBezierPath, _ top: Int, _ bottom: Int) {
        NSGradient(starting: color(bottom), ending: color(top))!.draw(in: path, angle: 90)
    }

    fill(shape(100, 100, 824, 824, radius: 185), 0x3C7FE6, 0x1B3F96)

    // The cap: sloping sides, then the face you press, set back a little towards the top.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x06153B, 0.55)
    shadow.shadowOffset = CGSize(width: 0, height: -22 * NSGraphicsContext.current!.cgContext.ctm.a)
    shadow.shadowBlurRadius = 46 * NSGraphicsContext.current!.cgContext.ctm.a
    shadow.set()
    color(0xBFC4CE).setFill()
    let sides = shape(222, 206, 580, 592, radius: 104)
    sides.fill()
    NSGraphicsContext.restoreGraphicsState()
    fill(sides, 0xE4E7EC, 0xAEB4C0)
    fill(shape(286, 304, 452, 444, radius: 78), 0xFFFFFF, 0xF0F2F5)

    // The sound.
    for (index, height) in [92.0, 196, 286, 168, 74].enumerated() {
        fill(shape(364 + CGFloat(index) * 66, 526 - height / 2, 34, height, radius: 17), 0x3C7FE6, 0x1F55BE)
    }
}
