import AVFoundation
import ClatterKit
import ClatterMixer

/// Random numbers that come out the same every run, so results can be compared.
struct Repeatable: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

/// A person typing a sentence at an ordinary, slightly uneven pace.
func typing(_ text: String) -> [(seconds: Double, stroke: KeyStroke)] {
    let codes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45,
        "m": 46, " ": 49, "\n": 36,
    ]
    var strokes: [(Double, KeyStroke)] = [], time = 0.15
    var random = Repeatable(state: 42)
    for character in text {
        guard let key = codes[character] else { continue }
        strokes.append((time, KeyStroke(key: key, phase: .press)))
        strokes.append((time + .random(in: 0.065...0.105, using: &random), KeyStroke(key: key, phase: .release)))
        time += .random(in: 0.09...0.19, using: &random) + (character == " " ? 0.05 : 0)
    }
    return strokes.sorted { $0.0 < $1.0 }
}

/// Plays strokes through the same mixer the app uses, but into memory.
func perform(_ strokes: [(seconds: Double, stroke: KeyStroke)], with bank: SoundBank, answeredBy voice: VoiceBank? = nil,
             volume: Float = 1) -> [Float] {
    let mixer = cl_mixer_create()!
    defer { cl_mixer_destroy(mixer) }
    cl_mixer_set_volume(mixer, volume)
    var hand = Hand(), mouth = Mouth(), waiting = strokes[...]
    let rest = voice == nil ? 0.5 : 2.5
    let block = 128, frames = Int((strokes.last!.seconds + rest) * Synth.sampleRate) / block * block
    var out = [Float](repeating: 0, count: frames * 2)
    out.withUnsafeMutableBufferPointer { out in
        for start in stride(from: 0, to: frames, by: block) {
            while let next = waiting.first, next.seconds * Synth.sampleRate < Double(start + block) {
                var hits = [hand.hit(for: next.stroke, from: bank)]
                if let voice, let words = mouth.answer(to: next.stroke, at: next.seconds, from: voice) { hits.append(words) }
                for var hit in hits {
                    hit.delay = UInt32(max(0, next.seconds * Synth.sampleRate - Double(start)))
                    _ = cl_mixer_push(mixer, hit)
                }
                waiting.removeFirst()
            }
            cl_mixer_render(mixer, out.baseAddress! + start * 2, UInt32(block))
        }
    }
    return out
}

/// `voices` is the folder with the app's voices, if they should be heard too.
func export(to folder: URL, voices: URL?) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let sentence = typing("the quick brown fox jumps over the lazy dog\n")
    for profile in SwitchProfile.all {
        try write(perform(sentence, with: SoundBank(profile)), to: folder.appending(path: "\(profile.id).wav"))
    }
    let bank = SoundBank(SwitchProfile.all[0])
    // A sentence, then a few keys slowly, so there's time for whole words: i, g, delete, return, escape, caps lock.
    var conversation = sentence, time = sentence.last!.seconds + 2
    for key: UInt16 in [34, 5, 51, 36, 53, 57] {
        conversation.append((time, KeyStroke(key: key, phase: .press)))
        conversation.append((time + 0.08, KeyStroke(key: key, phase: .release)))
        time += 1.6
    }
    let cast = voices.map(VoiceProfile.all) ?? []
    if let voices, cast.isEmpty { throw Mistake(description: "there are no voices in \(voices.path)") }
    for voice in cast {
        try write(perform(conversation, with: bank, answeredBy: VoiceBank(voice)), to: folder.appending(path: "voice \(voice.id).wav"))
    }
}

private func write(_ samples: [Float], to url: URL) throws {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Synth.sampleRate, channels: 2, interleaved: true)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count / 2))!
    buffer.frameLength = buffer.frameCapacity
    buffer.floatChannelData![0].update(from: samples, count: samples.count)
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Synth.sampleRate,
                                   AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16]
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: true)
    try file.write(from: buffer)
    print("\(url.lastPathComponent): \(samples.count / 2) frames, peak \(samples.map(abs).max()!)")
}
