import Foundation

/// Repeatable random numbers, so a switch sounds the same every time the app starts.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(_ seed: String) {
        // FNV-1a. Swift's own hashing changes on every launch.
        state = seed.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }

    /// SplitMix64.
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }

    mutating func value(in range: ClosedRange<Double>) -> Double {
        Double.random(in: range, using: &self)
    }

    /// Mostly near 0, two thirds of the time between -1 and 1.
    mutating func bell() -> Double {
        let radius = sqrt(-2 * log(value(in: 1e-12...1)))
        return radius * cos(2 * .pi * value(in: 0...1))
    }
}
