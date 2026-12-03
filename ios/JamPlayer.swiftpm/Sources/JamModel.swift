import AVFoundation
import MediaPlayer
import Observation
import SwiftUI
import UIKit

// The player, as in the Mac app's page: choose a folder, every track is measured once and played with the gain that
// puts it on one level (target LUFS + the track's own correction by ear - what counts against a guitar, its peaks kept
// under -1 dBFS). A track is measured before it plays - never at an unknown level.
@MainActor @Observable
final class JamModel {
    static let ceilingDb = -1.0       // a track's peaks stay below it
    static let trimRange = 12.0       // a track's own correction reaches this far either way
    static let bassNoteDb = 0.5       // from this difference on the list says "much / little bass"

    var folderName = ""
    var tracks: [Track] = []
    var index = -1
    var playing = false
    var loading = false               // a track is being made ready (measured, fetched from iCloud)
    var intent = false                // ... and whether it is to play then
    var measuring = 0                 // tracks still to be measured
    var time = 0.0
    var duration = 0.0
    var target = Store.target { didSet { Store.target = target; applyGain() } }
    var repeatTrack = Store.repeatTrack { didSet { Store.repeatTrack = repeatTrack } }
    var trims = Store.trims { didSet { Store.trims = trims; applyGain() } }
    var covers: [String: UIImage] = [:]
    var notice: String?               // a short note at the bottom (folder empty, track not readable)

    let player = AudioPlayer()
    @ObservationIgnored private var folder: FolderContents?
    @ObservationIgnored private var cache = Store.loadCache()
    @ObservationIgnored private var scoped: URL?
    @ObservationIgnored private var loadCount = 0
    @ObservationIgnored private var measureRun = 0
    @ObservationIgnored private var pending: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var coversLooked: Set<String> = []
    @ObservationIgnored private var clock: Timer?

    var track: Track? { tracks.indices.contains(index) ? tracks[index] : nil }

    init() {
        player.onEnded = { [weak self] in self?.ended() }
        player.muted = UserDefaults.standard.bool(forKey: "silent")   // -silent YES: for tests and screenshots
        setUpSession()
        setUpRemote()
    }

    // ---- Folders ----

    func open(_ url: URL, remember: Bool = true) {
        scoped?.stopAccessingSecurityScopedResource()
        scoped = url.startAccessingSecurityScopedResource() ? url : nil
        if remember { Store.saveFolder(url) }
        Task {
            let contents = await Task.detached(priority: .userInitiated) { Library.scan(url) }.value
            apply(contents)
        }
    }

    func reopenLastFolder() {
        if let path = UserDefaults.standard.string(forKey: "folder"), !path.isEmpty {   // -folder <path>: tests
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            open(path.hasPrefix("/") ? URL(fileURLWithPath: path) : docs.appendingPathComponent(path), remember: false)
        } else if let url = Store.lastFolder() {
            open(url, remember: false)
        }
    }

