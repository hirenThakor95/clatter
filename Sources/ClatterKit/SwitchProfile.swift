/// A mechanical switch to imitate: what it's called and what happens inside it.
public struct SwitchProfile: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let summary: String

    /// What is heard on the way down, and on the way back up.
    let press: [Strike]
    let release: [Strike]
    /// Loudness next to the other switches, in dB.
    var loudness: Double = 0
    /// Loudness of letting go next to pressing, in dB.
    var releaseLoudness: Double = -6.5
    /// How loudly the wire under a wide key rattles, in dB next to the key itself.
    var rattle: Double = -15
    /// How loudly the desk and room answer, in dB next to the key itself.
    var room: Double = -7
}

/// Two parts hitting each other.
struct Strike: Sendable {
    /// Milliseconds after the key starts to move.
    var at: Double = 0
    /// dB.
    var level: Double = 0
    /// Milliseconds the parts stay in contact. Soft parts touch for longer, which sounds duller.
    var contact: Double
    /// How much they bounce before settling, 0 to 1.
    var bounce: Double = 0.5
    var bodies: [Body]
    var hiss: [Hiss] = []
}

/// A part that rings when struck, such as a keycap or the plate that holds the switches.
///
/// A real part has dozens of resonances that die out within milliseconds. A body says where they
/// lie and how they fade, and the synth scatters them from that. Too few and it chimes; it takes this
/// many to sound like plastic.
struct Body: Sendable {
    /// Lowest and highest resonance, in Hz.
    var range: ClosedRange<Double>
    var resonances: Int
    /// Milliseconds for the lowest resonance to fade to about a third.
    var ring: Double
    /// How much sooner high resonances fade than low ones. 0 is no sooner, 1 is in proportion.
    var damping: Double = 0.5
    /// dB per octave, going up.
    var tilt: Double = 0
    /// Energy, in dB. Within a strike this is each part's share of what you hear.
    var level: Double = 0
}

/// A puff of noise from surfaces meeting or scraping.
struct Hiss: Sendable {
    /// Hz.
    var range: ClosedRange<Double>
    /// Milliseconds to fade to about a third.
    var fade: Double
    /// Energy, in dB.
    var level: Double
}

extension Hiss {
    /// The dry tick of hard plastic meeting. Quiet, but without it a key sounds like a knock on a door.
    static func tick(_ range: ClosedRange<Double> = 2500...9000, level: Double) -> Hiss {
        Hiss(range: range, fade: 1, level: level)
    }
}

extension SwitchProfile {
    public static let all = [blue, brown, red, thock, topre, spring]

    /// Like a Cherry MX Blue. A loose sleeve inside snaps down before the key lands, and snaps back
    /// on the way up.
    static let blue = {
        let sleeve = Body(range: 3600...12_500, resonances: 64, ring: 2.0, damping: 0.4, tilt: 0.5)
        let sleeveInPlate = Body(range: 600...2600, resonances: 36, ring: 6, level: -9)
        return SwitchProfile(
            id: "blue", name: "Clicky Blue", summary: "Sharp click, bright clack",
            press: [
                Strike(level: -1.5, contact: 0.04, bounce: 0.4, bodies: [sleeve, sleeveInPlate],
                       hiss: [Hiss(range: 4000...14_000, fade: 0.6, level: -1)]),
                Strike(at: 1.4, level: -7, contact: 0.05, bounce: 0.2, bodies: [sleeve]),
                Strike(at: 9, level: 0, contact: 0.2,
                       bodies: [Body(range: 1700...6500, resonances: 72, ring: 4.5, tilt: -2, level: -3),
                                Body(range: 380...1700, resonances: 52, ring: 8.5, tilt: -1, level: -3.5),
                                Body(range: 130...340, resonances: 12, ring: 14, level: -12)],
                       hiss: [Hiss(range: 900...8000, fade: 1.8, level: -2)]),
            ],
            release: [
                Strike(level: 0, contact: 0.05, bounce: 0.3, bodies: [sleeve, sleeveInPlate],
                       hiss: [Hiss(range: 4000...14_000, fade: 0.6, level: -2)]),
                Strike(at: 5, level: 0, contact: 0.16,
                       bodies: [Body(range: 2000...7000, resonances: 68, ring: 4, tilt: -2, level: -3),
                                Body(range: 480...1900, resonances: 48, ring: 7.5, tilt: -1, level: -3.5)],
                       hiss: [Hiss(range: 1200...8000, fade: 1.4, level: -3)]),
            ],
            loudness: 1.5, releaseLoudness: -6)
    }()

