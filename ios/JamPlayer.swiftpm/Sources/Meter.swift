import AVFoundation
import Observation
import SwiftUI

// The LUFS meter (LUFS Meter 1.1.0, as in the Mac app): measures the Nano's USB sound and suggests by how many dB the
// preset that is played should change. On the iPhone the Nano Cortex arrives over USB-C with all four channels; the
// meter takes 3/4 (the sound with capture and effects; 1/2 is the dry DI), with LEVEL on the Nano at 10.
// Targets: the level of Clean (the quietest sound) + the step of the sound (Edge +1.5, Drive +3, Fuzz +3, Lead +3 over
// Drive) + the profile's correction (at equal LUFS the mid-heavy sounds seem louder, more so at low volume; ISO 226,
// lufs-meter/Lautheit-Untersuchung.md).
@MainActor @Observable
final class LUFSMeter {
    enum Kind: String, CaseIterable, Identifiable, Codable {
        case clean, edge, drive, fuzz, lead
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
    }
    enum Profile: String, CaseIterable, Identifiable, Codable {
        case quiet, rehearsal
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var text: String {
            self == .quiet
                ? "Quiet – at home, about 60–75 dB at your ears. At low volume the ear hears little bass, so the mid-heavy sounds seem louder than their LUFS: Drive and Lead get 2 dB less, Fuzz 1 dB, Edge 0.5 dB less than their steps say."
                : "Rehearsal – with the band, about 95–105 dB at your ears. The ear is flatter at high volume: Edge, Drive, Fuzz and Lead get only 0.5 dB less than their steps say."
        }
    }
    struct Entry: Codable, Identifiable {
        var id = UUID()
        var at: Date
        var kind: Kind
        var profile: Profile
        var lufs: Double
        var target: Double
        var peak: Double
        var name: String
    }
    struct Settings: Codable {
        var kind = Kind.drive
        var profile = Profile.rehearsal
        var base = defaultBase
        var steps = defaultSteps
        var autoNew = true
        var history: [Entry] = []
        var pairs: [String: Int] = [:]
        var on = false        // on the iPhone the meter waits until it is switched on (the first time iOS asks for the microphone)
    }

    nonisolated static let defaultBase = -20.0
    nonisolated static let defaultSteps: [String: Double] = ["edge": 1.5, "drive": 3, "fuzz": 3, "lead": 3]
    nonisolated static let correction: [Profile: [Kind: Double]] = [
        .quiet: [.clean: 0, .edge: -0.5, .drive: -2, .fuzz: -1, .lead: -2],
        .rehearsal: [.clean: 0, .edge: -0.5, .drive: -0.5, .fuzz: -0.5, .lead: -0.5]
    ]
    nonisolated static let tolerance = 0.5        // LU around the target that count as on target
    nonisolated static let playLUFS = -50.0       // louder than this counts as playing
    nonisolated static let minSeconds = 4.0       // of played signal before the suggestion counts
    nonisolated static let pauseSeconds = 3.0     // without playing: the next note starts a new measurement (if chosen)
    nonisolated static let ceilingDb = -1.0       // the peaks should stay below it
    nonisolated static let floorDb = -60.0

