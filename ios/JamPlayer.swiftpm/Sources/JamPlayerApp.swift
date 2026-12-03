import SwiftUI

// Jam Player for the iPhone. Launch arguments for tests and screenshots (Xcode scheme or `simctl launch`):
//   -folder <path>        open this folder (relative: in the app's own folder) instead of the one of last time
//   -autoplay YES         start playing      -silent YES   play without sound
//   -posture phone|half|flat                 the layout, whatever the hinge says
//   -meterTest YES        the LUFS meter on a test tone (1 kHz, -20 dBFS on "channels 3/4"), no microphone
//   -sheet meter|list|board   -tab meter|history   -boardTab loops     open that sheet / tab at the start
//   -snapshot 669x951     save a picture of the app at that size (Snapshot.swift), -frame 669x951 draw it at that size
@main
struct JamPlayerApp: App {
    @State private var jam: JamModel
    @State private var meter = LUFSMeter()
    @State private var midi = MIDIControl()

    init() {
        Theme.registerFonts()
        _jam = State(initialValue: JamModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(jam)
                .environment(meter)
                .environment(midi)
                .task {
                    midi.perform = { [jam] action in
                        switch action {
                        case .play: jam.playPause()
                        case .stop: jam.stop()
                        case .prev: jam.step(-1)
                        case .next: jam.step(1)
                        }
                    }
                    midi.start()
                    jam.reopenLastFolder()
                    Snapshot.takeIfAsked(jam: jam, meter: meter, midi: midi)
                }
        }
    }
}
