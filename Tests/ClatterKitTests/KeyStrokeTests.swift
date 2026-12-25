import AppKit
import ClatterKit
import Testing

/// Like the app's key listener, these run off the main thread.
struct KeyStrokeTests {
    private let press = KeyStroke.Phase.press, release = KeyStroke.Phase.release

    private func key(_ key: UInt16, down: Bool, isRepeat: Bool = false) -> [KeyStroke] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)!
        event.type = down ? .keyDown : .keyUp
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return KeyStroke.strokes(in: event, type: event.type)
    }

    private func modifier(_ key: UInt16, held: Int32...) -> [KeyStroke] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true)!
        event.type = .flagsChanged
        event.flags = CGEventFlags(rawValue: held.reduce(0) { $0 | UInt64($1) })
        return KeyStroke.strokes(in: event, type: event.type)
    }

    private func media(_ key: Int32, state: Int32, isRepeat: Bool = false, subtype: Int32 = NX_SUBTYPE_AUX_CONTROL_BUTTONS) -> [KeyStroke] {
        let event = NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            subtype: Int16(subtype), data1: Int(key) << 16 | Int(state) << 8 | (isRepeat ? 1 : 0), data2: -1)!.cgEvent!
        return KeyStroke.strokes(in: event, type: event.type)
    }

    @Test("A key sounds once going down and once coming up, however long it's held")
    func letters() {
        #expect(key(0, down: true) == [KeyStroke(key: 0, phase: press)])
        #expect(key(0, down: true, isRepeat: true) == [])
        #expect(key(0, down: false) == [KeyStroke(key: 0, phase: release)])
    }

    @Test("Left and right shift are told apart, even with both held")
    func shifts() {
        let left = NX_DEVICELSHIFTKEYMASK, right = NX_DEVICERSHIFTKEYMASK
        #expect(modifier(56, held: left) == [KeyStroke(key: 56, phase: press)])
        #expect(modifier(60, held: left, right) == [KeyStroke(key: 60, phase: press)])
        #expect(modifier(56, held: right) == [KeyStroke(key: 56, phase: release)])
        #expect(modifier(60) == [KeyStroke(key: 60, phase: release)])
    }

    @Test("Every modifier sounds both ways", arguments: [
        (59, NX_DEVICELCTLKEYMASK), (62, NX_DEVICERCTLKEYMASK), (58, NX_DEVICELALTKEYMASK), (61, NX_DEVICERALTKEYMASK),
        (55, NX_DEVICELCMDKEYMASK), (54, NX_DEVICERCMDKEYMASK), (63, NX_SECONDARYFNMASK),
    ] as [(UInt16, Int32)])
    func modifiers(key: UInt16, bit: Int32) {
        #expect(modifier(key, held: bit) == [KeyStroke(key: key, phase: press)])
        #expect(modifier(key) == [KeyStroke(key: key, phase: release)])
    }

    @Test("Caps lock only reports being pressed, so it sounds down and up at once")
    func capsLock() {
        let both = [KeyStroke(key: 57, phase: press), KeyStroke(key: 57, phase: release)]
        #expect(modifier(57, held: NX_ALPHASHIFTMASK) == both)
        #expect(modifier(57) == both)
    }

    @Test("Tapping fn doesn't sound a second time for the globe key")
    func globe() {
        #expect(key(179, down: true) == [])
        #expect(key(179, down: false) == [])
    }

    @Test("Volume and playback keys sound like the function keys they're printed on")
    func mediaKeys() {
        #expect(media(NX_KEYTYPE_SOUND_UP, state: NX_KEYDOWN) == [KeyStroke(key: 111, phase: press)])
        #expect(media(NX_KEYTYPE_SOUND_UP, state: NX_KEYDOWN, isRepeat: true) == [])
        #expect(media(NX_KEYTYPE_SOUND_UP, state: NX_KEYUP) == [KeyStroke(key: 111, phase: release)])
        #expect(media(NX_KEYTYPE_PLAY, state: NX_KEYDOWN) == [KeyStroke(key: 100, phase: press)])
    }

    @Test("Other system messages are silent")
    func systemMessages() {
        #expect(media(NX_KEYTYPE_CAPS_LOCK, state: NX_KEYDOWN) == []) // already heard as caps lock
        #expect(media(NX_POWER_KEY, state: NX_KEYDOWN) == [])
        #expect(media(NX_KEYTYPE_PLAY, state: NX_KEYDOWN, subtype: 7) == [])
    }

    @Test("The mouse is silent")
    func mouse() {
        let click = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
        #expect(KeyStroke.strokes(in: click, type: click.type) == [])
    }
}
