import AVFoundation
import ClatterKit

/// What a voice is made from: who it is, and which lines each recording holds, in the order they're read
/// with a pause after each. For example:
///
///     { "id": "duck", "name": "Grumpy Duck", "summary": "Wanted bread, got typing",
///       "recordings": [{ "file": "duck.mp3", "lines": [
///           { "at": 0.1, "answers": "quick", "says": "Quack!" },
///           { "at": 0.9, "answers": "return", "says": "Bread, now!" }]}]}
private struct CastList: Decodable {
    struct Recording: Decodable {
        var file: String
        var lines: [Reading]
    }

    struct Reading: Decodable {
        /// Roughly when it starts, in seconds.
        var at: Double
        var answers: VoiceProfile.Cue
        var says: String
    }

    var id: String
    var name: String
    var summary: String
    var recordings: [Recording]
}

struct Mistake: Error, CustomStringConvertible {
    var description: String
}

/// Cuts recordings into lines, evens them out, and writes the two files the app needs.
func makeVoice(from list: URL, in folder: URL) throws {
    let cast = try JSONDecoder().decode(CastList.self, from: Data(contentsOf: list))
    var strip = [Float](repeating: 0, count: Synth.frames(50)), lines: [VoiceProfile.Cue: [VoiceProfile.Line]] = [:]

    for recording in cast.recordings {
        let samples = try mono(URL(filePath: recording.file, relativeTo: list))
        for (reading, stretch) in zip(recording.lines, stretches(in: samples, startingAt: recording.lines.map(\.at))) {
            guard let stretch else { throw Mistake(description: "\(recording.file) is silent at \(reading.at) s") }
            let line = polish(Array(samples[stretch]), isQuick: reading.answers == .quick)
            // A little silence around each line, because compression smears sound out by a few milliseconds.
            func time(_ offset: Double) -> Double { ((Double(strip.count) / Synth.sampleRate + offset) * 10_000).rounded() / 10_000 }
            let from = time(-0.001)
            strip += line.samples
            lines[reading.answers, default: []].append(.init(says: reading.says, from: from, to: time(0.004)))
            strip += [Float](repeating: 0, count: Synth.frames(50))
            print(String(format: "%@  %4.0f ms  %+5.1f dB  peak %.2f  %@", reading.answers.rawValue.padding(toLength: 7, withPad: " ", startingAt: 0),
                         Double(line.samples.count) / Synth.sampleRate * 1000, line.gain, line.samples.map(abs).max()!, reading.says))
        }
    }

    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let format = AVAudioFormat(standardFormatWithSampleRate: Synth.sampleRate, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(strip.count))!
    buffer.frameLength = buffer.frameCapacity
    buffer.floatChannelData![0].update(from: strip, count: strip.count)
    let recording = folder.appending(path: "\(cast.id).m4a")
    try? FileManager.default.removeItem(at: recording)
    let file = try AVAudioFile(forWriting: recording, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Synth.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000,
    ])
    try file.write(from: buffer)
    file.close()

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let script = VoiceProfile.Script(name: cast.name, summary: cast.summary, lines: lines)
    try encoder.encode(script).write(to: folder.appending(path: "\(cast.id).json"))
    print(String(format: "%@: %d lines, %.0f seconds", cast.name, lines.values.map(\.count).reduce(0, +), Double(strip.count) / Synth.sampleRate))
}

/// A sound file as one channel at the app's own sample rate.
private func mono(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let format = AVAudioFormat(standardFormatWithSampleRate: Synth.sampleRate, channels: 1)!
    let read = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: read)
    let length = AVAudioFrameCount(Double(file.length) * Synth.sampleRate / file.processingFormat.sampleRate) + 1024
    let made = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length)!
    var isDone = false, problem: NSError?
    let converter = AVAudioConverter(from: file.processingFormat, to: format)!
    converter.downmix = true // without this it would only keep the left channel
    converter.convert(to: made, error: &problem) { _, status in
        status.pointee = isDone ? .endOfStream : .haveData
        defer { isDone = true }
        return isDone ? nil : read
    }
    if let problem { throw problem }
    return Array(UnsafeBufferPointer(start: made.floatChannelData![0], count: Int(made.frameLength)))
}

