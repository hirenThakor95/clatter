import Foundation

/// How a key is built, which decides how it sounds.
public enum KeyShape: Hashable, Sendable {
    /// A one-letter key. The zone is where it sits on the plate; each zone rings a little differently.
    case regular(zone: Int)
    /// Tab, shift, return, delete: a bigger keycap held level by a wire.
    case wide
    case space

    static let zones = 5
    static let all: [KeyShape] = (0..<zones).map { .regular(zone: $0) } + [.wide, .space]
}

/// Where a key is on the keyboard and how it is built.
public struct KeySpot: Sendable {
    public var shape: KeyShape
    /// 0 is the left edge of the keyboard, 1 the right edge.
    public var x: Float
    /// How much higher or lower than its neighbours this key sounds. Always the same for one key.
    public var pitch: Float

    /// Keys this table doesn't know sound like a letter in the middle.
    public init(key: UInt16) {
        self = Self.known[key] ?? KeySpot(key: key, shape: nil, row: 2, x: 0.5)
    }

    /// How loud something is in each ear when it's heard from a place on the keyboard, 0 being the left
    /// edge and 1 the right. It never goes all the way to either side.
    static func ears(at x: Float) -> (left: Float, right: Float) {
        let angle = (0.5 + (x - 0.5) * 0.4) * .pi / 2
        return (cos(angle) * Float(2).squareRoot(), sin(angle) * Float(2).squareRoot())
    }

    private init(key: UInt16, shape: KeyShape?, row: Int, x: Float) {
        // A fixed scatter by key code: no two neighbours match, and each key is consistent.
        let scatter = Int(key) &* 7 &+ row &* 3
        self.shape = shape ?? .regular(zone: scatter % KeyShape.zones)
        self.x = x
        self.pitch = 1 + (Float((Int(key) &* 37) % 11) - 5) * 0.006
    }

    private static let known: [UInt16: KeySpot] = {
        var spots: [UInt16: KeySpot] = [:]

        // Rows of a US MacBook keyboard: virtual key code and width in letter keys.
        let rows: [[(key: UInt16, width: Float)]] = [
            // esc, F1...F12
            [(53, 1.5), (122, 1), (120, 1), (99, 1), (118, 1), (96, 1), (97, 1), (98, 1), (100, 1),
             (101, 1), (109, 1), (103, 1), (111, 1)],
            // ` 1...0 - = delete
            [(50, 1), (18, 1), (19, 1), (20, 1), (21, 1), (23, 1), (22, 1), (26, 1), (28, 1), (25, 1),
             (29, 1), (27, 1), (24, 1), (51, 1.5)],
            // tab Q...P [ ] \
            [(48, 1.5), (12, 1), (13, 1), (14, 1), (15, 1), (17, 1), (16, 1), (32, 1), (34, 1), (31, 1),
             (35, 1), (33, 1), (30, 1), (42, 1)],
            // caps lock A...L ; ' return
            [(57, 1.75), (0, 1), (1, 1), (2, 1), (3, 1), (5, 1), (4, 1), (38, 1), (40, 1), (37, 1),
             (41, 1), (39, 1), (36, 1.75)],
            // shift Z...M , . / shift
            [(56, 2.25), (6, 1), (7, 1), (8, 1), (9, 1), (11, 1), (45, 1), (46, 1), (43, 1), (47, 1),
             (44, 1), (60, 2.25)],
            // fn control option command space command option left up right
            [(63, 1), (59, 1), (58, 1), (55, 1.25), (49, 5), (54, 1.25), (61, 1), (123, 1), (126, 1),
             (124, 1)],
        ]
        for (row, keys) in rows.enumerated() {
            let total = keys.reduce(0) { $0 + $1.width }
            var left: Float = 0
            for (key, width) in keys {
                let shape: KeyShape? = width >= 4 ? .space : width >= 1.5 && key != 53 ? .wide : nil
                spots[key] = KeySpot(key: key, shape: shape, row: row, x: (left + width / 2) / total)
                left += width
            }
        }

        // Down arrow shares a slot with up.
        spots[125] = KeySpot(key: 125, shape: nil, row: 5, x: spots[126]!.x)
        // The key left of 1 on European keyboards.
        spots[10] = KeySpot(key: 10, shape: nil, row: 1, x: spots[50]!.x)
        // Right control, help, home, page up, forward delete, end, page down and the number pad, all
        // of which are to the right on full-size keyboards.
        let farRight: [UInt16] = [62, 114, 115, 116, 117, 119, 121, 65, 67, 69, 71, 75, 78, 81, 82, 83,
                                  84, 85, 86, 87, 88, 89, 91, 92]
        for key in farRight {
            spots[key] = KeySpot(key: key, shape: nil, row: 1, x: 1)
        }
        spots[76] = KeySpot(key: 76, shape: .wide, row: 1, x: 1) // enter
        return spots
    }()
}
