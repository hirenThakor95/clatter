import AppKit

/// A key going down or coming back up. This is all the app ever learns about what is typed: which
/// key moved, never which character it made.
public struct KeyStroke: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        case press
        case release
    }

    public var key: UInt16
    public var phase: Phase

    public init(key: UInt16, phase: Phase) {
        self.key = key
        self.phase = phase
    }
}

extension KeyStroke {
    /// Tapping the fn key can also send this key, to open the emoji picker or whatever else it's set
    /// to do. The tap itself has been heard by then.
    private static let globe: UInt16 = 179

    /// Volume, brightness and playback keys arrive as this event type, which CGEventType leaves out.
    static let mediaKeyEvent = CGEventType(rawValue: UInt32(NX_SYSDEFINED))!

    /// The strokes a keyboard event stands for: usually one, none for events that aren't a key
    /// moving (such as the repeats while a key is held), two for caps lock.
    public static func strokes(in event: CGEvent, type: CGEventType) -> [KeyStroke] {
        let key = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        switch type {
        case .keyDown where key == globe, .keyUp where key == globe:
            return []
        case .keyDown:
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            return isRepeat ? [] : [KeyStroke(key: key, phase: .press)]
        case .keyUp:
            return [KeyStroke(key: key, phase: .release)]
        case .flagsChanged:
            return modifierStrokes(key: key, flags: event.flags.rawValue)
        case mediaKeyEvent:
            return NSEvent(cgEvent: event).flatMap(mediaStroke).map { [$0] } ?? []
        default:
            return []
        }
    }

    /// Shift, command and the like only report that the set of held modifiers changed. The key is
    /// down if its own bit is now set; left and right have separate bits.
    private static func modifierStrokes(key: UInt16, flags: UInt64) -> [KeyStroke] {
        let bit: UInt64
        switch Int(key) {
        case 56: bit = UInt64(NX_DEVICELSHIFTKEYMASK)
        case 60: bit = UInt64(NX_DEVICERSHIFTKEYMASK)
        case 59: bit = UInt64(NX_DEVICELCTLKEYMASK)
        case 62: bit = UInt64(NX_DEVICERCTLKEYMASK)
        case 58: bit = UInt64(NX_DEVICELALTKEYMASK)
        case 61: bit = UInt64(NX_DEVICERALTKEYMASK)
        case 55: bit = UInt64(NX_DEVICELCMDKEYMASK)
        case 54: bit = UInt64(NX_DEVICERCMDKEYMASK)
        case 63: bit = UInt64(NX_SECONDARYFNMASK)
        case 57:
            // Caps lock sends one event each time it's pressed and none when it's let go.
            return [KeyStroke(key: key, phase: .press), KeyStroke(key: key, phase: .release)]
        default: return []
        }
        return [KeyStroke(key: key, phase: flags & bit != 0 ? .press : .release)]
    }

    private static func mediaStroke(_ event: NSEvent) -> KeyStroke? {
        guard event.type == .systemDefined, event.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS,
              let key = functionKeys[Int32(truncatingIfNeeded: event.data1 >> 16)] else { return nil }
        let isRepeat = event.data1 & 1 != 0
        switch (event.data1 >> 8) & 0xFF {
        case Int(NX_KEYDOWN) where !isRepeat: return KeyStroke(key: key, phase: .press)
        case Int(NX_KEYUP): return KeyStroke(key: key, phase: .release)
        default: return nil
        }
    }

    /// Media keys, and the key code of the function key each is printed on. Caps lock and the power
    /// button also report this way and are left out: one is handled above, the other isn't a key.
    private static let functionKeys: [Int32: UInt16] = [
        NX_KEYTYPE_BRIGHTNESS_DOWN: 122, NX_KEYTYPE_BRIGHTNESS_UP: 120,
        NX_KEYTYPE_ILLUMINATION_TOGGLE: 96, NX_KEYTYPE_ILLUMINATION_DOWN: 96,
        NX_KEYTYPE_ILLUMINATION_UP: 97,
        NX_KEYTYPE_PREVIOUS: 98, NX_KEYTYPE_REWIND: 98,
        NX_KEYTYPE_PLAY: 100,
        NX_KEYTYPE_NEXT: 101, NX_KEYTYPE_FAST: 101,
        NX_KEYTYPE_MUTE: 109, NX_KEYTYPE_SOUND_DOWN: 103, NX_KEYTYPE_SOUND_UP: 111,
        NX_KEYTYPE_EJECT: 111,
    ]
}
