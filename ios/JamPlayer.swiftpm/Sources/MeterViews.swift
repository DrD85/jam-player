import SwiftUI

// The LUFS meter's parts, as in the Mac app's band: the source line, the readout, the suggestion, the sounds with their
// steps, and the history.

private func meterPos(_ value: Double) -> Double { min(1, max(0, (value - LUFSMeter.floorDb) / -LUFSMeter.floorDb)) }

// on / off, which input and channels, Quiet / Rehearsal
struct MeterSource: View {
    @Environment(LUFSMeter.self) private var meter
    var showProfile = true
    var body: some View {
        ViewThatFits(in: .horizontal) {   // Quiet / Rehearsal on a line of its own when there is no room
            HStack(spacing: 10) {
                source
                Spacer(minLength: 6)
                if showProfile { ProfileSwitch().fixedSize() }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) { source; Spacer(minLength: 0) }
                if showProfile { ProfileSwitch().fixedSize() }
            }
        }
    }

    private var source: some View {
        HStack(spacing: 10) {
            ToggleSwitch(on: meter.on) { Task { await meter.toggle() } }
            VStack(alignment: .leading, spacing: 1) {
                Text("LUFS meter").font(.plex(13, bold: true)).foregroundStyle(Theme.text)
                Text(meter.starting ? "opening the input …" : meter.on ? meter.label : "off").font(.plex(11)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            if meter.on && meter.total > 2 {
                Menu {
                    ForEach(Array(stride(from: 1, through: meter.total, by: 2)), id: \.self) { first in
                        Button(pairText(first)) { Task { await meter.choosePair(first) } }
                    }
                } label: {
                    Text(pairText(meter.first)).font(.plex(12)).foregroundStyle(Theme.text).lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).frame(height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.controlBorder, lineWidth: 1))
                }
            }
        }
    }

    private func pairText(_ first: Int) -> String {
        let pair = first < meter.total ? "\(first) / \(first + 1)" : "\(first)"
        guard meter.isNano else { return pair }
        return pair + (first == 1 ? " · DI" : first == 3 ? " · sound" : "")
    }
}

struct ProfileSwitch: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        SegBox(height: 34) {
            ForEach(LUFSMeter.Profile.allCases) { profile in
                Seg(title: profile.label, on: meter.settings.profile == profile, width: nil, divider: profile != .quiet) { meter.settings.profile = profile }
            }
        }
    }
}

// what the meter needs: an error, the dry channels, not the Nano
struct MeterNotice: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        if let text {
            Text(text).font(.plex(12)).foregroundStyle(meter.error.isEmpty && !meter.dry ? Color(hex: 0x9AA0A6) : Color(hex: 0xFF8C8C))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Color(hex: 0x111315), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(meter.error.isEmpty && !meter.dry ? Color(hex: 0x2C3035) : Color(hex: 0x5A2A26), lineWidth: 1))
        }
    }
    private var text: String? {
        if !meter.error.isEmpty { return meter.error }
        if !meter.on { return "Connect the Nano with a USB-C cable and switch the meter on. It reads the Nano's USB sound (channels 3/4), with LEVEL on the Nano at 10. iOS asks once for the microphone; nothing is recorded." }
        if meter.dry { return "Channels 1/2 of the Nano carry the dry guitar signal (DI). Its sound with capture and effects is on 3 / 4." }
        if !meter.isNano { return "This input does not look like the Nano – plug in the Nano's USB-C cable if the bars show something else." }
        return nil
    }
}

