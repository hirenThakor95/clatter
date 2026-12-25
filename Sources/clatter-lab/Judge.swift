import AVFoundation
import ClatterKit
import CoreMedia
import SoundAnalysis

/// Asks the sound recognizer built into macOS, which was trained on real recordings, what it hears
/// when someone types on each switch.
func judge() throws {
    let sentences = ["the quick brown fox jumps over the lazy dog\n", "we need to finish the report before noon today\n"]
    let right = ["typing", "typing_computer_keyboard", "typewriter", "click"]
    for profile in SwitchProfile.all {
        let bank = SoundBank(profile)
        var heard: [String: Double] = [:]
        for sentence in sentences {
            let guesses = try hear(perform(typing(sentence), with: bank))
            heard.merge(guesses.mapValues { $0 / Double(sentences.count) }) { $0 + $1 }
        }
        func percent(_ label: String) -> String { "\(label) \(Int((heard[label]! * 100).rounded()))%" }
        let wrong = heard.keys.filter { !right.contains($0) }.max { heard[$0]! < heard[$1]! }!
        print(profile.id.padding(toLength: 8, withPad: " ", startingAt: 0),
              right.map(percent).joined(separator: ", "), "| best wrong guess:", percent(wrong))
    }
}

/// Average confidence in each label.
private func hear(_ stereo: [Float]) throws -> [String: Double] {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Synth.sampleRate, channels: 1, interleaved: false)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(stereo.count / 2))!
    buffer.frameLength = buffer.frameCapacity
    // Real recordings are never perfectly silent between keys, so neither is this.
    var random = Repeatable(state: 7), rumble: Float = 0
    for i in 0..<stereo.count / 2 {
        let white = Float.random(in: -1...1, using: &random)
        rumble = 0.97 * rumble + 0.03 * white
        buffer.floatChannelData![0][i] = (stereo[2 * i] + stereo[2 * i + 1]) / 2 + 0.0004 * white + 0.006 * rumble
    }

    let listener = Listener()
    let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
    request.windowDuration = CMTime(seconds: 2, preferredTimescale: 44_100)
    let analyzer = SNAudioStreamAnalyzer(format: format)
    try analyzer.add(request, withObserver: listener)
    analyzer.analyze(buffer, atAudioFramePosition: 0)
    analyzer.completeAnalysis()
    return listener.totals.mapValues { $0 / listener.windows }
}

private final class Listener: NSObject, SNResultsObserving {
    var totals: [String: Double] = [:]
    var windows = 0.0

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        windows += 1
        for guess in result.classifications { totals[guess.identifier, default: 0] += guess.confidence }
    }
}
