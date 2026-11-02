// swift-tools-version: 5.9
// Jam Player for the iPhone (and especially the iPhone Duo): the Mac app's player and LUFS meter as a native app.
// Folded or on a normal iPhone it is a phone player; half folded the record stands above the fold and the controls lie
// below it; opened flat it is the large view with the meter.
import AppleProductTypes
import PackageDescription

let package = Package(
    name: "JamPlayer",
    platforms: [.iOS("27.1")],
    products: [
        .iOSApplication(
            name: "JamPlayer",
            targets: ["AppModule"],
            bundleIdentifier: "de.drd85.JamPlayer",
            teamIdentifier: "2ZV2D5MFR2",
            displayVersion: "1.2.0",
            bundleVersion: "1",
            iconAssetName: "AppIcon",
            accentColorAssetName: "AccentColor",
            supportedDeviceFamilies: [.phone, .pad],
            supportedInterfaceOrientations: [.portrait, .landscapeLeft, .landscapeRight],
            capabilities: [
                .microphone(purposeString: "The LUFS meter listens to the USB audio of your Nano Cortex to measure its loudness. Nothing is recorded."),
                .bluetoothAlways(purposeString: "Jam Player connects to Bluetooth MIDI controllers, such as the Nano Cortex Controller, for previous / play / next.")
            ],
            additionalInfoPlistContentFilePath: "Info-extra.plist"
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "Sources",
            resources: [.process("Resources")]
        )
    ]
)
