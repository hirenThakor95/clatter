import AVFAudio
import ClatterMixer

/// Everything one voice can say, ready to play.
public final class VoiceBank: @unchecked Sendable {
    package struct Clip {
        package let frames: UnsafePointer<Float>
        package let count: Int
        package var seconds: Double { Double(count) / Synth.sampleRate }
    }

    public let profile: VoiceProfile
    package let clips: [VoiceProfile.Cue: [Clip]]
    /// The whole recording, one channel. The clips are stretches of it.
    private let frames: UnsafeMutablePointer<Float>

    /// Reads the whole recording, which takes a moment, so call it off the main thread.
    public init(_ profile: VoiceProfile) throws {
        let file = try AVAudioFile(forReading: profile.recording)
        guard file.processingFormat.sampleRate == Synth.sampleRate, file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: buffer)

        let length = Int(buffer.frameLength), frames = UnsafeMutablePointer<Float>.allocate(capacity: length)
        frames.initialize(from: buffer.floatChannelData![0], count: length)

        self.profile = profile
        self.frames = frames
        clips = profile.script.lines.mapValues { lines in
            lines.compactMap { line in
                let start = Int(line.from * Synth.sampleRate), end = min(length, Int(line.to * Synth.sampleRate))
                guard start >= 0, end - start > 3 else { return nil }
                // The mixer needs true silence at either end, which compression leaves only almost silent.
                frames[start] = 0
                frames[end - 2] = 0
                frames[end - 1] = 0
                return Clip(frames: UnsafePointer(frames + start), count: end - start)
            }
        }
    }

    deinit {
        frames.deallocate()
    }
}

/// Decides whether to answer a key press, and with what.
public struct Mouth {
    private var lastPress = -Double.infinity
    private var lastSpoke = -Double.infinity
    private var saying = VoiceProfile.Cue.quick
    /// When it will have finished what it's saying.
    private(set) var finishes = -Double.infinity
    /// When each clip was last said.
    private var said: [UnsafePointer<Float>: Double] = [:]

    /// Seconds between keys under which there's only time for quick sounds.
    private static let rush = 0.28
    /// Seconds between keys above which there's time for whole words after most of them.
    private static let ease = 0.7
    /// Seconds a quick sound gets before the next one may cut it off. Any less and it's just noise.
    private static let breath = 0.17
    /// Seconds before the same joke may be told again.
    private static let patience = 12.0

    public init() {}

    /// `time` is when the key was pressed, in seconds, counted from anywhere.
    public mutating func answer(to stroke: KeyStroke, at time: Double, from bank: VoiceBank) -> CLHit? {
        guard stroke.phase == .press else { return nil }
        let pause = time - lastPress
        lastPress = time

        var cue = VoiceProfile.Cue(key: stroke.key)
        let hasTime = cue.isLine || pause >= Self.rush
        let isTalkative = cue != .word || Double.random(in: 0..<1) < (pause >= Self.ease ? 0.7 : 0.2)
        if !hasTime || !isTalkative || !bank.clips[cue, default: []].contains(where: { isFresh($0, at: time) }) { cue = .quick }

        if time < finishes {
            if saying == .quick {
                guard cue.isLine || time - lastSpoke >= Self.breath else { return nil }
            } else {
                // Whatever has been started is finished, or typing would cut off every joke halfway.
                // Only another line gets to interrupt, and not by hammering the same key.
                guard cue.isLine, cue != saying else { return nil }
            }
        }
        guard let clip = pick(cue, from: bank, at: time) else { return nil }
        said[clip.frames] = time
        lastSpoke = time
        saying = cue
        finishes = time + clip.seconds

        // From anywhere but the key's own place, which would give away the key.
        let ears = KeySpot.ears(at: .random(in: 0...1))
        return CLHit(frames: clip.frames, frameCount: UInt32(clip.count), delay: 0, expires: 0,
                     left: ears.left, right: ears.right, rate: .random(in: 0.985...1.015), isMono: true, isSpeech: true)
    }

    private func isFresh(_ clip: VoiceBank.Clip, at time: Double) -> Bool {
        time - said[clip.frames, default: -.infinity] >= Self.patience
    }

    private func pick(_ cue: VoiceProfile.Cue, from bank: VoiceBank, at time: Double) -> VoiceBank.Clip? {
        let clips = bank.clips[cue, default: []]
        guard cue == .quick else { return clips.filter { isFresh($0, at: time) }.randomElement() }
        // Any of the half that hasn't been heard for longest.
        let waiting = clips.shuffled().sorted { said[$0.frames, default: -.infinity] < said[$1.frames, default: -.infinity] }
        return waiting.prefix((clips.count + 1) / 2).randomElement()
    }
}
