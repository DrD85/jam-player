import CoreAudioKit
import CoreMIDI
import Observation
import SwiftUI

// Previous / play / stop / next from a MIDI controller, with MIDI Learn - as in the Mac app (1.2.0). Listens to every
// MIDI source: USB, the network, and Bluetooth MIDI devices once connected (the Bluetooth sheet in the MIDI dialog).
// Defaults: the Nano Cortex Controller's looper mode (footswitch 2 = CC 102 play, 7 = CC 107 previous, 8 = CC 108 next,
// channel 16) and the Nektar CS12's transport (channel 1: Play 49, Stop 48, Rewind 46, Forward 47).
@MainActor @Observable
final class MIDIControl {
    enum Action: String, CaseIterable, Identifiable {
        case prev, play, stop, next
        var id: String { rawValue }
        var label: String { ["prev": "Previous track", "play": "Play / pause", "stop": "Stop", "next": "Next track"][rawValue]! }
    }

    static let defaults: [String: Action] = ["cc:16:102": .play, "cc:16:107": .prev, "cc:16:108": .next]
    static let cs12: [String: Action] = ["cc:1:49": .play, "cc:1:48": .stop, "cc:1:46": .prev, "cc:1:47": .next]

    var map: [String: Action] { didSet { save() } }
    var learning: Action?
    var sources: [String] = []
    var lastKey = ""                  // the last control seen (shown in the dialog)
    @ObservationIgnored var perform: (Action) -> Void = { _ in }
    @ObservationIgnored private var client = MIDIClientRef()
    @ObservationIgnored private var port = MIDIPortRef()
    @ObservationIgnored private var last: [String: Int] = [:]

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: "midiMap") as? [String: String] {
            map = saved.compactMapValues(Action.init(rawValue:))
        } else {
            map = Self.defaults.merging(Self.cs12) { a, _ in a }
        }
    }

    func start() {
        guard client == 0 else { return }
        MIDIClientCreateWithBlock("Jam Player" as CFString, &client) { [weak self] notification in
            if notification.pointee.messageID == .msgSetupChanged { DispatchQueue.main.async { self?.connectAll() } }
        }
        MIDIInputPortCreateWithProtocol(client, "in" as CFString, ._1_0, &port) { [weak self] list, _ in
            // MIDI 1.0 channel voice messages in universal MIDI packets: type 2, one word each
            var messages: [(UInt8, UInt8, UInt8)] = []
            for packet in list.unsafeSequence() {
                let words = MIDIEventPacket.WordCollection(packet)
                for word in words where word >> 28 == 0x2 {
                    messages.append((UInt8((word >> 16) & 0xFF), UInt8((word >> 8) & 0x7F), UInt8(word & 0x7F)))
                }
            }
            guard !messages.isEmpty else { return }
            DispatchQueue.main.async { messages.forEach { self?.handle($0) } }
        }
        connectAll()
    }

    func connectAll() {
        guard port != 0 else { return }
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(i)
            MIDIPortConnectSource(port, source, nil)
            var name: Unmanaged<CFString>?
            if MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &name) == noErr, let name { names.append(name.takeRetainedValue() as String) }
        }
        sources = names
    }

    func key(for action: Action) -> String? { map.first { $0.value == action }?.key }

    func restoreDefaults() {
        map = map.filter { !Set(Self.defaults.values).contains($0.value) }.merging(Self.defaults) { _, b in b }
    }

    static func label(_ key: String) -> String {
        let parts = key.split(separator: ":")
        guard parts.count == 3 else { return key }
        return (parts[0] == "cc" ? "CC " : "Note ") + parts[2] + (parts[1] != "1" ? " · Ch " + parts[1] : "")
    }

    private func handle(_ message: (UInt8, UInt8, UInt8)) {
        let status = message.0 & 0xF0, channel = Int(message.0 & 0x0F) + 1
        let key: String, value: Int
        switch status {
        case 0xB0: key = "cc:\(channel):\(message.1)"; value = Int(message.2)
        case 0x90, 0x80: key = "note:\(channel):\(message.1)"; value = status == 0x90 && message.2 > 0 ? 127 : 0
        default: return
        }
        lastKey = key
        if let action = learning {
            if status != 0xB0 && value == 0 { return }
            var next = map.filter { $0.value != action }
            next[key] = action
            map = next
            learning = nil
            last[key] = value
            return
        }
        let previous = last[key] ?? 0
        last[key] = value
        guard let action = map[key], value >= 64, previous < 64 else { return }   // on the press only
        perform(action)
    }

    private func save() {
        UserDefaults.standard.set(map.mapValues(\.rawValue), forKey: "midiMap")
    }
}

// The system's sheet for connecting Bluetooth MIDI devices (the Nano Cortex Controller, a footswitch).
struct BluetoothMIDISheet: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: CABTMIDICentralViewController())
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}
