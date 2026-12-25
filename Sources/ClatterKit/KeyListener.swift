import CoreGraphics
import Foundation
import IOKit.hid
import os

/// Hears every key on the Mac, whichever app is in front.
///
/// It can only watch: events carry on to their app untouched and can't be changed or held back. macOS
/// requires the user to allow it under Input Monitoring, and hides keys typed into password fields.
public final class KeyListener: @unchecked Sendable {
    /// Whether the user allows it. macOS answers once per launch: a change shows after a restart.
    public static var isAllowed: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// Puts the app in the Input Monitoring list, switched off. Older versions of macOS also ask the
    /// user there and then.
    public static func requestAccess() {
        _ = CGRequestListenEventAccess()
    }

    private struct State {
        var tap: CFMachPort?
        var isWanted = false
    }

    private let onStroke: @Sendable (KeyStroke) -> Void
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// `onStroke` is called on the listener's own thread, so a busy main thread can't delay it. The
    /// listener must live as long as the app once it has been turned on.
    public init(onStroke: @escaping @Sendable (KeyStroke) -> Void) {
        self.onStroke = onStroke
    }

    /// While off, keys don't reach the app at all. Returns whether it worked: turning on fails
    /// without the user's permission.
    public func turn(on: Bool) -> Bool {
        state.withLockUnchecked { state in
            state.isWanted = on
            if on, state.tap == nil { state.tap = makeTap() }
            if let tap = state.tap { CGEvent.tapEnable(tap: tap, enable: on) }
            return (state.tap.map(CGEvent.tapIsEnabled) ?? false) == on
        }
    }

    private func makeTap() -> CFMachPort? {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, KeyStroke.mediaKeyEvent]
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: types.reduce(0) { $0 | 1 << $1.rawValue },
            callback: { _, type, event, listener in
                Unmanaged<KeyListener>.fromOpaque(listener!).takeUnretainedValue().receive(event, type)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }

        nonisolated(unsafe) let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopRun()
        }
        thread.name = "clatter.keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        return tap
    }

    private func receive(_ event: CGEvent, _ type: CGEventType) {
        guard type == .tapDisabledByTimeout || type == .tapDisabledByUserInput else {
            KeyStroke.strokes(in: event, type: type).forEach(onStroke)
            return
        }
        // macOS switches a listener off if it ever seems slow. Carry on, unless it was turned off on
        // purpose. Not at once, because without permission it would be switched off again every time.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [state] in
            state.withLockUnchecked { state in
                if state.isWanted, let tap = state.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            }
        }
    }
}
