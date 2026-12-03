import SwiftUI

// Three layouts, chosen by the hinge of the iPhone Duo (and by the width elsewhere):
// - closed, or a normal iPhone: the phone player (record, title, controls; track list and meter as sheets)
// - half open: the record and the title stand above the fold, the controls and the list / meter lie below it
//   (on its side: left and right of the fold)
// - open flat, or an iPad: the large view - the record and the title, the LUFS meter, the list, the bar
enum Posture: String {
    case phone, half, flat
}

struct RootView: View {
    @Environment(JamModel.self) private var jam
    @Environment(LUFSMeter.self) private var meter
    @State private var hinge: DeviceHinge.Status?
    @State private var meterSheet = UserDefaults.standard.string(forKey: "sheet") == "meter"   // -sheet meter: tests
    // -posture phone|half|flat: for tests and screenshots (the simulator's hinge is set by hand in DeviceHub)
    private let forced = UserDefaults.standard.string(forKey: "posture").flatMap(Posture.init(rawValue:))
    // -frame 669x951: the app drawn at that size (the Duo's inner screen in the simulator), for screenshots elsewhere
    private let frameSize: CGSize? = UserDefaults.standard.string(forKey: "frame").flatMap { text in
        let parts = text.split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }

    var body: some View {
        if let frameSize {
            content
                .frame(width: frameSize.width, height: frameSize.height)
                .clipped()
                .overlay(Rectangle().stroke(Color(hex: 0x2A2E33), lineWidth: 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hex: 0x111111).ignoresSafeArea())
        } else {
            content
        }
    }

    private var content: some View {
        GeometryReader { geo in
            let posture = posture(for: geo.size)
            Group {
                switch posture {
                case .phone: PhoneLayout(meterSheet: $meterSheet)
                case .half: HalfLayout(division: division(geo))
                case .flat: FlatLayout()
                }
            }
            .onAppear { meter.setActive(posture != .phone || meterSheet) }
            .onChange(of: posture) { _, now in meter.setActive(now != .phone || meterSheet) }
            .onChange(of: meterSheet) { _, open in meter.setActive(posture != .phone || open) }
        }
        .background(Theme.bg.ignoresSafeArea())
        .overlay(alignment: .bottom) { NoticeView() }
        .onHingeChange { _, new in hinge = new.hinge?.status }
        .preferredColorScheme(.dark)
    }

    private func posture(for size: CGSize) -> Posture {
        if let forced { return forced }
        switch hinge {
        case .partiallyOpen?: return .half
        case .fullyOpen?: return size.width >= 560 ? .flat : .phone
        default: return min(size.width, size.height) >= 600 ? .flat : .phone
        }
    }

    // where the fold is: the system's division, else (forced, or not reported) the middle with a 40 pt strip
    private func division(_ geo: GeometryProxy) -> CGRect {
        if let region = geo.reservedRegions(kind: .division).first(where: { $0.isActive }) { return region.frame }
        let size = geo.size
        return size.height >= size.width
            ? CGRect(x: 0, y: size.height / 2 - 20, width: size.width, height: 40)
            : CGRect(x: size.width / 2 - 20, y: 0, width: 40, height: size.height)
    }
}

// The top bar: brand, folder, output, MIDI (and in the large views the meter's switch and profile)
struct TopBar: View {
    @Environment(JamModel.self) private var jam
    var compact = false
    var withMeter = false
    @State private var midi = false
    @State private var board = UserDefaults.standard.string(forKey: "sheet") == "board"   // -sheet board: tests
    var body: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {   // the version goes first when there is no room
                Brand(showVersion: !compact)
                Brand(showVersion: false)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if withMeter {
                CompactMeterSwitch().fixedSize()
                ProfileSwitch().fixedSize()   // the brand's version goes first, not the words
                Rectangle().fill(Theme.divider).frame(width: 1, height: 26).padding(.horizontal, 2)
            }
            FolderButton()
            OutputButton().frame(width: 40, height: 40)
            IconButton(symbol: "pianokeys") { midi = true }
            IconButton(symbol: "externaldrive.badge.wifi") { board = true }   // the Nano Board: tracks and loops over Wi-Fi
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .sheet(isPresented: $midi) { MIDISheet().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $board) { BoardSheet().environment(jam).presentationDetents([.large]) }   // (handed on: a sheet shown at the start had none)
    }
}

