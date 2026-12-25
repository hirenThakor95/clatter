import Foundation

/// Builds key sounds from nothing. Each strike sets a scatter of resonances ringing and adds a puff
/// of noise, then the desk and room answer.
package enum Synth {
    package static let sampleRate = 44_100.0

    package static func frames(_ milliseconds: Double) -> Int {
        Int((milliseconds / 1000 * sampleRate).rounded())
    }

    package static func gain(_ decibels: Double) -> Double {
        pow(10, decibels / 20)
    }

    /// One press or release of a key, dry and mono.
    ///
    /// `random` decides what differs from one press to the next. What stays the same for a key, such
    /// as where the plate resonates, depends only on the profile and the key's shape.
    static func render(_ profile: SwitchProfile, _ shape: KeyShape, _ phase: KeyStroke.Phase,
                       milliseconds: Double, random: inout SeededRandom) -> [Double] {
        let build = KeyBuild(shape)
        var out = [Double](repeating: 0, count: frames(milliseconds))

        var strikes = phase == .press ? profile.press : profile.release
        strikes += rattles(in: build, profile: profile, after: strikes.last?.at ?? 0, random: &random)

        out.withUnsafeMutableBufferPointer { out in
            for strike in strikes {
                let at = strike.at * random.value(in: 0.85...1.15)
                let level = gain(strike.level + random.bell() * 0.8)

                // Parts bounce a few times before they settle, each time sooner and softer.
                var blows = [(at: at, level: 1.0)]
                while let last = blows.last, blows.count < 5, last.level > 0.02 {
                    blows.append((at: last.at + random.value(in: 0.4...2.2) * last.level.squareRoot(),
                                  level: last.level * strike.bounce * random.value(in: 0.4...0.9)))
                }
                for body in strike.bodies {
                    for resonance in resonances(of: body, on: build, contact: strike.contact,
                                                seed: "\(profile.id) \(shape)") {
                        // The finger never lands on quite the same spot, which favours some
                        // resonances over others.
                        let favour = gain(random.bell() * 2)
                        for blow in blows {
                            ring(resonance, level: level * blow.level * favour, attack: frames(strike.contact),
                                 at: frames(blow.at), into: out)
                        }
                    }
                }
                for hiss in strike.hiss {
                    puff(hiss, level: level, attack: frames(strike.contact), at: frames(at), into: out,
                         random: &random)
                }
            }
        }

        // Nothing useful is left down here, only thumps that eat headroom.
        var rumble = Biquad.highPass(75)
        for i in out.indices { out[i] = rumble.process(out[i]) }
        return out
    }

    /// The wire that keeps a wide key level taps its holders just after the key lands.
    private static func rattles(in build: KeyBuild, profile: SwitchProfile, after landing: Double,
                                random: inout SeededRandom) -> [Strike] {
        (0..<build.rattles).map { _ in
            Strike(at: landing + random.value(in: 1.5...11),
                   level: profile.rattle + random.value(in: -5...0),
                   contact: 0.12, bounce: 0.4,
                   bodies: [Body(range: 1900...5600, resonances: 10, ring: 5, tilt: -1)])
        }
    }

    // MARK: Resonances

    private struct Resonance {
        var frequency: Double
        /// Seconds.
        var fade: Double
        var level: Double
    }

    /// `body.level` is the energy of the whole body, so a part that rings for longer isn't louder for
    /// it, and the levels in a profile can be compared directly.
    private static func resonances(of body: Body, on build: KeyBuild, contact: Double, seed: String) -> [Resonance] {
        var random = SeededRandom("\(seed) \(body.range) \(body.resonances)")
        let low = body.range.lowerBound
        let width = body.range.upperBound - low
        var resonances = (0..<body.resonances).map { index in
            // One in each equal slice of the range, so they neither bunch up nor line up.
            let place = (Double(index) + random.value(in: 0...1)) / Double(body.resonances)
            let frequency = low + width * place
            let octaves = log2(frequency / low)
            // Where a part is touched and heard from decides whether it pushes or pulls first.
            let sign: Double = Bool.random(using: &random) ? 1 : -1
            return Resonance(
                frequency: frequency * build.pitch,
                fade: body.ring / 1000 * build.ring * exp2(-octaves * body.damping) * random.value(in: 0.75...1.25),
                level: sign * gain(body.tilt * octaves + random.bell() * 3) * softening(frequency, contact: contact))
        }
        let energy = resonances.reduce(0) { $0 + $1.level * $1.level * $1.fade / 4 }
        let scale = gain(body.level) / sqrt(energy)
        for index in resonances.indices { resonances[index].level *= scale }
        return resonances
    }

    /// How much of a frequency survives a blow that lasts `contact` milliseconds: a hard, brief one
    /// sets everything ringing, a soft one only the low resonances.
    private static func softening(_ frequency: Double, contact: Double) -> Double {
        let ratio = frequency * contact / 1000 / 0.75
        return 1 / (1 + ratio * ratio)
    }

    /// Adds one fading sine wave.
    private static func ring(_ resonance: Resonance, level: Double, attack: Int, at start: Int,
                             into out: UnsafeMutableBufferPointer<Double>) {
        let step = 2 * .pi * resonance.frequency / sampleRate
        let decay = exp(-1 / (resonance.fade * sampleRate))
        let cosine = cos(step) * decay
        let sine = sin(step) * decay
        var x = resonance.level * level
        var y = 0.0
        // After nine times the fade it's 78 dB down.
        let end = min(out.count, start + Int(resonance.fade * 9 * sampleRate))
        guard start < end else { return }
        for i in start..<end {
            out[i] += y * onset(i - start, attack)
            (x, y) = (cosine * x - sine * y, sine * x + cosine * y)
        }
    }

    /// Eases a sound in over the time the parts are in contact.
    @inline(__always)
    private static func onset(_ frame: Int, _ attack: Int) -> Double {
        frame >= attack ? 1 : 0.5 - 0.5 * cos(.pi * Double(frame + 1) / Double(attack + 1))
    }

    /// Adds one puff of noise.
    private static func puff(_ hiss: Hiss, level: Double, attack: Int, at start: Int,
                             into out: UnsafeMutableBufferPointer<Double>, random: inout SeededRandom) {
        var low = Biquad.highPass(hiss.range.lowerBound)
        var high = Biquad.lowPass(hiss.range.upperBound)
        let settle = 256
        let end = min(out.count, start + frames(hiss.fade * 9))
        guard start < end else { return }

        var noise = [Double](repeating: 0, count: settle + end - start)
        var energy = 0.0
        for i in noise.indices {
            noise[i] = high.process(low.process(random.value(in: -1...1)))
            energy += noise[i] * noise[i]
        }
        // As with bodies, the level is the energy of the whole puff.
        let scale = level * gain(hiss.level) / sqrt(energy / Double(noise.count) * hiss.fade / 1000 / 2)
        let decay = exp(-1 / Double(frames(hiss.fade)))
        var envelope = scale
        for i in start..<end {
            out[i] += noise[settle + i - start] * envelope * onset(i - start, attack)
            envelope *= decay
        }
    }
}

