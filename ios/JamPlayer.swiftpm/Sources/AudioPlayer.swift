import AVFoundation
import Foundation

// Plays one track at a time through a gain stage: player -> EQ unit without bands (its global gain goes from -96 to
// +24 dB, so quiet tracks can be raised too) -> output. The file is read from disk while it plays.
final class AudioPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let gain = AVAudioUnitEQ(numberOfBands: 0)
    private var file: AVAudioFile?
    private var segmentStart: AVAudioFramePosition = 0   // the frame the current segment starts at
    private var pausedAt: AVAudioFramePosition = 0
    private var token = 0                                // a stopped segment's end is not the track's end
    private(set) var isPlaying = false
    var onEnded: (() -> Void)?

    init() {
        engine.attach(node)
        engine.attach(gain)
        engine.connect(gain, to: engine.mainMixerNode, format: nil)
        // plugging in the Nano (or anything else) restarts the output: carry on where it was
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.recover()
        }
    }

    var duration: Double {
        guard let file else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    var currentTime: Double {
        guard let file else { return 0 }
        let rate = file.processingFormat.sampleRate
        if isPlaying, let nodeTime = node.lastRenderTime, let time = node.playerTime(forNodeTime: nodeTime) {
            return min(duration, Double(segmentStart + time.sampleTime) / rate)
        }
        return Double(pausedAt) / rate
    }

    var gainDb: Double = 0 {
        didSet { gain.globalGain = Float(max(-96, min(24, gainDb))) }
    }

    var muted = false {
        didSet { engine.mainMixerNode.outputVolume = muted ? 0 : 1 }
    }

    func load(_ url: URL) throws {
        stopNode()
        let next = try AVAudioFile(forReading: url)
        wire(next.processingFormat)
        file = next
        pausedAt = 0
        segmentStart = 0
    }

    func unload() {
        stopNode()
        file = nil
        pausedAt = 0
    }

    func play() {
        guard let file else { return }
        if !engine.isRunning {
            do { try engine.start() } catch { NSLog("JamPlayer: engine did not start: \(error)") }
        }
        if pausedAt >= file.length { pausedAt = 0 }
        schedule(from: pausedAt)
        node.play()
        isPlaying = true
    }

    func pause() {
        guard isPlaying else { return }
        pausedAt = frame(of: currentTime)
        stopNode()
    }

    func seek(to seconds: Double) {
        let wasPlaying = isPlaying
        pausedAt = frame(of: seconds)
        if wasPlaying {
            stopNode()
            play()
        }
    }

    // the engine stopped itself (route change): start it again at the same place
    private func recover() {
        let wasPlaying = isPlaying
        if wasPlaying { pausedAt = frame(of: currentTime) }
        stopNode()
        if let file { wire(file.processingFormat, force: true) }
        try? engine.start()
        if wasPlaying { play() }
    }

    // The gain unit cannot change the sample rate: it gets the file's format on both sides, the mixer converts.
    // A running engine does not take a new format (it throws): it is stopped for that moment, play() starts it again.
    private var wired: AVAudioFormat?
    private func wire(_ format: AVAudioFormat, force: Bool = false) {
        if !force, let wired, wired == format { return }
        if engine.isRunning { engine.stop() }
        wired = format
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(gain)
        engine.connect(node, to: gain, format: format)
        engine.connect(gain, to: engine.mainMixerNode, format: format)
    }

    private func frame(of seconds: Double) -> AVAudioFramePosition {
        guard let file else { return 0 }
        return max(0, min(file.length, AVAudioFramePosition(seconds * file.processingFormat.sampleRate)))
    }

    private func schedule(from start: AVAudioFramePosition) {
        guard let file else { return }
        token += 1
        let mine = token
        segmentStart = start
        let frames = AVAudioFrameCount(max(0, file.length - start))
        guard frames > 0 else { return }
        node.scheduleSegment(file, startingFrame: start, frameCount: frames, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.token == mine, self.isPlaying else { return }
                self.isPlaying = false
                self.pausedAt = file.length
                self.onEnded?()
            }
        }
    }

    private func stopNode() {
        token += 1   // (stopping calls the segment's completion: not an end)
        node.stop()
        isPlaying = false
    }
}
