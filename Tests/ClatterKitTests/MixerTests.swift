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
    func hit(_ samples: [Float], delay: UInt32 = 0, expires: UInt64 = 0, left: Float = 1, right: Float = 1, rate: Float = 1) -> CLHit {
        let padded = ([0] + samples + [0, 0]).flatMap { [$0, $0] }
        let frames = UnsafeMutablePointer<Float>.allocate(capacity: padded.count)
        frames.initialize(from: padded, count: padded.count)
        sounds.append(frames)
        return CLHit(frames: frames, frameCount: UInt32(samples.count + 3), delay: delay, expires: expires,
                     left: left, right: right, rate: rate)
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