/// Loudness of each stretch of `length` frames, in dB.
private func levels(_ samples: ArraySlice<Float>, every length: Int) -> [Double] {
    stride(from: samples.startIndex, to: samples.endIndex - length + 1, by: length).map { start in
        var energy = 1e-12
        for sample in samples[start..<start + length] { energy += Double(sample * sample) }
        return 10 * log10(energy / Double(length))
    }
}

/// Where the lines are: each from the end of a pause close to when it should start, up to the next.
private func stretches(in samples: [Float], startingAt times: [Double]) -> [Range<Int>?] {
    let step = Synth.frames(5), levels = levels(samples[...], every: step), sorted = levels.sorted()
    let silence = max(sorted[sorted.count / 20] + 10, sorted[sorted.count * 98 / 100] - 38)
    var sounds: [Range<Int>] = []
    for (index, level) in levels.enumerated() where level > silence {
        // Anything shorter than 30 ms is a tongue closing, not a pause.
        if let last = sounds.last, index - last.upperBound < 6 {
            sounds[sounds.count - 1] = last.lowerBound..<index + 1
        } else {
            sounds.append(index..<index + 1)
        }
    }
    // The words within a line are closer together than the lines, so look for the longest pause.
    func pause(before sound: Int) -> Int { sounds[sound].lowerBound - (sound == 0 ? 0 : sounds[sound - 1].upperBound) }
    let first = times.map { time in
        sounds.indices.filter { abs(Double(sounds[$0].lowerBound * step) / Synth.sampleRate - time) < 0.25 }
            .max { pause(before: $0) < pause(before: $1) }
    }
    return first.indices.map { line in
        guard let start = first[line] else { return nil }
        let next = first[(line + 1)...].lazy.compactMap { $0 }.first ?? sounds.count
        guard next > start else { return nil }
        return sounds[start].lowerBound * step..<min(samples.count, sounds[next - 1].upperBound * step)
    }
}

/// Trims a line so that it starts at once, and brings it to the same loudness as all the others.
private func polish(_ samples: [Float], isQuick: Bool) -> (samples: [Float], gain: Double) {
    let millisecond = Synth.frames(1), levels = levels(samples[...], every: millisecond), top = levels.max()!
    // A quick one may only get a sixth of a second, so it can't begin with a breath. The others can, and
    // some need to: without its soft start, "splash" becomes "blash".
    let opening = top - (isQuick ? 20 : 26)
    let first = max(0, levels.firstIndex { $0 > opening }! - 3), last = min(levels.count, levels.lastIndex { $0 > top - 40 }! + 12)
    var line = Array(samples[first * millisecond..<min(samples.count, last * millisecond)])

    // Speech lasts longer than the ear needs to judge its loudness, so what counts is its loudest tenth
    // of a second.
    let window = Synth.frames(100)
    var loudest = 0.0
    for start in stride(from: 0, to: max(1, line.count - window), by: window / 4) {
        let stereo = line[start..<min(line.count, start + window)].flatMap { [Double($0), Double($0)] }
        loudest = max(loudest, Loudness.energy(stereo))
    }
    let peak = Double(line.map(abs).max()!)
    let gain = min(Synth.gain(voiceLoudness - 10 * log10(loudest)), 0.9 / peak)

    let rise = Synth.frames(2), fall = min(line.count, Synth.frames(15))
    for index in line.indices {
        let ease = min(1, Double(index) / Double(rise), Double(line.count - 1 - index) / Double(fall))
        line[index] *= Float(gain * ease)
    }
    return (line, 20 * log10(gain))
}

/// dB, on the scale on which `SoundBank` makes a key press 6 dB loud. Any less and typing drowns out some of
/// the words; more doesn't save any.
private let voiceLoudness = 9.0