struct CompactMeterSwitch: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        HStack(spacing: 8) {
            Text("LUFS").font(.plex(11)).tracking(1.4).foregroundStyle(Theme.muted)
            ToggleSwitch(on: meter.on) { Task { await meter.toggle() } }
        }
    }
}

// ---- Closed / a normal iPhone ----

struct PhoneLayout: View {
    @Environment(JamModel.self) private var jam
    @Binding var meterSheet: Bool
    @State private var listSheet = UserDefaults.standard.string(forKey: "sheet") == "list"

    var body: some View {
        VStack(spacing: 0) {
            TopBar(compact: true)
            GeometryReader { geo in
                let disc = min((geo.size.width - 40) / 1.16, geo.size.height - 16, 420)
                Turntable(disc: disc, cover: jam.track.flatMap { jam.covers[$0.id] }, title: jam.track?.name ?? "", folder: jam.folderName,
                          hasTrack: jam.track != nil, spinning: jam.playing, armAngle: jam.armAngle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 12) {
                NowPlaying(titleSize: 22, compact: true)
                Scrub()
                HStack(spacing: 8) {
                    Transport()
                    Spacer(minLength: 4)
                    RepeatButton()
                    IconButton(symbol: "gauge.with.needle", on: meterSheet) { meterSheet = true }
                    IconButton(symbol: "list.bullet", on: listSheet) { listSheet = true }
                }
                Levels()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .ignoresSafeArea(.container, edges: .trailing)   // (the Duo's outer screen keeps a strip on the right free only at the top)
        }
        .sheet(isPresented: $listSheet) {
            VStack(alignment: .leading, spacing: 0) {
                ListHead().padding(16)
                Divider().overlay(Theme.cardBorder)
                TrackList()
            }
            .background(Color(hex: 0x0E1012))
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $meterSheet) {
            MeterPage().presentationDetents([.large]).presentationDragIndicator(.visible)
        }
    }
}

// the whole meter on one page (the phone's sheet; the half-open lower half's "Meter" tab)
struct MeterPage: View {
    var withSource = true
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if withSource { MeterSource().padding(.top, 8) }
                MeterNotice()
                MeterReadout()
                MeterAdvice()
                MeterKinds()
            }
            .padding(14)
        }
        .background(Color(hex: 0x070809))
    }
}

// ---- Half open: the record above the fold, the controls below ----

struct HalfLayout: View {
    let division: CGRect
    @Environment(JamModel.self) private var jam