    /// Like a Cherry MX Brown. A small bump scrapes past a metal leaf, then the key lands.
    static let brown = SwitchProfile(
        id: "brown", name: "Tactile Brown", summary: "Soft bump, rounded clack",
        press: [
            Strike(level: -9, contact: 0.3, bounce: 0.2,
                   bodies: [Body(range: 900...3800, resonances: 48, ring: 3, tilt: -2)],
                   hiss: [Hiss(range: 1400...5200, fade: 2.4, level: 3)]),
            Strike(at: 4.5, level: 0, contact: 0.3,
                   bodies: [Body(range: 1300...5000, resonances: 68, ring: 4.2, tilt: -2, level: -4),
                            Body(range: 330...1400, resonances: 52, ring: 9, tilt: -1, level: -2.5),
                            Body(range: 120...320, resonances: 12, ring: 14, level: -10.5)],
                   hiss: [Hiss(range: 700...5000, fade: 2, level: -3), .tick(level: -7)]),
        ],
        release: [
            Strike(contact: 0.24,
                   bodies: [Body(range: 1600...5600, resonances: 60, ring: 3.8, tilt: -2, level: -3.5),
                            Body(range: 420...1700, resonances: 48, ring: 8, tilt: -1, level: -2.6)],
                   hiss: [Hiss(range: 1000...5500, fade: 1.8, level: -3), .tick(level: -7)]),
        ],
        releaseLoudness: -7)

    /// Like a Cherry MX Red. Nothing in the way, so all you hear is the key landing, with a trace of
    /// the spring.
    static let red = SwitchProfile(
        id: "red", name: "Smooth Red", summary: "No click, light and clean",
        press: [
            Strike(contact: 0.2,
                   bodies: [Body(range: 1500...6200, resonances: 72, ring: 4.6, tilt: -2, level: -3),
                            Body(range: 360...1600, resonances: 52, ring: 9, tilt: -1, level: -3.5),
                            Body(range: 125...330, resonances: 12, ring: 14, level: -11.5),
                            Body(range: 2100...5200, resonances: 6, ring: 42, damping: 0.3, level: -22)],
                   hiss: [Hiss(range: 900...6500, fade: 1.5, level: -2), .tick(level: -4)]),
        ],
        release: [
            Strike(contact: 0.17,
                   bodies: [Body(range: 1900...6800, resonances: 64, ring: 4, tilt: -2, level: -2.6),
                            Body(range: 460...1900, resonances: 48, ring: 7.5, tilt: -1, level: -3.6),
                            Body(range: 2300...5600, resonances: 6, ring: 38, damping: 0.3, level: -22)],
                   hiss: [Hiss(range: 1200...7000, fade: 1.3, level: -2), .tick(level: -4)]),
        ])

