import Accelerate
import ClatterMixer
import Foundation

/// Every sound one switch can make, ready to play.
public final class SoundBank: Sendable {
    /// Each key is rendered this many times, because no two presses sound quite alike.
    package static let takes = 5

    package struct Slot: Hashable, Sendable {
        package var shape: KeyShape
        package var phase: KeyStroke.Phase

        package init(shape: KeyShape, phase: KeyStroke.Phase) {
            self.shape = shape
            self.phase = phase
        }
    }

    public let profile: SwitchProfile
    package let sounds: [Slot: [Sound]]

    /// Renders the whole bank on all cores. Call it off the main thread.
    public init(_ profile: SwitchProfile) {
        self.profile = profile

        let slots = KeyShape.all.flatMap { [Slot(shape: $0, phase: .press), Slot(shape: $0, phase: .release)] }
        let room = Room()
        var rendered = [[Double]](repeating: [], count: slots.count * Self.takes)
        rendered.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let buffer = buffer // each iteration writes its own element
            DispatchQueue.concurrentPerform(iterations: buffer.count) { index in
                let slot = slots[index / Self.takes]
                var random = SeededRandom("\(profile.id) \(slot) take \(index % Self.takes)")
                let dry = Synth.render(profile, slot.shape, slot.phase, milliseconds: 260, random: &random)
                buffer[index] = room.place(dry, level: profile.room)
            }
        }

        // Every key ends up equally loud to the ear apart from the differences asked for here, so no
        // key sticks out and changing switches doesn't jump in volume.
        var sounds: [Slot: [Sound]] = [:]
        for (index, slot) in slots.enumerated() {
            var loudness = Self.targetLoudness + profile.loudness
            if slot.phase == .release { loudness += profile.releaseLoudness }
            if slot.shape == .wide { loudness += 0.5 }
            if slot.shape == .space { loudness += 1.5 }
            sounds[slot] = rendered[(index * Self.takes)..<((index + 1) * Self.takes)].map {
                Sound($0, gain: Synth.gain(loudness - 10 * log10(Loudness.energy($0))))
            }
        }
        self.sounds = sounds
    }

    /// dB. As loud as the clickiest switch can go with its peaks still inside full scale.
    static let targetLoudness = 6.0
}

/// One rendered sound, in memory the audio thread can read directly.
package final class Sound: @unchecked Sendable {
    /// Interleaved stereo, with the silent frames the mixer needs at either end.
    package let frames: UnsafeMutablePointer<Float>
    package let count: Int

    init(_ stereo: [Double], gain: Double) {
        // Drop the tail once it's too quiet to hear, and ease out the last of it.
        let floor = Synth.gain(-72) / gain
        let last = stereo.lastIndex { abs($0) > floor }.map { $0 / 2 + 1 } ?? 0
        let fade = min(last, Synth.frames(8))

        count = last + 3
        frames = .allocate(capacity: count * 2)
        frames.initialize(repeating: 0, count: count * 2)
        for i in 0..<last {
            let left = last - i
            let ease = left < fade ? Double(left) / Double(fade) : 1
            frames[2 * (i + 1)] = Float(stereo[2 * i] * gain * ease)
            frames[2 * (i + 1) + 1] = Float(stereo[2 * i + 1] * gain * ease)
        }
    }

    deinit {
        frames.deallocate()
    }
}

/// Chooses which take of a key to play and how, so that no two strokes in a row are identical.
public struct Hand {
    private var last: [SoundBank.Slot: Int] = [:]

    public init() {}

    public mutating func hit(for stroke: KeyStroke, from bank: SoundBank) -> CLHit {
        let spot = KeySpot(key: stroke.key)
        let slot = SoundBank.Slot(shape: spot.shape, phase: stroke.phase)
        let sounds = bank.sounds[slot]!

        // Any take but the previous one.
        var take = Int.random(in: 0..<sounds.count)
        if take == last[slot] { take = (take + Int.random(in: 1..<sounds.count)) % sounds.count }
        last[slot] = take

        // Place the key where it sits on the keyboard, without going all the way to either side.
        let angle = (0.5 + (spot.x - 0.5) * 0.4) * .pi / 2
        let strength = pow(10, Float.random(in: -1.5...1.5) / 20) * Float(2).squareRoot()
        return CLHit(frames: sounds[take].frames, frameCount: UInt32(sounds[take].count),
                     delay: 0, expires: 0,
                     left: cos(angle) * strength, right: sin(angle) * strength,
                     rate: spot.pitch * Float.random(in: 0.992...1.008))
    }
}

/// How loud a sound seems, going by how sensitive ears are to each frequency.
package enum Loudness {
    /// Total A-weighted energy of interleaved stereo. A key sound is over before the ear can follow
    /// its shape, so its loudness goes by the total.
    package static func energy(_ stereo: [Double]) -> Double {
        let spectrum = Spectrum(stereo)
        return zip(spectrum.frequencies, spectrum.energy).reduce(0) { $0 + $1.1 * weight($1.0) }
    }

    /// The standard A-weighting curve, as a factor on energy.
    static func weight(_ frequency: Double) -> Double {
        let f2 = frequency * frequency
        let curve = 12194.0 * 12194 * f2 * f2
            / ((f2 + 20.6 * 20.6) * ((f2 + 107.7 * 107.7) * (f2 + 737.9 * 737.9)).squareRoot() * (f2 + 12194.0 * 12194))
        return curve * curve * 1.585
    }
}

/// Energy by frequency.
package struct Spectrum {
    package let frequencies: [Double]
    package let energy: [Double]

    /// Interleaved stereo, up to about a third of a second.
    package init(_ stereo: [Double]) {
        let size = 16_384
        var mono = [Double](repeating: 0, count: size)
        for i in 0..<min(size, stereo.count / 2) { mono[i] = (stereo[2 * i] + stereo[2 * i + 1]) / 2 }
        let transform = try! vDSP.DiscreteFourierTransform(
            count: size, direction: .forward, transformType: .complexComplex, ofType: Double.self)
        let (real, imaginary) = transform.transform(real: mono, imaginary: [Double](repeating: 0, count: size))
        frequencies = (0..<size / 2).map { Double($0) * Synth.sampleRate / Double(size) }
        energy = (0..<size / 2).map { 2 * (real[$0] * real[$0] + imaginary[$0] * imaginary[$0]) / Double(size) }
    }
}