struct MeterReadout: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "LUFS meter · short-term 3 s")
                HStack(alignment: .center, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(meter.shortTerm > -70 ? db(meter.shortTerm) : "–").font(.plex(40, bold: true)).foregroundStyle(Theme.text)
                        Text("LUFS").font(.plex(10)).tracking(1.2).foregroundStyle(Theme.muted)
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 4) {
                        small("Momentary", meter.momentary > -70 ? db(meter.momentary) : "–")
                        small("Integrated", meter.loud.isFinite ? db(meter.loud) : "–")
                        small("Peak", meter.peak > 0 ? db(Loudness.toDb(meter.peak)) + " dBFS" : "–")
                    }
                    if meter.clipping {
                        Text("CLIP").font(.plex(10, bold: true)).tracking(1).foregroundStyle(Color(hex: 0x1A0503))
                            .padding(.horizontal, 8).frame(height: 20).background(Theme.red, in: Capsule())
                    }
                }
                VStack(spacing: 5) {
                    bar("L", meter.peakDb[0], hold: meter.holdDb[0], unit: "dB")
                    bar("R", meter.peakDb[1], hold: meter.holdDb[1], unit: "dB")
                    bar("LOUD", meter.shortTerm, hold: nil, unit: "LUFS", target: meter.target())
                }
                .padding(10)
                .background(Color(hex: 0x0C0D0F), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.cardBorder, lineWidth: 1))
            }
        }
    }

    private func small(_ label: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text(label).font(.plex(11)).foregroundStyle(Color(hex: 0x9AA0A6))
            Text(value).font(.plex(11.5, bold: true)).foregroundStyle(Theme.text)
        }
    }

    private func bar(_ name: String, _ value: Double, hold: Double?, unit: String, target: Double? = nil) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.plex(9)).tracking(1.1).foregroundStyle(Theme.muted).frame(width: 30, alignment: .leading)
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x1D2024))
                    if target == nil {
                        LinearGradient(stops: [.init(color: Theme.green, location: 0), .init(color: Theme.green, location: 0.7), .init(color: Color(hex: 0xF2D14B), location: 0.7),
                                               .init(color: Color(hex: 0xF2D14B), location: 0.9), .init(color: Theme.red, location: 0.9), .init(color: Theme.red, location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                            .mask(alignment: .leading) { Rectangle().frame(width: w * meterPos(value)) }
                    } else {
                        RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x9AA0A6)).frame(width: w * meterPos(value))
                    }
                    if let hold, hold > LUFSMeter.floorDb { Rectangle().fill(Theme.text.opacity(0.9)).frame(width: 2).offset(x: w * meterPos(hold) - 1) }
                    if let target { RoundedRectangle(cornerRadius: 1).fill(Theme.green).frame(width: 2, height: 15).offset(x: w * meterPos(target) - 1) }
                }
            }
            .frame(height: target == nil ? 8 : 6)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text((hold ?? value) > -90 ? db(hold ?? value) : "–").font(.plex(11.5, bold: true)).foregroundStyle(Theme.text)
                Text(unit).font(.plex(9.5)).foregroundStyle(Theme.muted)
            }
            .frame(width: 70, alignment: .trailing)
        }
    }
}