/// How a key's size changes its sound.
private struct KeyBuild {
    var pitch: Double
    var ring = 1.0
    var rattles = 0

    init(_ shape: KeyShape) {
        switch shape {
        case .regular(let zone):
            pitch = [0.96, 1.03, 0.99, 1.05, 0.93][zone]
        case .wide:
            pitch = 0.85
            ring = 1.12
            rattles = 2
        case .space:
            pitch = 0.7
            ring = 1.3
            rattles = 4
        }
    }
}

/// The desk and walls around the keyboard. Each ear gets its own echoes, which is what makes the
/// sound seem to come from somewhere rather than from inside your head.
struct Room: Sendable {
    private struct Echo {
        var delay: Int
        var level: Double
    }

    private let left: [Echo]
    private let right: [Echo]

    init() {
        left = Self.echoes(ear: "left")
        right = Self.echoes(ear: "right")
    }

    private static func echoes(ear: String) -> [Echo] {
        var random = SeededRandom("room \(ear)")
        // A few distinct echoes off the desk, screen and nearest wall...
        let near: [(milliseconds: Double, level: Double)] = [
            (0.9, 0), (2.1, -3), (3.4, -5), (5.2, -7), (7.9, -9), (11.6, -12), (16.8, -15),
        ]
        var echoes = near.map {
            Echo(delay: Synth.frames($0.milliseconds * random.value(in: 0.85...1.15)), level: Synth.gain($0.level))
        }
        // ...then a thin wash from everywhere else.
        for _ in 0..<170 {
            let milliseconds = random.value(in: 9...110)
            let sign: Double = Bool.random(using: &random) ? 1 : -1
            echoes.append(Echo(delay: Synth.frames(milliseconds),
                               level: sign * Synth.gain(-21) * exp(-milliseconds / 26)))
        }
        return echoes
    }

    /// Puts a dry mono sound in the room. Returns interleaved stereo.
    func place(_ dry: [Double], level: Double) -> [Double] {
        // Soft furnishings swallow the highest frequencies.
        var dull = Biquad.lowPass(5000)
        let wet = dry.map { dull.process($0) * Synth.gain(level) }

        var out = [Double](repeating: 0, count: dry.count * 2)
        for (ear, echoes) in [left, right].enumerated() {
            var channel = dry
            for echo in echoes where echo.delay < dry.count {
                for i in 0..<(dry.count - echo.delay) {
                    channel[i + echo.delay] += wet[i] * echo.level
                }
            }
            for i in dry.indices { out[2 * i + ear] = channel[i] }
        }
        return out
    }
}

/// A second-order filter.
struct Biquad {
    private let b0, b1, b2, a1, a2: Double
    private var z1 = 0.0
    private var z2 = 0.0

    static func lowPass(_ frequency: Double) -> Biquad {
        Biquad(frequency) { cosine in ((1 - cosine) / 2, 1 - cosine) }
    }

    static func highPass(_ frequency: Double) -> Biquad {
        Biquad(frequency) { cosine in ((1 + cosine) / 2, -(1 + cosine)) }
    }

    private init(_ frequency: Double, _ shape: (Double) -> (edge: Double, middle: Double)) {
        let angle = 2 * .pi * frequency / Synth.sampleRate
        let alpha = sin(angle) * 0.5.squareRoot()
        let scale = 1 / (1 + alpha)
        let (edge, middle) = shape(cos(angle))
        b0 = edge * scale
        b1 = middle * scale
        b2 = edge * scale
        a1 = -2 * cos(angle) * scale
        a2 = (1 - alpha) * scale
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}
