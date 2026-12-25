# Clatter

Makes your Mac's keyboard sound like a mechanical one. Clatter sits in the menu bar and plays a sound each time you press a key and again when you let it go, whichever app you're typing in.

Hear all six sounds in 30 seconds. The video starts muted, so unmute it.

https://github.com/user-attachments/assets/6c9bb7ed-3c4a-4443-aeed-ead3907aeae7

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel-light.png" width="300" alt="The Clatter window: an on/off switch, six keyboard sounds to choose from, a volume slider, and a checkbox to open it at login.">
</picture>

## The sounds

| | |
|---|---|
| **Clicky Blue** | Sharp click, bright clack. Like a Cherry MX Blue. |
| **Tactile Brown** | Soft bump, rounded clack. Like a Cherry MX Brown. |
| **Smooth Red** | No click, light and clean. Like a Cherry MX Red. |
| **Deep Thock** | Low, muted and creamy. A greased switch in a heavy, padded case. |
| **Soft Topre** | Cushioned press, hollow pop. Like a Topre keyboard. |
| **Vintage Spring** | Loud snap that rings like metal. Like an IBM Model M. |

None of these are recordings. Clatter makes them on your Mac from a description of what happens inside each switch: which parts hit each other, when, how hard, and how they ring. Neighbouring keys differ a little in pitch, each one is heard from its own place between left and right, big keys rattle, and no two presses are quite the same. Expect the character of each switch rather than an exact copy.

## Install

You need macOS 15 or later, and Xcode or just its command line tools (`xcode-select --install`).

```sh
git clone https://github.com/hirenThakor95/clatter.git
cd clatter
./build.sh install
```

This builds the app, puts it in Applications and opens it. macOS then needs your permission for Clatter to hear the keyboard:

1. Click **Open System Settings** in the Clatter window.
2. Turn on **Clatter** in the Input Monitoring list.
3. When macOS offers to quit and reopen Clatter, accept.

So far it has only been tried on macOS 27.3, on an M1 MacBook Pro.

## Good to know

- **Password fields are silent.** macOS hides those keys from every other app.
- **Bluetooth headphones play the sounds late.** The delay is in the headphones. The Mac's own speakers and wired headphones are fine.
- **Rebuilding asks for the permission again,** unless you have an Apple developer certificate on your Mac.

## Privacy

Clatter has to see key presses to do its job, so it's built to do nothing else with them.

- It runs in the macOS sandbox with no access to the internet or your files. macOS enforces that, not Clatter.
- It can only listen. It can't change keys or hold them back.
- It looks at which key moved, never at what was typed, and stores nothing but your settings.

## Working on it

```sh
swift test -c release
swift run -c release clatter-lab   # lists tools to measure, draw and export the sounds
```

| | |
|---|---|
| [`SwitchProfile.swift`](Sources/ClatterKit/SwitchProfile.swift) | What happens inside each switch. Edit this to change a sound or add one. |
| [`Synth.swift`](Sources/ClatterKit/Synth.swift), [`SoundBank.swift`](Sources/ClatterKit/SoundBank.swift) | Turn that into sounds, matched in loudness so that no key sticks out. |
| [`KeyListener.swift`](Sources/ClatterKit/KeyListener.swift), [`KeyStroke.swift`](Sources/ClatterKit/KeyStroke.swift) | Hear the keyboard. |
| [`SoundPlayer.swift`](Sources/ClatterKit/SoundPlayer.swift), [`mixer.c`](Sources/ClatterMixer/mixer.c) | Play the sounds. On the test Mac's speakers that takes about 12 ms, or 40 ms for the first key after a pause. |
| [`Sources/Clatter`](Sources/Clatter) | The menu bar app. |

## Remove it

Quit Clatter, delete it from Applications, and take it off the Input Monitoring list with the – button.

## License

Clatter is under the [MIT License](LICENSE). Do what you like with it, as long as the copyright notice stays with it.

---

Cherry MX, Topre and IBM Model M belong to their owners. Clatter has nothing to do with them.