struct MeterAdvice: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        let goal = meter.target()
        let s = meter.suggestion(meter.loud, Loudness.toDb(meter.peak), goal)
        let started = meter.played > 0 && meter.loud.isFinite
        let ready = meter.ready, ok = ready && s.ok
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Suggestion · \(meter.settings.kind.label) · \(meter.settings.profile.label)")
            HStack(alignment: .center, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(!meter.on || meter.dry || !started ? "–" : !ready ? "…" : s.ok ? "✓" : db(s.change, signed: true))
                        .font(.plex(44, bold: true)).foregroundStyle(ok ? Theme.green : ready ? Theme.text : Theme.faint)
                    if ready && !s.ok { Text("dB").font(.plex(10)).tracking(1.2).foregroundStyle(Theme.muted) }
                }
                .fixedSize()
                Text(text(s, started: started, ready: ready)).font(.plex(12.5)).foregroundStyle(Color(hex: 0xE2E4E6)).fixedSize(horizontal: false, vertical: true)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0x1D2024))
                    Capsule().fill(Theme.green).frame(width: geo.size.width * min(1, meter.played / LUFSMeter.minSeconds))
                }
            }
            .frame(height: 4)
            if started && meter.on {
                Text(measured(s, goal: goal, ready: ready)).font(.plex(11.5)).foregroundStyle(s.clips ? Theme.amber : Color(hex: 0x9AA0A6)).fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {   // side by side, or one under the other in a narrow card
                HStack(spacing: 14) { newButton; autoNew }
                VStack(alignment: .leading, spacing: 8) { newButton; autoNew }
            }
            if ready {
                Button("Take \(db(meter.loud)) LUFS as the \(meter.settings.kind.label) target") { meter.takeTarget() }
                    .font(.plex(12)).foregroundStyle(Theme.muted).underline()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(ok ? AnyShapeStyle(LinearGradient(colors: [Color(red: 18 / 255, green: 38 / 255, blue: 26 / 255), Theme.card], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(Theme.card),
                    in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(ok ? Color(hex: 0x1F5A2C) : Theme.cardBorder, lineWidth: 1))
    }

    private var newButton: some View {
        PrimaryButton(title: "New measurement", symbol: "arrow.counterclockwise") { meter.restart(keep: true) }
            .fixedSize()
            .disabled(!meter.on).opacity(meter.on ? 1 : 0.45)
    }

    private var autoNew: some View {
        Toggle(isOn: Binding(get: { meter.settings.autoNew }, set: { meter.settings.autoNew = $0 })) {
            Text("New after a pause").font(.plex(12)).foregroundStyle(Color(hex: 0x9AA0A6)).fixedSize()
        }
        .toggleStyle(CheckToggle())
    }

    private func text(_ s: (change: Double, ok: Bool, clips: Bool, room: Double), started: Bool, ready: Bool) -> String {
        if !meter.on { return "Switch the meter on and play." }
        if meter.dry { return "Channels 1/2 of the Nano are the dry guitar signal – choose 3 / 4 to measure the preset." }
        if !started { return "Play the way you would in the song – chords for a rhythm sound, a line for a lead sound." }
        if !ready { return (s.ok ? "Close to the target" : "So far \(db(s.change, signed: true)) dB") + " – keep playing …" }
        if s.ok { return "On target – this preset can stay as it is." }
        return "Turn the preset \(s.change < 0 ? "down" : "up") by \(db(abs(s.change))) dB: the capture volume in the Capture block (or the level of the last effect), with LEVEL on the Nano at 10."
    }

    private func measured(_ s: (change: Double, ok: Bool, clips: Bool, room: Double), goal: Double, ready: Bool) -> String {
        var text = (ready ? "Measured " : "Measuring – ") + String(format: "%.1f", meter.played) + " s of playing" + (ready ? "" : " of 4")
            + " · integrated \(db(meter.loud)) LUFS · target \(db(goal)) LUFS · peaks up to \(db(Loudness.toDb(meter.peak))) dBFS"
        if s.clips { text += ". Louder by more than \(db(max(0, s.room))) dB the peaks pass −1.0 dBFS on USB – use less gain or more compression, or leave this sound a little quieter." }
        if meter.settings.autoNew && meter.quiet >= LUFSMeter.pauseSeconds { text += " · Paused: the next note starts a new measurement." }
        return text
    }
}

struct CheckToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square").foregroundStyle(configuration.isOn ? Theme.green : Theme.muted)
                configuration.label
            }
        }
        .buttonStyle(.plain)
    }
}

// The five sounds: tap to choose (keys 1-5 on a keyboard), the steps can be typed in
struct MeterKinds: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Eyebrow(text: "Sound and dynamics")
                    Spacer()
                    if !meter.isDefault { Button("Reset") { meter.resetTargets() }.font(.plex(12)).foregroundStyle(Theme.muted).underline() }
                }
                ForEach(Array(LUFSMeter.Kind.allCases.enumerated()), id: \.element) { i, kind in
                    KindRow(kind: kind, number: i + 1)
                }
                Text(meter.settings.profile.text).font(.plex(11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
        }
    }
}