    // the app's own folder ("On My iPhone > Jam Player"): tracks put there with the Finder or the Files app
    func openAppFolder() {
        open(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
    }

    private func apply(_ contents: FolderContents) {
        guard !contents.tracks.isEmpty else {
            notice = "No audio files in “\(contents.name)” (mp3, m4a, wav, flac, aiff, caf)."
            return
        }
        stopAll()
        measureRun += 1
        pending.values.forEach { $0.cancel() }
        pending = [:]
        coversLooked = []
        covers = [:]
        folder = contents
        folderName = contents.name
        tracks = contents.tracks.map { track in
            var track = track
            track.loud = cache[track.key]
            return track
        }
        index = 0
        load(0, play: UserDefaults.standard.bool(forKey: "autoplay"))
        measureAll()
    }

    // ---- Levels ----

    func trim(_ track: Track?) -> Double { track.flatMap { trims[$0.id] } ?? 0 }
    // How much louder (+) or quieter (-) a track plays than its LUFS alone would have it, for its bass.
    func bass(_ track: Track?) -> Double { track?.loud.map { $0.lufs - $0.play } ?? 0 }

    func gain(_ track: Track?) -> (db: Double, limited: Bool) {
        guard let loud = track?.loud else { return (0, false) }
        let wanted = target + trim(track) - loud.play
        let most = Self.ceilingDb - Loudness.toDb(loud.peak > 0 ? loud.peak : 1)
        return (min(wanted, most), wanted > most + 0.05)
    }

    func applyGain() { player.gainDb = gain(track).db }

    func nudgeTarget(_ step: Double) { target = (min(-8, max(-40, target + step)) * 2).rounded() / 2 }

    func nudgeTrim(_ step: Double) { setTrim(trim(track) + step) }

    func setTrim(_ db: Double) {
        guard let track else { return }
        let value = (min(Self.trimRange, max(-Self.trimRange, db)) * 2).rounded() / 2
        trims[track.id] = value == 0 ? nil : value
    }

    // ---- Measuring ----

    // one measurement per track at a time (the list and the player may both ask for it)
    func measure(_ i: Int) async {
        guard tracks.indices.contains(i), tracks[i].loud == nil, tracks[i].error == nil else { return }
        let id = tracks[i].id
        if let running = pending[id] { await running.value; return }
        let url = tracks[i].url, key = tracks[i].key
        let task = Task {
            let result: Result<TrackLoudness?, Error> = await Task.detached(priority: .utility) {
                Result { try Loudness.measure(url: try Library.readable(url)) }
            }.value
            guard let j = tracks.firstIndex(where: { $0.id == id }) else { return }
            switch result {
            case .success(let loud?):
                tracks[j].loud = loud
                cache[key] = loud
                Store.saveCache(cache)
                if j == index { applyGain() }
            case .success(nil): tracks[j].error = "silent"
            case .failure: tracks[j].error = "not readable"
            }
        }
        pending[id] = task
        await task.value
        pending[id] = nil
    }

    // measures what is not measured yet, one track after the other (the one that plays first)
    func measureAll() {
        measureRun += 1
        let run = measureRun
        Task {
            while run == measureRun {
                let open = tracks.indices.filter { tracks[$0].loud == nil && tracks[$0].error == nil }
                measuring = open.count
                guard let next = open.contains(index) ? index : open.first else { break }
                await measure(next)
            }
            if run == measureRun { measuring = 0 }
        }
    }

    // ---- Playing ----

    // Makes a track the current one: measured first if it is not yet, then handed to the player.
    func load(_ i: Int, play: Bool) {
        guard tracks.indices.contains(i) else { return }
        stopAll()
        index = i
        loadCount += 1
        let mine = loadCount
        loading = true
        intent = play
        time = 0
        lookForCover(i)
        updateNowPlaying()
        Task {
            if tracks[i].loud == nil && tracks[i].error == nil {
                measureAll()
                while mine == loadCount, tracks[i].loud == nil, tracks[i].error == nil { try? await Task.sleep(for: .milliseconds(100)) }
            }
            guard mine == loadCount else { return }
            if tracks[i].error == nil {
                let url = tracks[i].url
                let readable = await Task.detached(priority: .userInitiated) { try? Library.readable(url) }.value
                guard mine == loadCount else { return }
                do {
                    try player.load(readable ?? url)
                    duration = player.duration
                } catch {
                    tracks[i].error = "not playable"
                }
            }
            loading = false
            applyGain()
            updateNowPlaying()
            if intent && tracks[i].error == nil { self.play() }
        }
    }

    func play() {
        guard let track else { return }
        if loading { intent = true; return }
        guard track.error == nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        playing = true
        startClock()
        updateNowPlaying()
    }

    func pause() {
        if loading { intent = false }
        player.pause()
        playing = false
        tick()
        updateNowPlaying()
    }

    func playPause() {
        if loading { intent.toggle(); return }
        playing ? pause() : play()
    }

    // stop: back to the start of the track (MIDI "stop", the CS12's Stop button)
    func stop() {
        pause()
        seek(to: 0)
    }

    // Next / previous track (previous: back to the start first if the track has played a little). Tracks that cannot
    // be read are skipped.
    func step(_ direction: Int, play: Bool? = nil) {
        guard !tracks.isEmpty else { return }
        let keepPlaying = play ?? (loading ? intent : playing)
        if direction < 0 && player.currentTime > 3 { seek(to: 0); return }
        var i = index
        for _ in tracks.indices {
            i = (i + direction + tracks.count) % tracks.count
            if tracks[i].error == nil { break }
        }
        load(i, play: keepPlaying)
    }

    func seek(to seconds: Double) {
        player.seek(to: seconds)
        tick()
        updateNowPlaying()
    }

    private func ended() {
        if repeatTrack { player.seek(to: 0); play() } else { playing = false; step(1, play: true) }
    }

    private func stopAll() {
        player.unload()
        playing = false
        clock?.invalidate()
        clock = nil
    }

    private func startClock() {
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        time = player.currentTime
        if !player.isPlaying && playing && !loading { playing = false }
    }

    // ---- Covers ----

    private func lookForCover(_ i: Int) {
        let id = tracks[i].id
        guard !coversLooked.contains(id), let folder else { return }
        coversLooked.insert(id)
        let url = tracks[i].url, picture = Library.folderPicture(for: tracks[i], in: folder)?.url
        Task {
            let tags = await Library.tags(of: url)
            var image = tags.image
            if image == nil, let picture {
                image = await Task.detached { (try? Library.readable(picture)).flatMap { UIImage(contentsOfFile: $0.path) } }.value
            }
            if let j = tracks.firstIndex(where: { $0.id == id }) {
                tracks[j].artist = tags.artist
                tracks[j].album = tags.album
            }
            if let image { covers[id] = image }
            if id == track?.id { updateNowPlaying() }
        }
    }

    // A track's picture for the Nano Board (BoardViews): the one shown, else from its tags or the folder - not kept.
    func coverImage(_ i: Int) async -> UIImage? {
        guard tracks.indices.contains(i) else { return nil }
        if let image = covers[tracks[i].id] { return image }
        guard let folder else { return nil }
        let url = tracks[i].url, picture = Library.folderPicture(for: tracks[i], in: folder)?.url
        if let image = await Library.tags(of: url).image { return image }
        guard let picture else { return nil }
        return await Task.detached { (try? Library.readable(picture)).flatMap { UIImage(contentsOfFile: $0.path) } }.value
    }

    // ---- The system: audio session, lock screen, Control Center, headphone buttons ----

    private func setUpSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let resume = ((note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0) & AVAudioSession.InterruptionOptions.shouldResume.rawValue != 0
            MainActor.assumeIsolated {
                guard let self else { return }
                if type == .began, self.playing { self.pause(); self.resumeAfterInterruption = true }
                else if type == .ended, resume, self.resumeAfterInterruption { self.resumeAfterInterruption = false; self.play() }
            }
        }
    }
    @ObservationIgnored private var resumeAfterInterruption = false

