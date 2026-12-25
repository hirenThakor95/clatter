import AudioToolbox
import ClatterMixer
import CoreAudio
import Foundation
import os

/// Plays key sounds through whatever the Mac is using for sound at the moment.
public final class SoundPlayer: @unchecked Sendable {
    private struct State {
        var bank: SoundBank?
        /// Every bank ever played stays here, because the audio thread may still be reading from it.
        var banks: [String: SoundBank] = [:]
        var hand = Hand()
        /// Who answers the keys, if anyone.
        var voice: VoiceBank?
        /// The same goes for voices, but they're big, so once the speakers rest only the one in use stays.
        var voices: [String: VoiceBank] = [:]
        var mouth = Mouth()
        var isRunning = false
        var lastSeen: [KeyStroke: UInt64] = [:]
    }

    private let mixer = cl_mixer_create()!
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// Starting and stopping the speakers can take a while, so it happens here and never holds up a
    /// key press. The properties below are only touched on this queue.
    private let queue = DispatchQueue(label: "clatter.audio", qos: .userInteractive)
    private var unit: AudioUnit?
    private var idleCheck: DispatchSourceTimer?

    /// Seconds without a key press before the speakers are released. Holding on to them keeps the
    /// Mac awake and uses battery.
    private let idleSeconds: Double

    /// How far ahead the speakers are fed, in frames. The system's usual 512 adds 12 ms of delay.
    private static let bufferFrames: UInt32 = 128

