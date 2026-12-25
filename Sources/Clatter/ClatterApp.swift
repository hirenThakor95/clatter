import AppKit
import SwiftUI

@main
struct ClatterApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: delegate.model)
        } label: {
            Image(systemName: delegate.model.isPlaying ? "keyboard.fill" : "keyboard")
                .accessibilityLabel("Clatter")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
        // macOS may not report keys typed into the app's own window to the system-wide listener.
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .systemDefined]) { [model] event in
            model.play(event)
            return Self.wouldBeep(event) ? nil : event
        }
        // Whenever the panel or the window comes to the front.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [model] _ in
            MainActor.assumeIsolated { model.refreshOpensAtLogin() }
        }
        // Say hello until everything works, then once more to show that it does.
        if model.needsAccess || model.isFirstTimePlaying { showWindow() }
    }

    /// Opening the app again shows its controls, in case the menu bar has no room for the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    private func showWindow() {
        if window == nil {
            let content = NSHostingController(rootView: PanelView(model: model))
            content.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: content)
            window.title = "Clatter"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Typing to try out a switch shouldn't set off the alert sound, but keys that operate the
    /// controls must still get through.
    private static func wouldBeep(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
        let escape: UInt16 = 53
        let controlKeys: Set<UInt16> = [48, 49, 36, 76, 123, 124, 125, 126] // tab, space, return, enter, arrows
        if event.keyCode == escape { return false }
        return !(NSApp.isFullKeyboardAccessEnabled && controlKeys.contains(event.keyCode))
    }
}