    /// A greased switch with thick keycaps in a heavy, padded case.
    static let thock = SwitchProfile(
        id: "thock", name: "Deep Thock", summary: "Low, muted and creamy",
        press: [
            Strike(contact: 0.55, bounce: 0.3,
                   bodies: [Body(range: 850...3200, resonances: 56, ring: 4.6, tilt: -2.5, level: -7),
                            Body(range: 230...880, resonances: 44, ring: 11, tilt: -1, level: -1.5),
                            Body(range: 105...250, resonances: 12, ring: 17, level: -9)],
                   hiss: [Hiss(range: 300...2400, fade: 2.6, level: -4), .tick(1800...7000, level: -7)]),
        ],
        release: [
            Strike(contact: 0.42, bounce: 0.3,
                   bodies: [Body(range: 1050...3600, resonances: 52, ring: 4.2, tilt: -2.5, level: -6),
                            Body(range: 300...1100, resonances: 40, ring: 9.5, tilt: -1, level: -1.5)],
                   hiss: [Hiss(range: 400...2800, fade: 2.2, level: -4), .tick(1800...7000, level: -7)]),
        ],
        loudness: -0.5, releaseLoudness: -7, rattle: -24)

    /// Like a Topre board. A rubber dome gives way, and the loudest part is the key popping back up.
    static let topre = SwitchProfile(
        id: "topre", name: "Soft Topre", summary: "Cushioned press, hollow pop",
        press: [
            Strike(level: -4, contact: 1.0, bounce: 0.1,
                   bodies: [Body(range: 200...850, resonances: 40, ring: 10, tilt: -1, level: -1.5),
                            Body(range: 110...260, resonances: 12, ring: 16, level: -8)],
                   hiss: [Hiss(range: 250...1800, fade: 5, level: 0)]),
            Strike(at: 6, level: 0, contact: 0.7, bounce: 0.3,
                   bodies: [Body(range: 700...2700, resonances: 52, ring: 5, tilt: -2, level: -3.5),
                            Body(range: 240...900, resonances: 40, ring: 10, tilt: -1, level: -3)],
                   hiss: [Hiss(range: 400...2600, fade: 3, level: -3), .tick(1800...7000, level: -7)]),
        ],
        release: [
            Strike(contact: 0.32,
                   bodies: [Body(range: 900...3600, resonances: 60, ring: 5.4, tilt: -2, level: -3),
                            Body(range: 270...1100, resonances: 44, ring: 10, tilt: -1, level: -3)],
                   hiss: [Hiss(range: 700...3800, fade: 2, level: -3), .tick(2000...8000, level: -6)]),
        ],
        loudness: -1.5, releaseLoudness: 0, rattle: -20)

    /// Like an IBM Model M. A tall spring buckles and slaps a hammer onto a steel-backed board, and
    /// both keep ringing.
    static let spring = {
        let snap = Body(range: 2200...8800, resonances: 68, ring: 3.2, tilt: -1, level: -1)
        let coil = Body(range: 1500...5200, resonances: 14, ring: 50, damping: 0.45, tilt: -2, level: -14)
        let steel = Body(range: 260...1800, resonances: 60, ring: 15, damping: 0.6, tilt: -0.5, level: -5)
        return SwitchProfile(
            id: "spring", name: "Vintage Spring", summary: "Loud snap that rings like metal",
            press: [
                Strike(level: 0, contact: 0.07, bounce: 0.6, bodies: [snap, coil, steel],
                       hiss: [Hiss(range: 2000...10_000, fade: 1.1, level: 0)]),
                Strike(at: 6.5, level: -2, contact: 0.25,
                       bodies: [Body(range: 1300...5200, resonances: 64, ring: 4.6, tilt: -2, level: -3.5), steel,
                                Body(range: 110...300, resonances: 12, ring: 16, level: -11)],
                       hiss: [Hiss(range: 700...5500, fade: 2, level: -3), .tick(level: -7)]),
            ],
            release: [
                Strike(level: 0, contact: 0.09, bounce: 0.5, bodies: [snap, coil, steel],
                       hiss: [Hiss(range: 2000...10_000, fade: 1, level: -1)]),
                Strike(at: 7, level: -3, contact: 0.2,
                       bodies: [Body(range: 1600...6000, resonances: 60, ring: 4, tilt: -2, level: -3), steel],
                       hiss: [.tick(level: -5)]),
            ],
            loudness: 1.5, releaseLoudness: -6, rattle: -13)
    }()
}
