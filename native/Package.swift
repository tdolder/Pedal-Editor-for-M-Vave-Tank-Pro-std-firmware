// swift-tools-version:5.7
import PackageDescription

// TankCore has no screens and no Apple-only code, so it also builds on Linux and can be reused on iPad and iPhone.
var targets: [Target] = [
    .target(name: "TankCore"),
    .target(name: "TankSim", dependencies: ["TankCore"]),
    .executableTarget(name: "CoreCheck", dependencies: ["TankCore", "TankSim"]),
]
#if os(macOS)
targets += [
    .target(name: "TankMIDI", dependencies: ["TankCore"]),
    .target(name: "TankUI", dependencies: ["TankCore"]),
    .executableTarget(name: "MIDICheck", dependencies: ["TankCore", "TankMIDI", "TankSim"]),
    .executableTarget(name: "Pictures", dependencies: ["TankCore", "TankSim", "TankUI"]),
    .executableTarget(name: "PedalEditorNative", dependencies: ["TankCore", "TankMIDI", "TankUI"]),
]
#endif
let package = Package(name: "PedalEditorNative", platforms: [.macOS(.v13), .iOS(.v16)], targets: targets)
