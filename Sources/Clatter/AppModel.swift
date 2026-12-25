import AppKit
import ClatterKit
import Observation
import ServiceManagement

/// The app's settings, and the wiring from keyboard to speakers.
@MainActor
@Observable
final class AppModel {
    var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: "isOn")
            if !isOn { player.hush() }
            updateListening()
        }
    }

    /// 0 to 1.
    var volume: Double {
        didSet {
            defaults.set(volume, forKey: "volume")
            player.setVolume(volume)
        }
    }

    private(set) var profile: SwitchProfile
    /// Who answers the keys, if anyone.
    private(set) var voice: VoiceProfile?
    /// Empty when the app is run without being built into a bundle.
    let voices = Bundle.main.resourceURL.map { VoiceProfile.all(in: $0.appending(path: "Voices")) } ?? []
    private(set) var needsAccess = false
    /// The user has been sent to System Settings, so extra help is in order if that didn't do it.
    private(set) var hasAskedForAccess = false
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled

    var isPlaying: Bool { isOn && !needsAccess }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let player = SoundPlayer()
    @ObservationIgnored private let listener: KeyListener
    /// One at a time and in order, so the switch picked last is the one that ends up in use.
    @ObservationIgnored private let preparation = DispatchQueue(label: "clatter.prepare", qos: .userInitiated)
    @ObservationIgnored private var activity: NSObjectProtocol?

    init() {
        defaults.register(defaults: ["isOn": true, "volume": 0.6])
        isOn = defaults.bool(forKey: "isOn")
        volume = defaults.double(forKey: "volume")
        let saved = defaults.string(forKey: "switch")
        profile = SwitchProfile.all.first { $0.id == saved } ?? SwitchProfile.all[0]
        let savedVoice = defaults.string(forKey: "voice")
        voice = voices.first { $0.id == savedVoice }
        listener = KeyListener { [player] stroke in player.play(stroke) }
    }

    func start() {
        player.setVolume(volume)
        preparation.async { [player, profile, voice] in
            player.use(profile)
            player.use(voice)
        }
        needsAccess = !KeyListener.isAllowed
        updateListening()
    }

    /// True once, the first time the app starts with permission.
    var isFirstTimePlaying: Bool {
        guard !needsAccess, !defaults.bool(forKey: "hasPlayed") else { return false }
        defaults.set(true, forKey: "hasPlayed")
        return true
    }

    // MARK: Sounds

    /// Switches to a sound and lets the user hear it.
    func select(_ profile: SwitchProfile) {
        self.profile = profile
        defaults.set(profile.id, forKey: "switch")
        preparation.async { [player] in
            player.use(profile)
            player.demonstrate()
        }
    }

    /// Switches to a voice and lets the user hear it, or stops the talking at once.
    func select(_ voice: VoiceProfile?) {
        self.voice = voice
        defaults.set(voice?.id, forKey: "voice")
        preparation.async { [player] in
            player.use(voice)
            if voice != nil { player.demonstrateVoice() }
        }
    }

    func demonstrateVolume() {
        player.demonstrate([38])
    }

    /// Plays a key typed into the app's own window.
    func play(_ event: NSEvent) {
        guard isOn, let event = event.cgEvent else { return }
        KeyStroke.strokes(in: event, type: event.type).forEach(player.play)
    }

    private func updateListening() {
        if !listener.turn(on: isPlaying) { needsAccess = true }
        // Otherwise macOS slows down apps it thinks nobody is using, and sounds would lag.
        if isPlaying, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Playing key sounds")
        } else if !isPlaying, let ending = activity {
            ProcessInfo.processInfo.endActivity(ending)
            activity = nil
        }
    }

    // MARK: Permission

    /// Takes the user to the switch that lets Clatter hear keys. macOS then offers to reopen the app.
    func askForAccess() {
        KeyListener.requestAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
        hasAskedForAccess = true
    }

    /// For when the user turned down that offer: macOS doesn't tell a running app that it got permission.
    func restart() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    // MARK: Login

    func setOpensAtLogin(_ opens: Bool) {
        try? opens ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        // Show what macOS says, not what was asked for: it can refuse.
        refreshOpensAtLogin()
    }

    /// The user can change this in System Settings too.
    func refreshOpensAtLogin() {
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
