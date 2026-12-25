import Foundation

/// Someone who answers your keys: a recording of everything they can say, and what it's said to.
public struct VoiceProfile: Identifiable, Sendable {
    /// What was pressed, as far as a voice cares.
    package enum Cue: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
        /// Any letter, digit or punctuation mark. The answer never depends on which one, so that nobody
        /// can tell from the voice what is being typed. `quick` is for fast typing and may be cut off by
        /// the next key; `word` is for when there's time to talk.
        case quick, word
        case space, shift, command
        case `return`, delete, escape, tab, caps, left, right, up, down

        package init(key: UInt16) {
            switch key {
            case 49: self = .space
            case 56, 60: self = .shift
            case 54, 55, 58, 59, 61, 62, 63: self = .command // and control, option and fn
            case 36, 76: self = .return
            case 51, 117: self = .delete
            case 53: self = .escape
            case 48: self = .tab
            case 57: self = .caps
            // With home, end, page up and page down, which are the arrows with fn held.
            case 123, 115: self = .left
            case 124, 119: self = .right
            case 126, 116: self = .up
            case 125, 121: self = .down
            default: self = .word
            }
        }

        /// Whether it's always answered with a line of its own, even while typing fast. A line interrupts
        /// whatever is being said.
        package var isLine: Bool {
            switch self {
            case .quick, .word, .space, .shift, .command: false
            default: true
            }
        }
    }

    package struct Line: Codable, Sendable {
        package var says: String
        /// Where it is in the recording, in seconds.
        package var from: Double
        package var to: Double

        package init(says: String, from: Double, to: Double) {
            self.says = says
            self.from = from
            self.to = to
        }
    }

    /// What the .json file next to a recording holds.
    package struct Script: Codable, Sendable {
        package var name: String
        package var summary: String
        package var lines: [Cue: [Line]]

        package init(name: String, summary: String, lines: [Cue: [Line]]) {
            self.name = name
            self.summary = summary
            self.lines = lines
        }
    }

    public let id: String
    public var name: String { script.name }
    public var summary: String { script.summary }
    package let script: Script
    package let recording: URL

    /// Every voice in a folder: a script such as duck.json with its recording, duck.m4a, next to it.
    public static func all(in folder: URL) -> [VoiceProfile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let script = try? JSONDecoder().decode(Script.self, from: Data(contentsOf: file)) else { return nil }
            return VoiceProfile(id: file.deletingPathExtension().lastPathComponent, script: script,
                                recording: file.deletingPathExtension().appendingPathExtension("m4a"))
        }.sorted { $0.name < $1.name }
    }
}
