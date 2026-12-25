import AudioToolbox
import ClatterKit
import ClatterMixer
import Foundation

/// Times the way from a key press to the speakers, at zero volume.
func measureDelay() {
    let player = SoundPlayer(idleSeconds: 1)
    player.setVolume(0)
    player.use(SwitchProfile.all[0])
    let watch = Watch()
    _ = player.inspect { unit, mixer in
        watch.mixer = mixer
        AudioUnitAddRenderNotify(unit, { context, flags, time, _, _, _ in
            let watch = Unmanaged<Watch>.fromOpaque(context).takeUnretainedValue()
            if flags.pointee.contains(.unitRenderAction_PostRender) { watch.rendered(at: time.pointee.mHostTime) }
            return noErr
        }, Unmanaged.passUnretained(watch).toOpaque())
    }

    func press() -> Double? {
        watch.arm()
        let start = mach_absolute_time()
        player.play(KeyStroke(key: UInt16.random(in: 0...30), phase: .press))
        guard watch.heard.wait(timeout: .now() + 2) == .success else { return nil }
        return Double(watch.hostTime &- start) * Watch.millisecondsPerTick
    }
    func show(_ name: String, _ times: [Double?]) {
        let heard = times.compactMap { $0 }.sorted()
        let missed = times.count - heard.count
        guard !heard.isEmpty else { return print("\(name): nothing was played") }
        print(String(format: "%@: typically %.1f ms, at worst %.1f ms%@", name, heard[heard.count / 2], heard.last!,
                     missed > 0 ? " (\(missed) of \(times.count) not played)" : ""))
    }

    let hardware = outputLatency()
    print(String(format: "speakers themselves: %.1f ms on top of the figures below", hardware))
    var cold: [Double?] = []
    for rest in [0.0, 4, 4, 9] {
        Thread.sleep(forTimeInterval: rest)
        cold.append(press())
    }
    show("first key after a pause", cold)

    let warm = (0..<60).map { _ in
        Thread.sleep(forTimeInterval: .random(in: 0.05...0.09))
        return press()
    }
    show("while typing", warm)
}

private final class Watch: @unchecked Sendable {
    static let millisecondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1_000_000
    }()

    var mixer: OpaquePointer!
    let heard = DispatchSemaphore(value: 0)
    private(set) var hostTime: UInt64 = 0
    private var isArmed = false
    private var hits: UInt32 = 0

    func arm() {
        hits = cl_mixer_started_count(mixer)
        isArmed = true
    }

    /// `time` is when the first frame just rendered reaches the hardware.
    func rendered(at time: UInt64) {
        guard isArmed, cl_mixer_started_count(mixer) != hits else { return }
        isArmed = false
        hostTime = time
        heard.signal()
    }
}

/// What the hardware adds after it's been handed a sound, in milliseconds.
private func outputLatency() -> Double {
    func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size: UInt32 = 4
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return value
    }
    let device = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    let stream = read(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
    let frames = read(device, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput)
        + read(stream, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal)
    return Double(frames) / Synth.sampleRate * 1000
}