    var settings: Settings { didSet { save() } }
    // the input
    var on = false
    var starting = false
    var label = ""
    var total = 0
    var first = 1
    var error = ""
    var dry: Bool { on && label.range(of: #"nano\s*cortex|neural\s*dsp"#, options: [.regularExpression, .caseInsensitive]) != nil && first < 3 }
    var isNano: Bool { label.range(of: #"nano\s*cortex|neural\s*dsp"#, options: [.regularExpression, .caseInsensitive]) != nil }
    // what is shown
    var peakDb: [Double] = [-.infinity, -.infinity]
    var holdDb: [Double] = [-.infinity, -.infinity]
    var shortTerm = -Double.infinity
    var momentary = -Double.infinity
    var clipping = false
    // the measurement
    var loud = -Double.infinity
    var played = 0.0
    var peak = 0.0
    var quiet = 0.0

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var tone: Timer?
    @ObservationIgnored private var holdAt = [Date.distantPast, Date.distantPast]
    @ObservationIgnored private var clipAt = Date.distantPast
    @ObservationIgnored private var energy = 0.0
    @ObservationIgnored private var frames = 0
    @ObservationIgnored private var blockPeak = 0.0
    @ObservationIgnored private var recent: [(e: Double, s: Double)] = []     // the last 30 blocks: short-term
    @ObservationIgnored private var blocks: [Double] = []                     // the measurement's played blocks
    @ObservationIgnored private var active = true                             // false while the mini player / folded phone hides it
    @ObservationIgnored private let testTone = UserDefaults.standard.bool(forKey: "meterTest")
    var onRouteChange: (() -> Void)?

    init() {
        if let data = UserDefaults.standard.data(forKey: "lufsMeter"), let saved = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = saved
        } else {
            settings = Settings()
        }
        if testTone { settings.on = true }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "lufsMeter") }
    }

    // ---- Targets ----

    func step(_ kind: Kind) -> Double { kind == .clean ? 0 : kind == .lead ? (settings.steps["drive"] ?? 3) + (settings.steps["lead"] ?? 3) : settings.steps[kind.rawValue] ?? 0 }
    func target(_ kind: Kind? = nil, _ profile: Profile? = nil) -> Double {
        let k = kind ?? settings.kind, p = profile ?? settings.profile
        return ((settings.base + step(k) + (Self.correction[p]?[k] ?? 0)) * 10).rounded() / 10
    }
    var isDefault: Bool { settings.base == Self.defaultBase && settings.steps == Self.defaultSteps }

    // The change for the preset: target minus what was measured, and where the peaks would land
    func suggestion(_ loud: Double, _ peakDb: Double, _ goal: Double) -> (change: Double, ok: Bool, clips: Bool, room: Double) {
        let change = ((goal - loud) * 10).rounded() / 10
        let room = Self.ceilingDb - peakDb
        return (change, abs(change) <= Self.tolerance, change > 0 && change > room, room)
    }
    var ready: Bool { played >= Self.minSeconds && loud.isFinite }

    // The measured loudness becomes the target of its kind: the level of Clean moves, the steps stay.
    func takeTarget() {
        guard loud.isFinite else { return }
        settings.base = (min(-8, max(-40, settings.base + loud - target())) * 10).rounded() / 10
    }

    func resetTargets() {
        settings.base = Self.defaultBase
        settings.steps = Self.defaultSteps
    }

    func setStep(_ kind: Kind, _ value: Double) {
        if kind == .clean { settings.base = (min(-8, max(-40, value)) * 10).rounded() / 10 }
        else { settings.steps[kind.rawValue] = (min(12, max(-12, value)) * 10).rounded() / 10 }
    }

    // ---- The input ----

    // shown (large view, half folded) or hidden (folded phone without the meter page): only then does it listen
    func setActive(_ value: Bool) {
        active = value
        if !value { if on { stopInput() } }
        else if settings.on && !on && !starting { Task { await start() } }
    }

    func toggle() async {
        if on { settings.on = false; stopInput(); restart(keep: false) }
        else { settings.on = true; await start() }
    }

    func start() async {
        guard !starting else { return }
        starting = true
        error = ""
        defer { starting = false }
        if testTone { startTestTone(); return }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "The microphone was not allowed. Allow it for Jam Player under Settings > Privacy & Security > Microphone."
            return
        }
        let session = AVAudioSession.sharedInstance()
        do {
            // play and measure at the same time; the tracks stay on the speaker (or the Nano), not the earpiece
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
            try? session.setPreferredInputNumberOfChannels(session.maximumInputNumberOfChannels)
        } catch {
            self.error = "The audio input did not open: \(error.localizedDescription)"
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0 else { error = "This iPhone has no audio input right now."; return }
        label = session.currentRoute.inputs.first?.portName ?? "Audio input"
        total = Int(format.channelCount)
        first = pairFor(label, total)
        let measured = first < total ? 2 : 1
        let weighting = Weighting(rate: format.sampleRate, channels: measured)
        let firstIndex = first - 1
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            var peaks = [Double](repeating: 0, count: measured)
            var sum = 0.0
            for c in 0..<measured {
                let samples = data[firstIndex + c]
                var p = 0.0
                for i in 0..<n {
                    let x = Double(samples[i])
                    p = max(p, abs(x))
                    let z = weighting.process(c, x)
                    sum += z * z
                }
                peaks[c] = p
            }
            let rate = buffer.format.sampleRate
            DispatchQueue.main.async { self?.feed(peaks, sum, n, rate) }
        }
        do {
            try engine.start()
        } catch {
            self.error = "The audio input did not open: \(error.localizedDescription)"
            input.removeTap(onBus: 0)
            return
        }
        on = true
        restart(keep: false)
    }

    func choosePair(_ value: Int) async {
        settings.pairs[label] = value
        stopInput()
        await start()
    }

    func stopInput() {
        tone?.invalidate()
        tone = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        if on && !testTone {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        }
        on = false
        peakDb = [-.infinity, -.infinity]
        holdDb = [-.infinity, -.infinity]
        shortTerm = -.infinity
        momentary = -.infinity
        recent = []
        energy = 0; frames = 0; blockPeak = 0
    }

