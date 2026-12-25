import ClatterMixer
import Foundation
import Testing

/// A mixer that plays into memory.
private final class Output: @unchecked Sendable {
    let mixer = cl_mixer_create()!
    private var sounds: [UnsafeMutablePointer<Float>] = []

    deinit {
        cl_mixer_destroy(mixer)
        sounds.forEach { $0.deallocate() }
    }

    /// The same mono samples in both ears, with the silent frames the mixer needs around them.
    func hit(_ samples: [Float], delay: UInt32 = 0, expires: UInt64 = 0, left: Float = 1, right: Float = 1, rate: Float = 1,
             isMono: Bool = false, isSpeech: Bool = false) -> CLHit {
        let padded = ([0] + samples + [0, 0]).flatMap { isMono ? [$0] : [$0, $0] }
        let frames = UnsafeMutablePointer<Float>.allocate(capacity: padded.count)
        frames.initialize(from: padded, count: padded.count)
        sounds.append(frames)
        return CLHit(frames: frames, frameCount: UInt32(samples.count + 3), delay: delay, expires: expires,
                     left: left, right: right, rate: rate, isMono: isMono, isSpeech: isSpeech)
    }

    func render(_ frames: Int) -> (left: [Float], right: [Float]) {
        var out = [Float](repeating: .nan, count: frames * 2)
        cl_mixer_render(mixer, &out, UInt32(frames))
        return ((0..<frames).map { out[2 * $0] }, (0..<frames).map { out[2 * $0 + 1] })
    }
}

struct MixerTests {
    private let output = Output()
    private var mixer: OpaquePointer { output.mixer }

    @Test("Silent with nothing to play, and keeps count of it")
    func idle() {
        #expect(output.render(100).left == [Float](repeating: 0, count: 100))
        #expect(cl_mixer_quiet_frames(mixer) == 100)
        #expect(cl_mixer_push(mixer, output.hit([0.1])))
        #expect(cl_mixer_quiet_frames(mixer) == 0, "a waiting sound isn't silence")
        _ = output.render(50)
        #expect(cl_mixer_quiet_frames(mixer) == 0)
        _ = output.render(50)
        #expect(cl_mixer_quiet_frames(mixer) == 50)
    }

    @Test("Plays a sound as it is, louder on one side if asked")
    func plays() {
        #expect(cl_mixer_push(mixer, output.hit([0.1, 0.2, 0.3, 0.4], left: 1, right: 0.5)))
        let (left, right) = output.render(6)
        #expect(left == [0.1, 0.2, 0.3, 0.4, 0, 0])
        #expect(right == [0.05, 0.1, 0.15, 0.2, 0, 0])
    }

    @Test("Plays a single channel in both ears")
    func mono() {
        #expect(cl_mixer_push(mixer, output.hit([0.1, 0.2, 0.3, 0.4], left: 1, right: 0.5, isMono: true)))
        let (left, right) = output.render(6)
        #expect(left == [0.1, 0.2, 0.3, 0.4, 0, 0])
        #expect(right == [0.05, 0.1, 0.15, 0.2, 0, 0])
    }

    /// Speech on the left, one key sound on the right.
    private func speech(_ level: Float, delay: UInt32 = 0) -> CLHit {
        output.hit([Float](repeating: level, count: 20_000), delay: delay, left: 1, right: 0, isSpeech: true)
    }

    @Test("Speech fades out when something else is said, and key sounds don't")
    func takingTurns() {
        #expect(cl_mixer_push(mixer, output.hit([Float](repeating: 0.3, count: 20_000), left: 0, right: 1)))
        #expect(cl_mixer_push(mixer, speech(0.5)))
        #expect(output.render(100).left.allSatisfy { $0 == 0.5 })

        #expect(cl_mixer_push(mixer, speech(0.001, delay: 50)))
        let (left, right) = output.render(3000)
        #expect(left[..<50].allSatisfy { $0 == 0.5 })
        #expect(zip(left[49...], left[50...]).allSatisfy { abs($0 - $1) < 0.002 }, "it has to fade without a click")
        #expect(left[900] > 0.2 && left[900] < 0.3)
        #expect(left[2000...].allSatisfy { abs($0 - 0.001) < 1e-6 }, "only the newest is left")
        #expect(right.allSatisfy { $0 == 0.3 })
    }

