import ClatterKit
import ClatterMixer
import Foundation
import Testing

/// The voices that come with the app.
enum Voices {
    static let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../App/Voices")
    static let all = VoiceProfile.all(in: folder)
    static let banks = all.map { try! VoiceBank($0) }
}

struct VoiceTests {
    typealias Cue = VoiceProfile.Cue

    private func samples(_ clip: VoiceBank.Clip) -> [Float] {
        Array(UnsafeBufferPointer(start: clip.frames, count: clip.count))
    }

    @Test("Finds the voices, and skips what isn't one")
    func folder() throws {
        #expect(Voices.all.map(\.name) == ["Drill Sergeant", "Grumpy Duck", "Ouch!", "Sweet Whisper"])
        #expect(VoiceProfile.all(in: URL(filePath: "/nowhere")).isEmpty)

        let folder = FileManager.default.temporaryDirectory.appending(path: "clatter-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("{}".utf8).write(to: folder.appending(path: "broken.json"))
        try FileManager.default.copyItem(at: Voices.folder.appending(path: "duck.json"), to: folder.appending(path: "silent.json"))
        let found = VoiceProfile.all(in: folder)
        #expect(found.map(\.id) == ["silent"])
        #expect(throws: (any Error).self, "there's no recording") { try VoiceBank(found[0]) }
    }

    @Test("Every voice has an answer to every key, and plenty of them for letters", arguments: Voices.banks)
    func isComplete(bank: VoiceBank) {
        for cue in Cue.allCases {
            #expect(bank.clips[cue]?.count == bank.profile.script.lines[cue]?.count, "\(cue)")
            #expect((bank.clips[cue]?.count ?? 0) >= 1, "\(cue)")
        }
        #expect(bank.clips[.quick]!.count >= 12 && bank.clips[.word]!.count >= 10)
    }

    @Test("Words start at once, all equally loud, and end in silence", arguments: Voices.banks)
    func shape(bank: VoiceBank) {
        for (cue, clips) in bank.clips {
            for (clip, line) in zip(clips, bank.profile.script.lines[cue]!) {
                let sizes = samples(clip).map(abs), peak = sizes.max()!
                #expect(peak < 0.95, "\(line.says)")
                #expect(sizes.first! == 0 && sizes.suffix(2).max()! == 0, "the mixer needs silence here")
                #expect(sizes.suffix(Synth.frames(3)).max()! < 0.003, "\(line.says) stops short")
                // Some words need their soft start, but there's no time for that while typing fast.
                #expect(sizes.prefix(Synth.frames(cue == .quick ? 45 : 200)).max()! > peak / 10, "\(line.says) starts late")

                let window = Synth.frames(100)
                let loudest = stride(from: 0, to: max(1, clip.count - window), by: window / 4).map { start in
                    Loudness.energy(samples(clip)[start..<min(clip.count, start + window)].flatMap { [Double($0), Double($0)] })
                }.max()!
                #expect(abs(10 * log10(loudest) - 9) < 1, "\(line.says)")
            }
        }
    }

    // MARK: Answering

    @Test("Can't tell letters, digits and punctuation apart")
    func secrecy() {
        let special: Set<UInt16> = [36, 48, 49, 51, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 76, 115, 116, 117, 119, 121, 123, 124, 125, 126]
        for key in UInt16(0)...127 { #expect((Cue(key: key) == .word) == !special.contains(key), "\(key)") }
    }

    @Test("Answers when a key goes down, and not from the key's own side, which would give it away")
    func answers() throws {
        #expect(Talker().answer(0, .release, at: 0) == nil)
        for key: UInt16 in [0, 35] { // A on the left, P on the right
            let hits = try (0..<200).map { _ in try #require(Talker().answer(key, at: 0)).hit }
            #expect(hits.allSatisfy { $0.isMono && $0.isSpeech })
            let left = hits.count { $0.left > $0.right }
            #expect(left > 50 && left < 150)
        }
    }

    @Test("Only makes quick sounds while someone types fast, and gives each a moment")
    func fastTyping() {
        let talker = Talker()
        _ = talker.answer(1, at: 0)
        var last = 0.0
        for index in 1..<500 {
            let time = Double(index) * 0.06
            guard let answer = talker.answer(index % 6 == 0 ? 49 : 2, at: time) else { continue }
            #expect(answer.cue == .quick)
            #expect(time - last > 0.169 || time - last >= length(of: answer), "nobody can talk that fast")
            last = time
        }
        #expect(last > 29)
    }

    @Test("Finishes every sentence it starts, however slowly someone types", arguments: [0.3, 0.45, 0.8, 1.2])
    func slowTyping(pace: Double) {
        let talker = Talker()
        var finishes = 0.0, said: [Cue: Int] = [:]
        for index in 0..<600 {
            let time = Double(index) * pace
            guard let answer = talker.answer(index % 7 == 6 ? 49 : 2, at: time) else { continue }
            #expect(time >= finishes, "it interrupts itself")
            finishes = answer.cue == .quick ? 0 : time + length(of: answer)
            said[answer.cue, default: 0] += 1
        }
        // Words are for when there's time, but even then not all the time.
        #expect(said[.word]! > 25 && said[.quick]! > 25)
        #expect(Set(said.keys) == [.quick, .word, .space])
    }

    private func length(of answer: (hit: CLHit, cue: Cue)) -> Double { Double(answer.hit.frameCount) / Synth.sampleRate }

    @Test("Letters don't cut off a line, nor does the same key, but another line does")
    func lines() throws {
        let talker = Talker(), answer = try #require(talker.answer(36, at: 0)), end = length(of: answer)
        #expect(answer.cue == .return)
        for (index, time) in stride(from: 0.05, to: end - 0.02, by: 0.05).enumerated() { #expect(talker.answer([3, 36, 49][index % 3], at: time) == nil) }
        #expect(talker.answer(51, at: end - 0.01)?.cue == .delete)

        #expect(talker.answer(2, at: 10) != nil)
        #expect(talker.answer(53, at: 10.05)?.cue == .escape, "a line doesn't wait for a word")
    }

    @Test("Doesn't tell the same joke twice within twelve seconds, and says something quick instead")
    func jokes() throws {
        let talker = Talker()
        #expect(talker.answer(125, at: 0)?.cue == .down)
        for time in stride(from: 1.5, to: 12, by: 0.5) { #expect(talker.answer(125, at: time)?.cue == .quick) }
        #expect(talker.answer(125, at: 12.5)?.cue == .down)

        // Not even to cut in on another line.
        #expect(talker.answer(36, at: 13.5)?.cue == .return)
        #expect(talker.answer(125, at: 13.6) == nil)

        var told: [UnsafePointer<Float>: Double] = [:], quick: [UnsafePointer<Float>] = []
        for index in 0..<400 {
            let time = 100 + Double(index) * 2.5, answer = try #require(talker.answer(51, at: time))
            if answer.cue == .quick { quick.append(answer.hit.frames); continue }
            #expect(time - told[answer.hit.frames, default: 0] >= 12)
            told[answer.hit.frames] = time
        }
        #expect(told.count == Voices.banks[0].clips[.delete]!.count)
        // Quick sounds have to come back sooner, but not before half of the others have had their turn.
        let half = Voices.banks[0].clips[.quick]!.count / 2 - 1
        for index in quick.indices { #expect(!quick[max(0, index - half)..<index].contains(quick[index])) }
    }
}

/// Someone to press keys at. A class, because #expect can't call anything that changes a value.
private final class Talker {
    private var mouth = Mouth()
    private let bank = Voices.banks[0]

    func answer(_ key: UInt16, _ phase: KeyStroke.Phase = .press, at time: Double) -> (hit: CLHit, cue: VoiceProfile.Cue)? {
        guard let hit = mouth.answer(to: KeyStroke(key: key, phase: phase), at: time, from: bank) else { return nil }
        return (hit, bank.clips.first { $0.value.contains { $0.frames == hit.frames } }!.key)
    }
}