    // the pair chosen for this input before, else 3/4 on the Nano, else 1/2
    private func pairFor(_ label: String, _ total: Int) -> Int {
        if let stored = settings.pairs[label], stored >= 1, stored <= total, stored % 2 == 1 { return stored }
        return label.range(of: #"nano\s*cortex|neural\s*dsp"#, options: [.regularExpression, .caseInsensitive]) != nil && total >= 4 ? 3 : 1
    }

    // -meterTest YES: 1 kHz at -20 dBFS on channels 3/4 (half of that on 1/2) of a "Nano" with four channels - the Mac
    // helper's self-test, for the simulator and screenshots; no microphone is opened.
    private func startTestTone() {
        label = "Nano Cortex (test tone)"
        total = 4
        first = pairFor(label, total)
        let amplitude = first >= 3 ? 0.1 : 0.05
        let rate = 48_000.0
        let weighting = Weighting(rate: rate, channels: 2)
        var phase = 0.0
        tone = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] _ in
            var sum = 0.0, p = 0.0
            for _ in 0..<480 {
                let x = amplitude * sin(phase)
                phase += 2 * Double.pi * 1000 / rate
                p = max(p, abs(x))
                for c in 0..<2 { let z = weighting.process(c, x); sum += z * z }
            }
            MainActor.assumeIsolated { self?.feed([p, p], sum, 480, rate) }
        }
        on = true
        restart(keep: false)
    }

    // ---- New samples: peaks of the measured channels, the K-weighted squares of all of them, how many frames ----

    private func feed(_ peaks: [Double], _ e: Double, _ n: Int, _ rate: Double) {
        guard on, n > 0 else { return }
        let now = Date()
        let fall = 26 * Double(n) / rate   // the bars fall with 26 dB per second
        for ch in 0..<2 {
            let p = peaks[min(ch, peaks.count - 1)]
            let d = Loudness.toDb(p)
            peakDb[ch] = max(d, peakDb[ch] - fall)
            if d >= holdDb[ch] { holdDb[ch] = d; holdAt[ch] = now }
            else if now.timeIntervalSince(holdAt[ch]) > 1.5 { holdDb[ch] = max(d, holdDb[ch] - fall) }
            if p >= 0.999 { clipAt = now }
            blockPeak = max(blockPeak, p)
        }
        clipping = now.timeIntervalSince(clipAt) < 2
        energy += e
        frames += n
        if Double(frames) >= rate / 10 {   // a block of about 100 ms: the energy of all channels together
            let block = (e: energy / Double(frames), s: Double(frames) / rate)
            let bp = blockPeak
            energy = 0; frames = 0; blockPeak = 0
            recent.append(block)
            if recent.count > 30 { recent.removeFirst() }
            measureBlock(block.e, block.s, bp)
            shortTerm = Loudness.lufsOf(mean(recent))
            momentary = Loudness.lufsOf(mean(Array(recent.suffix(4))))
        }
    }

    private func mean(_ list: [(e: Double, s: Double)]) -> Double {
        let seconds = list.reduce(0) { $0 + $1.s }
        return seconds > 0 ? list.reduce(0) { $0 + $1.e * $1.s } / seconds : 0
    }

    private func measureBlock(_ e: Double, _ s: Double, _ blockPeak: Double) {
        if Loudness.lufsOf(e) > Self.playLUFS {
            // a note after a pause: the next preset (if chosen) - the finished measurement goes into the history
            if settings.autoNew && quiet >= Self.pauseSeconds && played > 0 { restart(keep: true) }
            quiet = 0
            blocks.append(e)
            if blocks.count > 6000 { blocks.removeFirst() }   // ten minutes of playing
            played += s
            peak = max(peak, blockPeak)
            loud = Loudness.gated(blocks)
        } else if played > 0 {
            quiet += s
        }
    }

    // keep: a finished measurement (enough playing) goes into the history first
    func restart(keep: Bool) {
        if keep && ready {
            settings.history.insert(Entry(at: Date(), kind: settings.kind, profile: settings.profile, lufs: (loud * 10).rounded() / 10,
                                          target: target(), peak: (Loudness.toDb(peak) * 10).rounded() / 10, name: ""), at: 0)
            if settings.history.count > 100 { settings.history.removeLast(settings.history.count - 100) }
        }
        blocks = []
        played = 0; peak = 0; quiet = 0; loud = -.infinity
    }
}

// K-weighting per channel for the meter's input (states kept between buffers; used on the tap's thread only).
final class Weighting: @unchecked Sendable {
    private var shelves: [Biquad], highs: [Biquad]
    init(rate: Double, channels: Int) {
        shelves = Array(repeating: .shelf(rate), count: channels)
        highs = Array(repeating: .kHighPass(rate), count: channels)
    }
    @inline(__always) func process(_ c: Int, _ x: Double) -> Double {
        highs[c].process(shelves[c].process(x))
    }
}
