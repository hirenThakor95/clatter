import AudioToolbox
import ClatterKit
import ClatterMixer
import Foundation
import Testing

/// These use the Mac's real sound output, at zero volume.
@Suite(.serialized, .enabled(if: hasSpeakers, "needs a sound output"))
struct SoundPlayerTests {
    private let player: SoundPlayer

    init() {
        player = SoundPlayer(idleSeconds: 0.3)
        player.setVolume(0)
        player.use(SwitchProfile.all[0])
    }

    private var startedCount: UInt32 { player.inspect { _, mixer in cl_mixer_started_count(mixer) }! }

    private var isRunning: Bool {
        player.inspect { unit, _ in
            var running: UInt32 = 0, size: UInt32 = 4
            AudioUnitGetProperty(unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &running, &size)
            return running != 0
        }!
    }

    private func wait(upTo seconds: Double = 5, for condition: () -> Bool) async throws -> Bool {
        let deadline = Date.now + seconds
        while .now < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    @Test("A key that's reported twice sounds once")
    func duplicates() async throws {
        // The first sound can come too late while the speakers wake up, so wake them first.
        player.play(KeyStroke(key: 49, phase: .press))
        #expect(try await wait { isRunning })
        try await Task.sleep(for: .milliseconds(300))
        let before = startedCount

        player.play(KeyStroke(key: 0, phase: .press))
        player.play(KeyStroke(key: 0, phase: .press))
        player.play(KeyStroke(key: 1, phase: .press))
        player.play(KeyStroke(key: 0, phase: .release))
        #expect(try await wait { startedCount == before + 3 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(startedCount == before + 3)

        player.play(KeyStroke(key: 0, phase: .press))
        #expect(try await wait { startedCount == before + 4 })
    }

    @Test("A voice answers a key going down, along with its sound, until it's sent away")
    func voice() async throws {
        player.use(Voices.all[0])
        player.play(KeyStroke(key: 36, phase: .press))
        #expect(try await wait { isRunning })
        try await Task.sleep(for: .milliseconds(300))

        for (voice, sounds) in [(Voices.all[1], 3), (nil, 2)] as [(VoiceProfile?, UInt32)] {
            player.use(voice)
            let before = startedCount
            player.play(KeyStroke(key: 36, phase: .press))
            player.play(KeyStroke(key: 36, phase: .release))
            #expect(try await wait { startedCount == before + sounds })
            try await Task.sleep(for: .milliseconds(60))
            #expect(startedCount == before + sounds)
        }
    }

    @Test("A voice still answers after the speakers have rested")
    func voiceAfterRest() async throws {
        player.use(Voices.all[0])
        player.use(Voices.all[1])
        for _ in 0..<2 {
            player.play(KeyStroke(key: 36, phase: .press))
            #expect(try await wait { isRunning })
            #expect(try await wait { !isRunning })
        }
        let before = startedCount
        player.play(KeyStroke(key: 51, phase: .press))
        #expect(try await wait { startedCount == before + 2 })
    }

    @Test("Sending a voice away ends its demonstration")
    func hushing() async throws {
        player.use(Voices.all[0])
        player.demonstrateVoice()
        #expect(try await wait { startedCount >= 2 })
        player.use(nil)
        try await Task.sleep(for: .milliseconds(100))
        let before = startedCount
        // Nothing may be left waiting or talking, long before the demonstration would have been over.
        #expect(try await wait(upTo: 0.8) { player.inspect { _, mixer in cl_mixer_quiet_frames(mixer) }! > 0 })
        #expect(startedCount == before)
    }

    @Test("Lets go of the speakers when nobody's typing, and takes them back")
    func idling() async throws {
        #expect(!isRunning)
        for _ in 0..<2 {
            player.play(KeyStroke(key: 0, phase: .press))
            #expect(try await wait { isRunning })
            #expect(try await wait { !isRunning })
        }
    }

    @Test("Without a switch chosen, keys are silent")
    func noSwitch() {
        let empty = SoundPlayer()
        empty.play(KeyStroke(key: 0, phase: .press))
        #expect(empty.inspect { _, mixer in cl_mixer_quiet_frames(mixer) + UInt64(cl_mixer_started_count(mixer)) } == 0)
    }
}

private let hasSpeakers: Bool = {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
    return device != kAudioObjectUnknown
}()