    private func setUpRemote() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.playPause(); return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.step(1); return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.step(-1); return .success }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: event.positionTime)
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: track.artist.isEmpty ? "Jam Player" : track.artist,
            MPMediaItemPropertyAlbumTitle: track.album.isEmpty ? folderName : track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
        ]
        if let image = covers[track.id] {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // ---- What the list and the chips say ----

    func note(_ track: Track, withDetails: Bool = true) -> String {
        if let error = track.error { return error }
        guard let loud = track.loud else { return "measuring …" }
        let g = gain(track), t = trim(track), b = bass(track)
        var parts = [db(loud.lufs) + " LUFS"]
        if withDetails && abs(b) >= Self.bassNoteDb { parts.append((b > 0 ? "much bass " : "little bass ") + db(b, signed: true)) }
        if withDetails && t != 0 { parts.append("by ear " + db(t, signed: true)) }
        parts.append(db(g.db, signed: true) + " dB" + (g.limited ? " (peaks allow no more)" : ""))
        return parts.joined(separator: " · ")
    }
}

// "−1.5" with a real minus, like the Mac app
func db(_ value: Double, signed: Bool = false) -> String {
    guard value.isFinite else { return "–" }
    let v = abs(value) < 0.05 ? 0 : value
    return (signed && v > 0 ? "+" : "") + String(format: "%.1f", v).replacingOccurrences(of: "-", with: "−")
}

func clock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "–:––" }
    return String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
}