private struct KindRow: View {
    @Environment(LUFSMeter.self) private var meter
    let kind: LUFSMeter.Kind
    let number: Int
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        let selected = meter.settings.kind == kind
        HStack(spacing: 8) {
            HStack {
                Text(kind.label).font(.plex(13, bold: true)).foregroundStyle(Theme.text)
                Spacer()
                Text("\(number)").font(.plex(10)).foregroundStyle(Theme.faint)
            }
            .frame(width: 80)
            TextField("", text: $text)
                .font(.plex(12.5))
                .keyboardType(.numbersAndPunctuation)
                .focused($editing)
                .padding(.horizontal, 6).frame(width: 64, height: 26)
                .background(Color(hex: 0x0C0D0F), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0x33383E), lineWidth: 1))
                .onSubmit { commit() }
                .onChange(of: editing) { _, now in if !now { commit() } }
            Text(kind == .clean ? "LUFS · the quietest sound" : (kind == .lead ? "over Drive" : "over Clean") + " · target \(db(meter.target(kind)))")
                .font(.plex(11)).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: 36)
        .background(selected ? Color(hex: 0x12261A) : Color(hex: 0x15171A), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Theme.green : Color(hex: 0x262A2F), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { meter.settings.kind = kind }
        .onAppear { text = shown }
        .onChange(of: shown) { _, value in if !editing { text = value } }
    }

    private var shown: String {
        kind == .clean ? String(format: "%.1f", meter.settings.base) : String(format: "%+.1f", meter.settings.steps[kind.rawValue] ?? 0)
    }

    private func commit() {
        let value = Double(text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "+", with: ""))
        if let value { meter.setStep(kind, value) }
        text = shown
    }
}

// a short form for the large view: the five sounds as one segmented line (tap to choose)
struct KindStrip: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        SegBox(height: 44) {
            ForEach(LUFSMeter.Kind.allCases) { kind in
                let on = meter.settings.kind == kind
                HStack(spacing: 0) {
                    if kind != .clean { Rectangle().fill(Theme.divider).frame(width: 1) }
                    Button { meter.settings.kind = kind } label: {
                        VStack(spacing: 1) {
                            Text(kind.label).font(.plex(12.5, bold: true))
                            Text(db(meter.target(kind))).font(.plex(10.5)).opacity(0.75)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(on ? Theme.litText : Color(hex: 0xD6D6D6))
                        .background(on ? Theme.lit : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct MeterHistory: View {
    @Environment(LUFSMeter.self) private var meter
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                if meter.settings.history.isEmpty {
                    Text("Finished measurements land here – with “New measurement” or, with “New after a pause”, when you stop and play the next preset. Name them as you go.")
                        .font(.plex(13)).foregroundStyle(Theme.muted).padding(20)
                }
                ForEach(meter.settings.history) { entry in
                    HistoryRow(entry: entry)
                }
            }
            .padding(6)
        }
    }
}

private struct HistoryRow: View {
    @Environment(LUFSMeter.self) private var meter
    let entry: LUFSMeter.Entry
    @State private var name = ""

    var body: some View {
        let s = meter.suggestion(entry.lufs, entry.peak, entry.target)
        HStack(spacing: 8) {
            Text(entry.at.formatted(date: .omitted, time: .shortened)).font(.plex(11.5)).foregroundStyle(Theme.faint).frame(width: 48, alignment: .leading)
            TextField("Preset name", text: $name)
                .font(.plex(13)).foregroundStyle(Theme.text)
                .onSubmit { rename() }
            Text("\(entry.kind.label) · \(entry.profile.label)").font(.plex(12)).foregroundStyle(Color(hex: 0xC8CCD1)).lineLimit(1)
            Text(s.ok ? "✓ on target" : db(s.change, signed: true) + " dB").font(.plex(12.5, bold: true)).foregroundStyle(s.ok ? Theme.green : Theme.text)
                .frame(width: 84, alignment: .trailing)
            Button { meter.settings.history.removeAll { $0.id == entry.id } } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint).frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8).frame(height: 38)
        .onAppear { name = entry.name }
        .onChange(of: name) { _, _ in rename() }
    }

    private func rename() {
        if let i = meter.settings.history.firstIndex(where: { $0.id == entry.id }), meter.settings.history[i].name != name {
            meter.settings.history[i].name = name.trimmingCharacters(in: .whitespaces)
        }
    }
}
