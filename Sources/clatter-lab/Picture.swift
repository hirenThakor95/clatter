import AppKit
import ClatterKit

/// One row per switch: a letter pressed and let go, then the space bar. Waveform above, spectrogram
/// below (80 Hz to 18 kHz going up, 70 dB from white to black).
func drawPicture(to url: URL) throws {
    let cell = CGSize(width: 620, height: 250), profiles = SwitchProfile.all
    let size = CGSize(width: cell.width * 2, height: cell.height * CGFloat(profiles.count))
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor.black.setFill()
    CGRect(origin: .zero, size: size).fill()

    for (row, profile) in profiles.enumerated() {
        let bank = SoundBank(profile)
        for (column, shape) in [KeyShape.regular(zone: 0), .space].enumerated() {
            // Let go 110 ms after the press.
            let gap = Int(0.11 * Synth.sampleRate)
            var mono = [Double](repeating: 0, count: Int(0.24 * Synth.sampleRate))
            for (phase, start) in [(KeyStroke.Phase.press, 0), (.release, gap)] {
                let sound = bank.sounds[.init(shape: shape, phase: phase)]![0]
                for i in 0..<min(sound.count, mono.count - start) { mono[start + i] += Double(sound.frames[2 * i]) }
            }
            let origin = CGPoint(x: CGFloat(column) * cell.width, y: size.height - CGFloat(row + 1) * cell.height)
            draw(mono, title: "\(profile.name), \(shape == .space ? "space" : "letter")",
                 in: CGRect(origin: origin, size: cell).insetBy(dx: 6, dy: 6))
        }
    }
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
}

private func draw(_ mono: [Double], title: String, in area: CGRect) {
    let wave = CGRect(x: area.minX, y: area.maxY - 80, width: area.width, height: 80)
    let path = NSBezierPath()
    path.lineWidth = 0.7
    for (i, value) in mono.enumerated() {
        let point = CGPoint(x: wave.minX + wave.width * CGFloat(i) / CGFloat(mono.count), y: wave.midY + CGFloat(value) * 40)
        i == 0 ? path.move(to: point) : path.line(to: point)
    }
    NSColor.systemGreen.setStroke()
    path.stroke()

    // Short windows show when things happen; the Hann window keeps loud parts from smearing.
    let window = 256, hop = 48, rows = 75, low = 80.0, high = 18_000.0
    let columns = (mono.count - window) / hop
    let shape = (0..<window).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(window)) }
    let field = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height - 84)
    for x in 0..<columns {
        let slice = (0..<window).flatMap { i in [mono[x * hop + i] * shape[i], mono[x * hop + i] * shape[i]] }
        let spectrum = Spectrum(slice)
        for y in 0..<rows {
            let from = low * pow(high / low, Double(y) / Double(rows)), to = low * pow(high / low, Double(y + 1) / Double(rows))
            let bin = Synth.sampleRate / 16_384
            let bins = Int(from / bin)...max(Int(from / bin), Int(to / bin))
            let energy = bins.reduce(0) { $0 + spectrum.energy[$1] } / Double(bins.count)
            let level = max(0, min(1, (10 * log10(energy + 1e-20) + 92) / 70))
            NSColor(hue: 0.75 - 0.62 * level, saturation: 1 - 0.7 * pow(level, 4), brightness: pow(level, 0.8), alpha: 1).setFill()
            CGRect(x: field.minX + field.width * CGFloat(x) / CGFloat(columns), y: field.minY + field.height * CGFloat(y) / CGFloat(rows),
                   width: field.width / CGFloat(columns) + 1, height: field.height / CGFloat(rows) + 1).fill()
        }
    }
    let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white]
    title.draw(at: CGPoint(x: area.maxX - 190, y: area.maxY - 18), withAttributes: style)
    let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.white]
    for mark in [250.0, 1000, 4000, 10_000] {
        let y = field.minY + field.height * CGFloat(log(mark / low) / log(high / low))
        NSColor(white: 1, alpha: 0.25).setFill()
        CGRect(x: field.minX, y: y, width: field.width, height: 0.5).fill()
        "\(Int(mark)) Hz".draw(at: CGPoint(x: field.maxX - 48, y: y), withAttributes: small)
    }
}
