import AVFoundation
import Foundation

// Loudness of a track, as the Mac app's page measures it (index.html, the loudness worker), unchanged:
// integrated loudness after ITU-R BS.1770 (K-weighting, 400 ms windows in 100 ms steps, gates at -70 LUFS and 10 LU
// below), and "play": the loudness that counts against a guitar - the K-weighted sound through a second-order high pass
// at 200 Hz plus 1.4 dB (what the bass adds to a usual full mix), never more than 3 dB below the LUFS. A mono track is
// heard from both speakers: twice the energy.

struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var z1 = 0.0, z2 = 0.0

    @inline(__always) mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    // The two filters of the K-weighting for a sample rate (BS.1770's coefficients for any rate).
    static func shelf(_ rate: Double) -> Biquad {
        let k = tan(Double.pi * 1681.974450955533 / rate), q = 0.7071752369554196
        let vh = pow(10.0, 3.999843853973347 / 20), vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        return Biquad(b0: (vh + vb * k / q + k * k) / a0, b1: 2 * (k * k - vh) / a0, b2: (vh - vb * k / q + k * k) / a0,
                      a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }

    static func kHighPass(_ rate: Double) -> Biquad {
        let k = tan(Double.pi * 38.13547087602444 / rate), q = 0.5003270373238773
        let a0 = 1 + k / q + k * k
        return Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }

    // A second-order high pass (Butterworth).
    static func highPass(_ rate: Double, _ hz: Double) -> Biquad {
        let w = 2 * Double.pi * hz / rate, c = cos(w), alpha = sin(w) / 2.0.squareRoot()
        let a0 = 1 + alpha
        return Biquad(b0: (1 + c) / 2 / a0, b1: -(1 + c) / a0, b2: (1 + c) / 2 / a0, a1: -2 * c / a0, a2: (1 - alpha) / a0)
    }
}

struct TrackLoudness: Codable, Equatable {
    var lufs: Double
    var play: Double
    var peak: Double
}

enum Loudness {
    static let bassHz = 200.0
    static let bassUsualDb = 1.4
    static let bassMostDb = 3.0       // a track of little else than bass is not raised further than this

    static func lufsOf(_ energy: Double) -> Double { energy > 0 ? -0.691 + 10 * log10(energy) : -.infinity }
    static func toDb(_ amplitude: Double) -> Double { amplitude > 0 ? 20 * log10(amplitude) : -.infinity }

    // Gated loudness of 100 ms blocks (energies of equal length): windows of up to four blocks, as in the page.
    static func gated(_ blocks: [Double]) -> Double {
        guard !blocks.isEmpty else { return -.infinity }
        var windows = [Double]()
        windows.reserveCapacity(blocks.count)
        var sum = 0.0
        for i in blocks.indices {
            sum += blocks[i]
            if i >= 4 { sum -= blocks[i - 4] }
            windows.append(sum / Double(min(i + 1, 4)))
        }
        var kept = windows.filter { lufsOf($0) > -70 }
        guard !kept.isEmpty else { return -.infinity }
        let gate = lufsOf(kept.reduce(0, +) / Double(kept.count)) - 10
        kept = kept.filter { lufsOf($0) > gate }
        return lufsOf(kept.reduce(0, +) / Double(kept.count))
    }

    // Reads the file in pieces (a 100 MB WAV never sits in memory as a whole). Returns nil for a silent track.
    // isCancelled is asked between pieces.
    static func measure(url: URL, isCancelled: () -> Bool = { false }) throws -> TrackLoudness? {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let rate = format.sampleRate
        let channels = Int(format.channelCount)
        let hop = Int((rate / 10).rounded())
        let count = Int(file.length) / hop
        guard count > 0, channels > 0 else { return nil }
        var energy = [Double](repeating: 0, count: count), noBass = [Double](repeating: 0, count: count)
        var shelves = [Biquad](repeating: .shelf(rate), count: channels)
        var highs = [Biquad](repeating: .kHighPass(rate), count: channels)
        var cuts = [Biquad](repeating: .highPass(rate, bassHz), count: channels)
        var peak = 0.0
        let chunk: AVAudioFrameCount = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        let usable = count * hop
        var position = 0
        while position < usable {
            if isCancelled() { throw CancellationError() }
            try file.read(into: buffer, frameCount: chunk)
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            guard let data = buffer.floatChannelData else { break }
            let n = min(frames, usable - position)
            for ch in 0..<channels {
                let samples = data[ch]
                var s = shelves[ch], h = highs[ch], c = cuts[ch]
                var block = position / hop, inBlock = position % hop
                var sum = 0.0, cut = 0.0
                for i in 0..<n {
                    let x = Double(samples[i])
                    let a = abs(x)
                    if a > peak { peak = a }
                    let z = h.process(s.process(x))
                    sum += z * z
                    let w = c.process(z)
                    cut += w * w
                    inBlock += 1
                    if inBlock == hop {
                        energy[block] += sum / Double(hop)
                        noBass[block] += cut / Double(hop)
                        sum = 0; cut = 0; inBlock = 0; block += 1
                    }
                }
                if inBlock > 0 {   // the rest of a block that goes on in the next piece
                    energy[block] += sum / Double(hop)
                    noBass[block] += cut / Double(hop)
                }
                shelves[ch] = s; highs[ch] = h; cuts[ch] = c
            }
            position += frames
        }
        let both = channels == 1 ? 2.0 : 1.0
        let lufs = gated(energy.map { $0 * both })
        let withoutBass = gated(noBass.map { $0 * both })
        guard lufs.isFinite, withoutBass.isFinite else { return nil }
        return TrackLoudness(lufs: lufs, play: max(withoutBass + bassUsualDb, lufs - bassMostDb), peak: peak)
    }
}