    public init(idleSeconds: Double = 20) {
        self.idleSeconds = idleSeconds
        // Changing to other speakers or headphones resets the buffer to their usual size.
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue) { [weak self] _, _ in
            self?.shortenBuffer()
        }
    }

    deinit {
        if let unit {
            AudioOutputUnitStop(unit)
            AudioComponentInstanceDispose(unit)
        }
        cl_mixer_destroy(mixer)
    }

    // MARK: Playing

    /// The switch to play from now on. Sounds already playing finish as they were.
    ///
    /// The first time a switch is used its sounds have to be made, which takes about a tenth of a
    /// second, so call this off the main thread.
    public func use(_ profile: SwitchProfile) {
        let made = state.withLockUnchecked { $0.banks[profile.id] } ?? SoundBank(profile)
        state.withLockUnchecked { state in
            // Two calls at once could each have made one. The first may be playing, so it stays.
            let bank = state.banks[profile.id] ?? made
            state.banks[profile.id] = bank
            state.bank = bank
        }
    }

    /// Someone to answer the keys, on top of their sounds, or nobody. Whoever is talking falls silent.
    ///
    /// Reading the recording takes a moment, so call this off the main thread. If it can't be read, nobody
    /// answers.
    public func use(_ profile: VoiceProfile?) {
        let voice = profile.flatMap { profile in
            state.withLockUnchecked { $0.voices[profile.id] } ?? (try? VoiceBank(profile))
        }
        state.withLockUnchecked { state in
            if let voice { state.voices[voice.profile.id] = voice }
            state.voice = voice
            hush(&state)
        }
    }

    /// Cuts short a demonstration, and whatever is being said. Key sounds ring out as normal.
    public func hush() {
        state.withLockUnchecked { hush(&$0) }
    }

    /// Call with the state locked.
    private func hush(_ state: inout State) {
        state.mouth = Mouth()
        _ = cl_mixer_push_cancel(mixer)
    }

    /// 0 to 1.
    public func setVolume(_ volume: Double) {
        // Ears judge loudness by ratio, so squaring makes the slider feel even along its length.
        cl_mixer_set_volume(mixer, Float(volume * volume))
    }

    /// Sounds one stroke right away.
    public func play(_ stroke: KeyStroke) {
        let now = mach_absolute_time()
        let mustStart = state.withLockUnchecked { state in
            // With the app's own window in front, the same stroke can arrive both from the
            // system-wide listener and from the window. No finger is this fast.
            if let last = state.lastSeen[stroke], now &- last < Self.ticks(milliseconds: 30) { return false }
            state.lastSeen[stroke] = now
            return push([(stroke, 0)], at: now, &state)
        }
        if mustStart { queue.async { self.start() } }
    }

    /// Types a few keys, so a switch can be heard without touching the keyboard. Replaces any earlier
    /// demonstration that's still going. The standard keys spell "clatter" and a space.
    public func demonstrate(_ keys: [UInt16] = [8, 37, 0, 17, 17, 14, 15, 49]) {
        demonstrate(keys) { _ in .random(in: 0.1...0.15) }
    }

    /// Two letters and return, each after the voice has finished with the one before.
    public func demonstrateVoice() {
        demonstrate([4, 34, 36]) { talking in max(0.5, talking + 0.25) }
    }

    /// `pace` says how long to wait after each key, given how long the voice will be talking.
    private func demonstrate(_ keys: [UInt16], pace: (Double) -> Double) {
        let mustStart = state.withLockUnchecked { state in
            hush(&state)
            let now = mach_absolute_time()
            var time = 0.0, mustStart = false
            for key in keys {
                let strokes = [(KeyStroke(key: key, phase: .press), time), (KeyStroke(key: key, phase: .release), time + .random(in: 0.06...0.08))]
                mustStart = push(strokes, at: now, &state) || mustStart
                time += pace(max(0, state.mouth.finishes - Self.seconds(now) - time))
            }
            return mustStart
        }
        if mustStart { queue.async { self.start() } }
    }

    /// Returns whether the speakers need starting. Call with the state locked.
    private func push(_ strokes: [(KeyStroke, delay: Double)], at now: UInt64, _ state: inout State) -> Bool {
        guard let bank = state.bank else { return false }
        for (stroke, delay) in strokes {
            var hits = [state.hand.hit(for: stroke, from: bank)]
            if let voice = state.voice, let words = state.mouth.answer(to: stroke, at: Self.seconds(now) + delay, from: voice) {
                hits.append(words)
            }
            for var hit in hits {
                hit.delay = UInt32(delay * Synth.sampleRate)
                // If the speakers take too long to start, silence is better than a sound that's late. An
                // answer can come a little later.
                hit.expires = now + Self.ticks(milliseconds: hit.isSpeech ? 1000 : 250)
                _ = cl_mixer_push(mixer, hit)
            }
        }
        defer { state.isRunning = true }
        return !state.isRunning
    }

    private static func ticks(milliseconds: UInt64) -> UInt64 {
        milliseconds * 1_000_000 * ticksPerNanosecond.numerator / ticksPerNanosecond.denominator
    }

    private static func seconds(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(ticksPerNanosecond.denominator) / Double(ticksPerNanosecond.numerator) / 1_000_000_000
    }

    private static let ticksPerNanosecond: (numerator: UInt64, denominator: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.denom), UInt64(info.numer))
    }()

    // MARK: Speakers

    private func start() {
        if unit == nil { unit = makeUnit() }
        shortenBuffer()
        guard let unit, AudioOutputUnitStart(unit) == noErr else {
            // No speakers right now. Begin afresh at the next key press.
            unit.map { _ = AudioComponentInstanceDispose($0) }
            unit = nil
            state.withLockUnchecked { $0.isRunning = false }
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + idleSeconds, repeating: 2, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in self?.stopIfIdle() }
        timer.activate()
        idleCheck = timer
    }

    private func stopIfIdle() {
        let quietFrames = UInt64(idleSeconds * Synth.sampleRate)
        // Checked under the same lock that key presses take, so a press either counts here or sees
        // that the speakers are stopped and starts them again.
        let isIdle = state.withLockUnchecked { state in
            guard cl_mixer_quiet_frames(mixer) >= quietFrames else { return false }
            state.isRunning = false
            state.voices = state.voices.filter { $0.value === state.voice } // nothing is playing, so nothing reads the rest
            return true
        }
        guard isIdle, let unit else { return }
        idleCheck?.cancel()
        idleCheck = nil
        AudioOutputUnitStop(unit)
    }

    /// An audio unit that follows the Mac's sound output setting by itself.
    private func makeUnit() -> AudioUnit? {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_DefaultOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        var made: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description),
              AudioComponentInstanceNew(component, &made) == noErr, let unit = made else { return nil }

        var format = AudioStreamBasicDescription(
            mSampleRate: Synth.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2,
            mBitsPerChannel: 32, mReserved: 0)
        var callback = AURenderCallbackStruct(inputProc: cl_mixer_render_callback,
                                              inputProcRefCon: UnsafeMutableRawPointer(mixer))
        guard AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format,
                                   UInt32(MemoryLayout.size(ofValue: format))) == noErr,
              AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                                   UInt32(MemoryLayout.size(ofValue: callback))) == noErr,
              AudioUnitInitialize(unit) == noErr else {
            AudioComponentInstanceDispose(unit)
            return nil
        }
        return unit
    }

    /// Only affects this app; other apps keep their own buffers.
    private func shortenBuffer() {
        guard let unit else { return }
        var frames = Self.bufferFrames
        AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, 4)
    }

    /// For measuring. Runs `body` with the audio unit, making it first if need be, and the mixer.
    package func inspect<Result>(_ body: (AudioUnit, OpaquePointer) -> Result) -> Result? {
        queue.sync {
            if unit == nil { unit = makeUnit() }
            return unit.map { body($0, mixer) }
        }
    }
}
