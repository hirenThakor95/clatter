import ClatterKit
import Foundation

/// Averages over every take of a kind of key.
struct Measurement {
    var peak = 0.0, loudness = 0.0, centroid = 0.0, bands = [0.0, 0, 0, 0], tone = 0.0, fade20 = 0.0, fade40 = 0.0
    var strongest = 0.0

    init(_ sounds: [Sound]) {
        let thirds = (0..<24).map { 80 * exp2(Double($0) / 3) }
        var thirdTotals = [Double](repeating: 0, count: thirds.count)
        let share = 1 / Double(sounds.count)
        for sound in sounds {
            let stereo = sound.stereo
            peak = max(peak, stereo.map(abs).max()!)
            loudness += 10 * log10(Loudness.energy(stereo)) * share

            let spectrum = Spectrum(stereo)
            let bin = spectrum.frequencies[1]
            let total = spectrum.energy.reduce(0, +)
            func part(_ low: Double, _ high: Double) -> Double {
                spectrum.energy[Int(low / bin)..<min(spectrum.energy.count, Int(high / bin))].reduce(0, +) / total
            }
            centroid += zip(spectrum.frequencies, spectrum.energy).reduce(0) { $0 + $1.0 * $1.1 } / total * share
            for (index, edges) in [(0.0, 250.0), (250, 1000), (1000, 4000), (4000, 22_050)].enumerated() {
                bands[index] += part(edges.0, edges.1) * 100 * share
            }
            for (index, third) in thirds.enumerated() { thirdTotals[index] += part(third / 1.122, third * 1.122) }
            // Most energy held by any 40 Hz sliver. High means it hums a note instead of knocking.
            tone += stride(from: 200.0, to: 12_000, by: 20).map { part($0, $0 + 40) }.max()! * 100 * share

            // Milliseconds from the loudest moment until it stays 20 and 40 dB below that.
            let step = Int(Synth.sampleRate / 1000)
            let envelope = stride(from: 0, to: stereo.count / 2 - step, by: step).map { start in
                (start..<start + step).reduce(0) { $0 + stereo[2 * $1] * stereo[2 * $1] }
            }
            let top = envelope.max()!, topIndex = envelope.firstIndex(of: top)!
            func fade(_ decibels: Double) -> Double {
                Double(envelope.lastIndex { $0 > top * pow(10, -decibels / 10) }! - topIndex + 1)
            }
            fade20 += fade(20) * share
            fade40 += fade(40) * share
        }
        peak = 20 * log10(peak)
        strongest = thirds[thirdTotals.indices.max { thirdTotals[$0] < thirdTotals[$1] }!]
    }
}

extension Sound {
    var stereo: [Double] { (0..<count * 2).map { Double(frames[$0]) } }
}

func measure() {
    func column(_ text: String, _ width: Int) -> String { text.padding(toLength: width, withPad: " ", startingAt: 0) }
    func row(_ cells: [String]) { print(zip(cells, [8, 12, 7, 7, 8, 10, 20, 6, 7, 6]).map(column).joined()) }
    func text(_ value: Double) -> String { String(format: "%.0f", value) }
    func tenth(_ value: Double) -> String { String(format: "%.1f", value) }

    row(["switch", "key", "peak", "loud", "centre", "strongest", "%<250 -1k -4k 4k+", "tone%", "-20dB", "-40dB"])
    for profile in SwitchProfile.all {
        let bank = SoundBank(profile)
        func sounds(_ phase: KeyStroke.Phase, _ matches: (KeyShape) -> Bool) -> [Sound] {
            bank.sounds.filter { $0.key.phase == phase && matches($0.key.shape) }.flatMap(\.value)
        }
        func isLetter(_ shape: KeyShape) -> Bool { shape != .wide && shape != .space }
        for (name, group) in [
            ("letter down", sounds(.press, isLetter)), ("letter up", sounds(.release, isLetter)),
            ("wide down", sounds(.press) { $0 == .wide }), ("space down", sounds(.press) { $0 == .space }),
        ] {
            let m = Measurement(group)
            row([profile.id, name, tenth(m.peak), tenth(m.loudness), text(m.centroid), text(m.strongest),
                 m.bands.map { String(format: "%3.0f", $0) }.joined(separator: " "), tenth(m.tone), text(m.fade20), text(m.fade40)])
        }
    }
}
