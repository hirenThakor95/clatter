import ClatterKit
import Testing

struct KeySpotTests {
    /// Letter rows of a US keyboard, left to right, by virtual key code.
    private static let rows: [[UInt16]] = [
        [18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24],
        [12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30],
        [0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39],
        [6, 7, 8, 9, 11, 45, 46, 43, 47, 44],
    ]

    @Test("Keys are heard from where they sit", arguments: rows)
    func positions(row: [UInt16]) {
        let places = row.map { KeySpot(key: $0).x }
        #expect(places == places.sorted())
        #expect(places.first! < 0.25 && places.last! > 0.75)
    }

    @Test("No key sounds just like its neighbour", arguments: rows)
    func neighbours(row: [UInt16]) {
        for (left, right) in zip(row, row.dropFirst()) {
            #expect(KeySpot(key: left).shape != KeySpot(key: right).shape)
        }
    }

    @Test("Big keys are built like big keys")
    func shapes() {
        #expect(KeySpot(key: 49).shape == .space)
        for key: UInt16 in [48, 51, 57, 36, 56, 60, 76] { #expect(KeySpot(key: key).shape == .wide) }
        for key in Self.rows.joined() { #expect(KeySpot(key: key).shape != .wide && KeySpot(key: key).shape != .space) }
    }

    @Test("A key nobody planned for still gets a sound")
    func everyCode() {
        for key in UInt16.min...UInt16.max {
            let spot = KeySpot(key: key)
            #expect((0...1).contains(spot.x) && (0.95...1.05).contains(spot.pitch))
        }
    }
}
