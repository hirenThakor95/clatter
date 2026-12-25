import ClatterKit
import ClatterMixer
import Foundation
import Testing

struct SoundBankTests {
    private static let banks = SwitchProfile.all.map(SoundBank.init)

    private func samples(_ sound: Sound) -> [Float] {
        Array(UnsafeBufferPointer(start: sound.frames, count: sound.count * 2))
    }

    @Test("Every key has several takes, both ways", arguments: banks)
    func isComplete(bank: SoundBank) {
        for key in UInt16(0)...127 {
            for phase in [KeyStroke.Phase.press, .release] {
                let takes = bank.sounds[.init(shape: KeySpot(key: key).shape, phase: phase)] ?? []
                #expect(takes.count == SoundBank.takes)
                #expect(Set(takes.map(samples)).count == takes.count)
            }
        }
    }

    @Test("Sounds start at once, stay in range and fade to nothing", arguments: banks)
    func shape(bank: SoundBank) {
        for (slot, takes) in bank.sounds {
            for take in takes {
                let samples = samples(take), sizes = samples.map(abs), peak = sizes.max()!
                #expect(samples.allSatisfy { $0.isFinite })
                #expect(peak > 0.05 && peak < 0.95, "\(slot)")

                // The mixer reads around the frame it's on, so these have to be silent.
                #expect(sizes.prefix(2).max()! == 0 && sizes.suffix(4).max()! == 0)

                let twoMilliseconds = Int(Synth.sampleRate * 0.002) * 2
                #expect(sizes.prefix(twoMilliseconds).max()! > peak / 20, "\(slot) starts late")
                #expect(sizes.suffix(twoMilliseconds).max()! < 0.001, "\(slot) stops short")
            }
        }
    }

    @Test("No letter is louder than another", arguments: banks)
    func loudness(bank: SoundBank) {
        for phase in [KeyStroke.Phase.press, .release] {
            let levels = bank.sounds.filter { $0.key.phase == phase && $0.key.shape != .wide && $0.key.shape != .space }
                .flatMap(\.value).map { 10 * log10(Loudness.energy(samples($0).map(Double.init))) }
            #expect(levels.max()! - levels.min()! < 0.2)
        }
    }

    @Test("A switch sounds the same every time the app starts")
    func isRepeatable() {
        let again = SoundBank(SwitchProfile.all[0])
        for (slot, takes) in Self.banks[0].sounds { #expect(takes.map(samples) == again.sounds[slot]!.map(samples)) }
    }

    @Test("The same key never plays the same take twice in a row, and comes from its own side")
    func hand() {
        var hand = Hand(), last: UnsafePointer<Float>?
        for _ in 0..<200 {
            let hit = hand.hit(for: KeyStroke(key: 0, phase: .press), from: Self.banks[0]) // A
            #expect(hit.frames != last)
            #expect(hit.left > hit.right)
            last = hit.frames
        }
        let hit = hand.hit(for: KeyStroke(key: 35, phase: .press), from: Self.banks[0]) // P
        #expect(hit.right > hit.left)
    }
}
