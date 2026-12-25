// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clatter",
    platforms: [.macOS(.v15)],
    targets: [
        // Mixes key sounds on the audio thread. In C so nothing in it can lock or allocate.
        .target(
            name: "ClatterMixer",
            linkerSettings: [.linkedFramework("AudioToolbox")]
        ),
        // Switch sounds, key listening and playback. No user interface.
        .target(name: "ClatterKit", dependencies: ["ClatterMixer"]),
        // The menu bar app.
        .executableTarget(name: "Clatter", dependencies: ["ClatterKit"]),
        // Developer tool: export sounds, measure them, measure delay, draw the icon.
        .executableTarget(name: "clatter-lab", dependencies: ["ClatterKit", "ClatterMixer"]),
        .testTarget(name: "ClatterKitTests", dependencies: ["ClatterKit", "ClatterMixer"]),
    ]
)