    var body: some View {
        GeometryReader { geo in
            if division.width >= division.height {   // the hinge across: above and below
                VStack(spacing: 0) {
                    Upper(vertical: false).frame(height: division.minY)
                    FoldStrip(horizontal: true).frame(height: division.height)
                    Lower().frame(height: max(0, geo.size.height - division.maxY))
                }
            } else {                                  // on its side: left and right
                HStack(spacing: 0) {
                    Upper(vertical: true).frame(width: division.minX)
                    FoldStrip(horizontal: false).frame(width: division.width)
                    Lower().frame(width: max(0, geo.size.width - division.maxX))
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    // what stands: the record and the title (and the meter's short form)
    struct Upper: View {
        let vertical: Bool
        @Environment(JamModel.self) private var jam
        var body: some View {
            VStack(spacing: 0) {
                TopBar(compact: vertical, withMeter: false)
                GeometryReader { geo in
                    let layout = vertical
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                        : AnyLayout(HStackLayout(alignment: .center, spacing: 20))
                    let disc = vertical ? min((geo.size.width - 40) / 1.16, geo.size.height * 0.55) : min(geo.size.height - 24, geo.size.width * 0.52 / 1.16)
                    layout {
                        Turntable(disc: disc, cover: jam.track.flatMap { jam.covers[$0.id] }, title: jam.track?.name ?? "", folder: jam.folderName,
                                  hasTrack: jam.track != nil, spinning: jam.playing, armAngle: jam.armAngle)
                            .frame(maxWidth: vertical ? .infinity : nil)
                        VStack(alignment: .leading, spacing: 12) {
                            NowPlaying(titleSize: vertical ? 22 : 26)
                            MeterGlance()
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    // what lies: the controls right under the fold, then the list or the meter
    struct Lower: View {
        @State private var tab = UserDefaults.standard.string(forKey: "tab") ?? "tracks"   // -tab meter|history: tests
        var body: some View {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Transport()
                    Scrub()
                }
                HStack(spacing: 8) {
                    Levels()
                    Spacer(minLength: 0)
                    RepeatButton()
                }
                SegBox(height: 34) {
                    Seg(title: "Tracks", on: tab == "tracks", width: nil, divider: false) { tab = "tracks" }
                    Seg(title: "Meter", on: tab == "meter", width: nil) { tab = "meter" }
                    Seg(title: "History", on: tab == "history", width: nil) { tab = "history" }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    switch tab {
                    case "meter": MeterPage()
                    case "history": MeterHistory()
                    default: TrackList()
                    }
                }
                .frame(maxHeight: .infinity)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.cardBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .background(Color(hex: 0x050607))
        }
    }
}

// the fold itself: nothing on it, just a hint of the hinge
struct FoldStrip: View {
    let horizontal: Bool
    var body: some View {
        ZStack {
            Color.black
            (horizontal ? AnyView(Rectangle().fill(Color(hex: 0x1C1F22)).frame(height: 1)) : AnyView(Rectangle().fill(Color(hex: 0x1C1F22)).frame(width: 1)))
        }
    }
}

// the meter in one line: the suggestion when it is on, else a switch
struct MeterGlance: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        let s = meter.suggestion(meter.loud, Loudness.toDb(meter.peak), meter.target())
        HStack(spacing: 10) {
            ToggleSwitch(on: meter.on) { Task { await meter.toggle() } }
            if meter.on {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(meter.settings.kind.label) · \(meter.settings.profile.label) · target \(db(meter.target()))").font(.plex(11)).foregroundStyle(Theme.muted).lineLimit(1)
                    Text(meter.ready ? (s.ok ? "✓ on target" : "\(db(s.change, signed: true)) dB for the preset") : meter.shortTerm > -70 ? "\(db(meter.shortTerm)) LUFS · playing …" : "play …")
                        .font(.plex(15, bold: true)).foregroundStyle(meter.ready && s.ok ? Theme.green : Theme.text)
                }
            } else {
                Text("LUFS meter off").font(.plex(12.5)).foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.cardBorder, lineWidth: 1))
    }
}

// ---- Open flat / iPad: the large view ----

struct FlatLayout: View {
    @Environment(JamModel.self) private var jam
    @Environment(LUFSMeter.self) private var meter
    @State private var tab = UserDefaults.standard.string(forKey: "tab") == "history" ? "history" : "tracks"
    @State private var steps = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(withMeter: true)
            Divider().overlay(Color(hex: 0x171717))
            VStack(spacing: 14) {
                GeometryReader { geo in
                    let disc = min(geo.size.height - 10, geo.size.width * 0.5 / 1.16, 520)
                    HStack(alignment: .center, spacing: 22) {
                        Turntable(disc: disc, cover: jam.track.flatMap { jam.covers[$0.id] }, title: jam.track?.name ?? "", folder: jam.folderName,
                                  hasTrack: jam.track != nil, spinning: jam.playing, armAngle: jam.armAngle)
                        NowPlaying(titleSize: 26)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minHeight: 220)
                // the meter band
                VStack(spacing: 10) {
                    MeterNotice()
                    if meter.on {
                        HStack(alignment: .top, spacing: 12) {
                            MeterReadout()
                            MeterAdvice()
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            KindStrip()
                            IconButton(symbol: "slider.horizontal.3") { steps = true }
                        }
                    }
                }
                // the list
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        SegBox(height: 30) {
                            Seg(title: "Tracks", on: tab == "tracks", width: nil, divider: false) { tab = "tracks" }
                            Seg(title: "History", on: tab == "history", width: nil) { tab = "history" }
                        }
                        if tab == "tracks" { ListHead() } else { Text("Meter history").font(.plex(15, bold: true)).foregroundStyle(Theme.text) }
                        Spacer()
                        if tab == "history" && !meter.settings.history.isEmpty {
                            Button("Clear") { meter.settings.history = [] }.font(.plex(12)).foregroundStyle(Theme.muted).underline()
                        }
                    }
                    .padding(12)
                    Divider().overlay(Theme.cardBorder)
                    if tab == "tracks" { TrackList() } else { MeterHistory() }
                }
                .frame(minHeight: 160, maxHeight: .infinity)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.cardBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            // the bar
            VStack(spacing: 10) {
                Scrub()
                HStack(spacing: 8) {
                    Transport()
                    Spacer(minLength: 6)
                    Levels()
                    RepeatButton()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Theme.bar)
            .overlay(alignment: .top) { Rectangle().fill(Color(hex: 0x1C1F22)).frame(height: 1) }
        }
        .sheet(isPresented: $steps) { ScrollView { MeterKinds().padding(16) }.presentationDetents([.medium]) }
    }
}

// ---- MIDI ----

struct MIDISheet: View {
    @Environment(MIDIControl.self) private var midi
    @State private var bluetooth = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MIDI control").font(.plex(17, bold: true)).foregroundStyle(Theme.text)
            Text(midi.sources.isEmpty ? "No MIDI controller found. Connect one by USB, or a Bluetooth MIDI device below." : "Connected: " + midi.sources.joined(separator: ", "))
                .font(.plex(13)).foregroundStyle(Color(hex: 0x9AA0A6))
            VStack(spacing: 8) {
                ForEach(MIDIControl.Action.allCases) { action in
                    let key = midi.key(for: action), learning = midi.learning == action
                    HStack(spacing: 10) {
                        Text(action.label).font(.plex(14, bold: true)).foregroundStyle(Theme.text)
                        Spacer()
                        Text(learning ? "press a button …" : key.map(MIDIControl.label) ?? "–").font(.plex(12.5)).foregroundStyle(learning ? Color(hex: 0x7DFA93) : Color(hex: 0x9AA0A6))
                        Button(learning ? "Cancel" : "Learn") { midi.learning = learning ? nil : action }
                            .font(.plex(12.5, bold: true)).foregroundStyle(Theme.text)
                            .padding(.horizontal, 12).frame(height: 30)
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.controlBorder, lineWidth: 1))
                        if key != nil {
                            Button { if let key { midi.map[key] = nil } } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted) }
                        }
                    }
                    .padding(.horizontal, 12).frame(height: 48)
                    .background(Color(hex: 0x0D0F11), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(learning ? Theme.green : Theme.cardBorder, lineWidth: 1))
                }
            }
            HStack(spacing: 12) {
                PrimaryButton(title: "Bluetooth MIDI …", symbol: "dot.radiowaves.left.and.right") { bluetooth = true }
                Button("Controller defaults") { midi.restoreDefaults() }.font(.plex(12.5)).foregroundStyle(Theme.muted).underline()
            }
            Text("Defaults: the Nano Cortex Controller in looper mode (footswitch 2 play, 7 previous, 8 next; CC 102 / 107 / 108 on channel 16) and the Nektar CS12's transport (Play, Stop, Rewind, Forward).")
                .font(.plex(11.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(20)
        .background(Color(hex: 0x111315))
        .sheet(isPresented: $bluetooth) { BluetoothMIDISheet() }
    }
}

struct NoticeView: View {
    @Environment(JamModel.self) private var jam
    var body: some View {
        if let text = jam.notice {
            Text(text).font(.plex(13.5)).foregroundStyle(Theme.text)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Color(red: 28 / 255, green: 31 / 255, blue: 34 / 255).opacity(0.95), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: 0x33383E), lineWidth: 1))
                .padding(.bottom, 90)
                .task(id: text) { try? await Task.sleep(for: .seconds(4)); jam.notice = nil }
        }
    }
}