    @Test("Speech makes way for what's due after it, whichever was asked for first", arguments: [true, false])
    func order(laterFirst: Bool) {
        let now = speech(0.5), later = speech(0.25, delay: 1000)
        for hit in laterFirst ? [later, now] : [now, later] { #expect(cl_mixer_push(mixer, hit)) }
        // In small pieces, as the speakers ask for it.
        let heard = (0..<40).flatMap { _ in output.render(128).left }
        #expect(heard[..<1000].allSatisfy { $0 == 0.5 })
        #expect(heard[1000] > 0.7)
        #expect(heard[3000...].allSatisfy { $0 == 0.25 })
    }

    @Test("Three in a row each make way for the next, also in places that have been used before")
    func threeTurns() {
        for _ in 0..<3 {
            for (level, delay) in [(0.5, 0), (0.25, 3000), (0.125, 6000)] as [(Float, UInt32)] { #expect(cl_mixer_push(mixer, speech(level, delay: delay))) }
            let heard = output.render(30_000).left
            #expect(heard[..<3000].allSatisfy { $0 == 0.5 })
            #expect(heard[3882] > 0.45 && heard[3882] < 0.55, "halfway through the fade")
            #expect(heard[5000..<6000].allSatisfy { $0 == 0.25 })
            #expect(heard[8000..<25_000].allSatisfy { $0 == 0.125 })
            #expect(heard.last == 0)
        }
    }

    @Test("Cancelling also ends speech, but lets key sounds ring out")
    func cancelSpeech() {
        #expect(cl_mixer_push(mixer, output.hit([Float](repeating: 0.3, count: 20_000), left: 0, right: 1)))
        #expect(cl_mixer_push(mixer, speech(0.5)))
        #expect(cl_mixer_push(mixer, speech(0.25, delay: 5000)))
        #expect(output.render(100).left.allSatisfy { $0 == 0.5 })
        #expect(cl_mixer_push_cancel(mixer))
        let (left, right) = output.render(10_000)
        #expect(zip(left, left.dropFirst()).allSatisfy { abs($0 - $1) < 0.002 })
        #expect(left[2000...].allSatisfy { $0 == 0 })
        #expect(right.allSatisfy { $0 == 0.3 })
    }

    @Test("Starts a delayed sound on the right frame", arguments: [0, 1, 7, 8, 9, 30])
    func delay(delay: Int) {
        #expect(cl_mixer_push(mixer, output.hit([0.5], delay: UInt32(delay))))
        let heard = (0..<5).flatMap { _ in output.render(8).left }
        #expect(heard.firstIndex { $0 != 0 } == delay)
        #expect(heard.filter { $0 != 0 } == [0.5])
    }

    @Test("Overlapping sounds add up")
    func overlap() {
        #expect(cl_mixer_push(mixer, output.hit([0.1, 0.1, 0.1])))
        #expect(cl_mixer_push(mixer, output.hit([0.2, 0.2], delay: 1)))
        let heard = output.render(4).left
        for (sample, expected) in zip(heard, [0.1, 0.3, 0.3, 0] as [Float]) { #expect(abs(sample - expected) < 1e-6) }
    }

    @Test("Playing faster takes less time")
    func rate() {
        #expect(cl_mixer_push(mixer, output.hit([Float](repeating: 0.5, count: 1000), rate: 2)))
        #expect(abs(output.render(2000).left.lastIndex { $0 != 0 }! - 500) <= 1)
    }

    @Test("Drops a sound whose moment has passed")
    func expiry() {
        #expect(cl_mixer_push(mixer, output.hit([0.5], expires: 1)))
        #expect(output.render(8).left.allSatisfy { $0 == 0 })
        #expect(cl_mixer_push(mixer, output.hit([0.5], expires: .max)))
        #expect(output.render(8).left.first == 0.5)
        #expect(cl_mixer_started_count(mixer) == 1)
    }

    @Test("Cancelling drops what hasn't started, and only that")
    func cancel() {
        #expect(cl_mixer_push(mixer, output.hit([Float](repeating: 0.1, count: 20))))
        #expect(cl_mixer_push(mixer, output.hit([0.5], delay: 30)))
        _ = output.render(10)
        #expect(cl_mixer_push_cancel(mixer))
        #expect(cl_mixer_push(mixer, output.hit([0.2], delay: 50)))
        let heard = output.render(100).left
        #expect(heard[..<10].allSatisfy { $0 == 0.1 })
        #expect(heard[10...].enumerated().filter { $0.element != 0 }.map(\.offset) == [40])
    }

    @Test("Refuses more than it can hold, then carries on")
    func fullQueue() {
        let hit = output.hit([0.01])
        var accepted = 0
        while cl_mixer_push(mixer, hit), accepted < 1000 { accepted += 1 }
        #expect(accepted == 64)
        _ = output.render(8)
        #expect(cl_mixer_push(mixer, hit))
    }

    @Test("Mashing the whole keyboard neither crashes nor overshoots")
    func crowd() {
        for index in 0..<60 { _ = cl_mixer_push(mixer, output.hit([Float](repeating: 0.9, count: 100 + index))) }
        let heard = output.render(400).left
        #expect(heard.allSatisfy { $0 >= 0 && $0 < 1 })
        #expect(heard.max()! > 0.95)
        #expect(heard.last == 0)
    }

    @Test("Turning the volume doesn't click")
    func volume() {
        #expect(cl_mixer_push(mixer, output.hit([Float](repeating: 0.5, count: 8000))))
        #expect(output.render(10).left.last == 0.5)
        cl_mixer_set_volume(mixer, 0.5)
        let heard = output.render(4000).left
        #expect(zip(heard, heard.dropFirst()).allSatisfy { abs($0 - $1) < 0.005 })
        #expect(abs(heard.last! - 0.25) < 0.001)
    }

    @Test("The volume counts from the very first sound, and from the first one after a silence")
    func volumeAtOnce() {
        for volume: Float in [0, 0.5, 0] {
            // Nothing is rendered between the change and the sound, as when the speakers are stopped.
            cl_mixer_set_volume(mixer, volume)
            #expect(cl_mixer_push(mixer, output.hit([0.5, 0.5])))
            #expect(output.render(4).left == [0.5 * volume, 0.5 * volume, 0, 0])
        }
    }

    @Test("Loses nothing when keys arrive while the speakers are being fed")
    func concurrency() {
        nonisolated(unsafe) let hit = output.hit([0.01, 0.01])
        let total: UInt32 = 50_000, deadline = Date.now + 20
        DispatchQueue.concurrentPerform(iterations: 2) { [output] side in
            var sent: UInt32 = 0
            if side == 0 {
                while sent < total, .now < deadline { if cl_mixer_push(output.mixer, hit) { sent += 1 } }
            } else {
                while cl_mixer_started_count(output.mixer) < total, .now < deadline { _ = output.render(16) }
            }
        }
        #expect(cl_mixer_started_count(mixer) == total)
    }
}
