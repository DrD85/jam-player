import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// The Nano Board (the 7" controller, nano-cortex-controller-p4 firmware/main/p4_net.c) over Wi-Fi, as the Mac app's
// mac-app/board.js does it (1.3.0-1.6.0) - kept in step with that file, rule for rule:
// - "Send to the Nano Board": the folder's tracks to the board's microSD card, each folder an album ("Album/Title"),
//   with the measured loudness, the corrections by ear and the covers (the middle square at 256 px as a plain JPEG).
//   The board keeps the stamp of the file each track came from (size and time of change), so a track goes again only
//   as a newer version; a loose one from before albums is moved into its album, a renamed / moved file renamed there.
//   A WAV the board reads (16-bit PCM, mono or stereo) goes as it is; anything else is made into one here first
//   (afconvert on the Mac).
// - Loops: the looper's loops the board saved on its card are listed and downloaded, deleted on asking; loops from the
//   phone go to its card as 48 kHz / 16 bit / stereo WAVs with the board's 512-byte header (tempo in an acid chunk).
// Only Foundation, AVFoundation and ImageIO: the same file builds on the Mac for the tests (claude-werkzeuge).

enum Board {
    static let hosts = ["nano-board.local", "192.168.4.1"]
    static let notFound = "No Nano Board found. Switch on Wi-Fi in its jam player, and be in the same network (or in “Nano Board”)."

    // A file that can be read now (the iPhone: one still in iCloud is fetched first). The app sets it.
    nonisolated(unsafe) static var localize: (URL) throws -> URL = { $0 }

    // ---- HTTP ----

    struct Reply {
        let status: Int
        let json: [String: Any]?
    }

    struct Failure: LocalizedError {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    // The board's web server listens on IPv4 only, and nano-board.local also has an IPv6 link-local address (on the
    // Mac that one came first and the request waited until the timeout, 2026-11-27): the name is looked up for IPv4 here.
    private static func ipv4(_ name: String) -> String? {
        if name.split(separator: ".").count == 4, name.allSatisfy({ $0.isNumber || $0 == "." }) { return name }
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0, ai_addrlen: 0,
                             ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard let addr = first.pointee.ai_addr else { return nil }
        return addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin -> String? in
            var a = sin.pointee.sin_addr
            guard inet_ntop(AF_INET, &a, &text, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
            return String(cString: text)
        }
    }

    // "host" or "host:port" -> the base URL by its IPv4 address
    private static func base(_ host: String) async -> String? {
        let parts = host.split(separator: ":", maxSplits: 1).map(String.init)
        let name = parts[0], port = parts.count > 1 ? ":" + parts[1] : ""
        let ip = await Task.detached { ipv4(name) }.value
        return ip.map { "http://" + $0 + port }
    }

    private final class Progress: NSObject, URLSessionTaskDelegate, URLSessionDownloadDelegate {
        let onProgress: ((Double) -> Void)?
        let expected: Int64
        init(_ onProgress: ((Double) -> Void)?, expected: Int64 = 0) { self.onProgress = onProgress; self.expected = expected }
        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                        totalBytesExpectedToSend: Int64) {
            if totalBytesExpectedToSend > 0 { onProgress?(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            let total = expected > 0 ? expected : totalBytesExpectedToWrite
            if total > 0 { onProgress?(min(1, Double(totalBytesWritten) / Double(total))) }
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 1
        return URLSession(configuration: config)
    }()

    static func request(_ host: String, _ method: String, _ path: String, headers: [String: String] = [:], body: Data? = nil,
                        file: URL? = nil, timeout: Double = 8, onProgress: ((Double) -> Void)? = nil) async throws -> Reply {
        guard let base = await base(host), let url = URL(string: base + path) else { throw Failure("the board does not answer") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let data: Data, response: URLResponse
        do {
            if let file {
                (data, response) = try await session.upload(for: req, fromFile: file, delegate: Progress(onProgress))
            } else if let body {
                (data, response) = try await session.upload(for: req, from: body, delegate: Progress(onProgress))
            } else {
                (data, response) = try await session.data(for: req)
            }
        } catch let error as URLError where error.code == .timedOut {
            throw Failure("the board does not answer")
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return Reply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, json: json)
    }

    // ---- Names on the card ----

    // At most n bytes in UTF-8 (the board's limits are bytes), without cutting a character in two.
    static func cutBytes(_ text: String, _ n: Int) -> String {
        var out = String.UnicodeScalarView(), bytes = 0
        for ch in text.unicodeScalars {
            bytes += String(ch).utf8.count
            if bytes > n { break }
            out.append(ch)
        }
        return String(out)
    }

    static func byteCount(_ text: String) -> Int { text.utf8.count }

    private static func cardSafe(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for ch in text.unicodeScalars {
            let bad = "/\\:*?\"<>|".unicodeScalars.contains(ch) || ch.value < 0x20 || ch.value == 0x7F
            out.append(bad ? "-" : ch)
        }
        var s = String(out)
        while s.hasPrefix(".") { s.removeFirst() }
        return s
    }

    // A title: 76 bytes at most, not starting with a dot (leading spaces stay: FAT keeps them).
    static func boardName(_ name: String) -> String { cutBytes(cardSafe(name), 76) }

    // An album (a folder on the card): 60 bytes at most, without trailing dots and spaces. "": loose.
    static func boardAlbum(_ folder: String) -> String {
        var s = cutBytes(cardSafe(folder), 60)
        while let last = s.last, last == "." || last == " " { s.removeLast() }
        return s
    }

    // encodeURIComponent
    private static let uriAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
    static func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: uriAllowed) ?? s }
    // "Album/Title" in a URL: each part encoded, the '/' between them stays
    static func urlName(_ rel: String) -> String { rel.split(separator: "/", omittingEmptySubsequences: false).map { encode(String($0)) }.joined(separator: "/") }

    // Names on the card are told apart without case (FAT), and an "ü" may come composed or not.
    static func nameKey(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }

    // ---- WAV files ----

    private static func le16(_ b: [UInt8], _ p: Int) -> Int { Int(b[p]) | Int(b[p + 1]) << 8 }
    private static func le32(_ b: [UInt8], _ p: Int) -> Int { le16(b, p) | le16(b, p + 2) << 16 }

    static func head(_ url: URL, _ n: Int = 65536) -> [UInt8] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        return (try? h.read(upToCount: n)).map { [UInt8]($0) } ?? []
    }

    struct WavInfo {
        var format = 0, channels = 0, rate = 0, bits = 0, dataOffset = 0, dataBytes = 0
        var acidBpm = 0.0
    }

    // The header of a WAV: its format, where its samples start, and the tempo of an acid chunk (Logic, Ableton).
    static func wavInfo(_ b: [UInt8]) -> WavInfo? {
        guard b.count >= 12, String(decoding: b[0..<4], as: UTF8.self) == "RIFF", String(decoding: b[8..<12], as: UTF8.self) == "WAVE" else { return nil }
        var out = WavInfo()
        var p = 12
        while p + 8 <= b.count {
            let id = String(decoding: b[p..<(p + 4)], as: UTF8.self), size = le32(b, p + 4)
            if id == "fmt ", p + 24 <= b.count {
                out.format = le16(b, p + 8)
                out.channels = le16(b, p + 10)
                out.rate = le32(b, p + 12)
                out.bits = le16(b, p + 22)
                if out.format == 0xFFFE, p + 34 <= b.count { out.format = le16(b, p + 32) }
            } else if id == "acid", size >= 24, p + 32 <= b.count {
                let bpm = Double(Float(bitPattern: UInt32(truncatingIfNeeded: le32(b, p + 28))))
                if bpm >= 30 && bpm <= 300 { out.acidBpm = bpm }
            } else if id == "data" {
                out.dataOffset = p + 8
                out.dataBytes = size
                return out.format != 0 ? out : nil
            }
            p += 8 + size + (size & 1)
        }
        return nil
    }

    // A WAV the board plays as it is: 16-bit PCM, mono or stereo, its samples within the first 4 KB.
    static func boardReadsWav(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "wav", let info = wavInfo(head(url, 4096)) else { return false }
        return info.channels >= 1 && info.channels <= 2 && info.format == 1 && info.bits == 16
    }

    // Any audio file as a 16-bit WAV (what afconvert -d LEI16 does on the Mac), at its own rate or at `rate`; mono stays
    // mono unless `stereo` (then both sides), more than two channels give their first two. A 44-byte header, or
    // `header` (the loops' 512 bytes, made once the length is known). -> its frames
    @discardableResult
    static func writeWav16(from src: URL, to dst: URL, rate: Double? = nil, stereo: Bool = false,
                           header: ((Int, Int, Int) -> Data)? = nil) throws -> Int {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: src) } catch { throw Failure("it cannot be read") }
        let inFormat = file.processingFormat
        let channels = Int(inFormat.channelCount), inRate = inFormat.sampleRate
        let outRate = rate ?? inRate
        let outChannels = stereo ? 2 : min(channels, 2)
        guard channels >= 1, inRate > 0, let resampled = AVAudioFormat(standardFormatWithSampleRate: outRate, channels: AVAudioChannelCount(channels)) else {
            throw Failure("it cannot be read")
        }
        let converter = outRate != inRate ? AVAudioConverter(from: inFormat, to: resampled) : nil
        if let converter {
            converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        }
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let out = try FileHandle(forWritingTo: dst)
        defer { try? out.close() }
        let headSize = header?(0, outChannels, Int(outRate)).count ?? 44
        try out.write(contentsOf: Data(count: headSize))
        let chunk: AVAudioFrameCount = 16384
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: chunk) else { throw Failure("out of memory") }
        let outCapacity = AVAudioFrameCount(Double(chunk) * outRate / inRate) + 64
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: resampled, frameCapacity: outCapacity) else { throw Failure("out of memory") }
        var frames = 0, ended = false
        var bytes = [UInt8](repeating: 0, count: Int(outCapacity) * outChannels * 2)

        func emit(_ buffer: AVAudioPCMBuffer) throws {
            let n = Int(buffer.frameLength)
            guard n > 0, let data = buffer.floatChannelData else { return }
            var i = 0
            for f in 0..<n {
                for c in 0..<outChannels {
                    let x = data[min(c, channels - 1)][f]
                    let v = Int32(max(-32768, min(32767, (Double(x) * 32768).rounded())))
                    let u = UInt16(bitPattern: Int16(v))
                    bytes[i] = UInt8(u & 0xFF)
                    bytes[i + 1] = UInt8(u >> 8)
                    i += 2
                }
            }
            try out.write(contentsOf: Data(bytes[0..<i]))
            frames += n
        }

        if let converter {
            var failure: Error?
            while true {
                outBuffer.frameLength = 0
                var convError: NSError?
                let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
                    if ended { outStatus.pointee = .endOfStream; return nil }
                    // (AVAudioFile throws eofErr when asked to read at the end: what is left is asked for)
                    let left = file.length - file.framePosition
                    if left <= 0 { ended = true; outStatus.pointee = .endOfStream; return nil }
                    do {
                        try file.read(into: inBuffer, frameCount: AVAudioFrameCount(min(Int64(chunk), left)))
                    } catch { failure = error; ended = true; outStatus.pointee = .endOfStream; return nil }
                    if inBuffer.frameLength == 0 { ended = true; outStatus.pointee = .endOfStream; return nil }
                    outStatus.pointee = .haveData
                    return inBuffer
                }
                if status == .error || failure != nil { throw Failure("it cannot be converted") }
                try emit(outBuffer)
                if status == .endOfStream || (status == .inputRanDry && ended) { break }
            }
        } else {
            while file.framePosition < file.length {
                let left = file.length - file.framePosition
                do { try file.read(into: inBuffer, frameCount: AVAudioFrameCount(min(Int64(chunk), left))) } catch { throw Failure("it cannot be read") }
                if inBuffer.frameLength == 0 { break }
                try emit(inBuffer)
            }
        }
        let head = header?(frames, outChannels, Int(outRate)) ?? plainHeader(frames: frames, channels: outChannels, rate: Int(outRate))
        try out.seek(toOffset: 0)
        try out.write(contentsOf: head)
        return frames
    }

    private static func put16(_ d: inout Data, _ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
    private static func put32(_ d: inout Data, _ v: Int) { put16(&d, v & 0xFFFF); put16(&d, (v >> 16) & 0xFFFF) }
    private static func putFloat(_ d: inout Data, _ v: Double) { put32(&d, Int(Float(v).bitPattern)) }

    static func plainHeader(frames: Int, channels: Int, rate: Int) -> Data {
        let data = frames * channels * 2
        var h = Data("RIFF".utf8)
        put32(&h, 36 + data)
        h.append(contentsOf: Array("WAVEfmt ".utf8))
        put32(&h, 16); put16(&h, 1); put16(&h, channels); put32(&h, rate); put32(&h, rate * channels * 2)
        put16(&h, channels * 2); put16(&h, 16)
        h.append(contentsOf: Array("data".utf8))
        put32(&h, data)
        return h
    }

    // ---- Covers ----

    // A track's cover for the board: the middle square at 256 px as a plain (baseline) JPEG - the board reads only those.
    static func coverJPEG(_ image: CGImage) -> Data? {
        let side = min(image.width, image.height), size = min(256, side)
        guard side > 0, let square = image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(square, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let small = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.9,
                                                           kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: false]] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    // ---- Send the tracks ----

    struct Track {
        let url: URL            // the audio file
        let name: String        // its name without extension: the title on the board
        let album: String       // the folder it lies in
        var lufs: Double?
        var play: Double?
        var peak: Double?
        var trim: Double = 0
        var cover: Data?        // JPEG (coverJPEG)
    }

    enum Event {
        case track(index: Int, name: String, status: String, progress: Double?)
        case loop(name: String, status: String, progress: Double?)
        case sending(name: String, source: String, status: String, progress: Double?, meta: String)
    }

    struct SendResult {
        var host = "", sent = 0, newer = 0, moved = 0, renamed = 0, skipped = 0, older = 0, failed = 0, covers = 0
    }

    final class Entry {
        let name: String
        let source: String
        let cover: Bool?
        let size: Int?
        var taken = false
        init(name: String, source: String, cover: Bool?, size: Int?) { self.name = name; self.source = source; self.cover = cover; self.size = size }
    }

    final class Found {
        let host: String
        let card: Bool
        let albums: Bool
        let list: [(String, Entry)]
        var noCovers = false
        init(host: String, card: Bool, albums: Bool, list: [(String, Entry)]) { self.host = host; self.card = card; self.albums = albums; self.list = list }
    }

    static func order(_ preferred: String) -> [String] { preferred.isEmpty ? hosts : [preferred] + hosts.filter { $0 != preferred } }

    // The board's address and its tracks: name -> { source, cover, size } ("Album/Title", loose ones "Title").
    static func findBoard(_ preferred: String) async -> Found? {
        for host in order(preferred) {
            guard let r = try? await request(host, "GET", "/api/tracks", timeout: 4), r.status == 200,
                  let tracks = r.json?["tracks"] as? [Any] else { continue }
            var list: [(String, Entry)] = []
            for case let t as [String: Any] in tracks {
                guard let name = t["name"] as? String else { continue }
                let size = (t["size"] as? NSNumber).flatMap { n -> Int? in let d = n.doubleValue; return d.isFinite ? Int(d) : nil }
                list.append((name, Entry(name: name, source: t["source"] as? String ?? "", cover: t["cover"] as? Bool, size: size)))
            }
            let card = (r.json?["card"] as? Bool) ?? ((r.json?["card"] as? NSNumber)?.boolValue ?? false)
            return Found(host: host, card: card, albums: (r.json?["albums"] as? Bool) == true, list: list)
        }
        return nil
    }

    final class Step {
        var title: String
        var album: String
        var rel: String
        let song: String
        let url: URL
        let dir: String
        let stamp: String
        let mtime: Double
        let size: Int
        var action = ""
        var there: Entry?
        var from: String?
        var fromSource = ""
        var cover: Bool?
        init(title: String, album: String, rel: String, song: String, url: URL, dir: String, stamp: String, mtime: Double, size: Int) {
            self.title = title; self.album = album; self.rel = rel; self.song = song; self.url = url; self.dir = dir
            self.stamp = stamp; self.mtime = mtime; self.size = size
        }
    }

    // The stamp of the file a track comes from: "<size>-<ms of its last change>", as the Mac writes it - a file synced
    // between the Mac and the iPhone has the same stamp on both.
    static func stampOf(_ url: URL) -> (stamp: String, mtime: Double, size: Int) {
        guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = v.fileSize,
              let date = v.contentModificationDate else { return ("", 0, 0) }
        let ms = date.timeIntervalSince1970 * 1000
        return ("\(size)-\(Int(ms.rounded()))", ms, size)
    }

    private static func dirname(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    private static func basename(_ path: String) -> String { (path as NSString).lastPathComponent }

    // The album of each folder of this run (folder path -> name on the card); two folders whose names are one on the
    // card get the name of the folder above them ("Band A - Live"), or a number where that does not tell them apart.
    static func albumNames(_ tracks: [Track]) -> [String: String] {
        var own: [(String, String)] = []
        var seen = Set<String>()
        for t in tracks {
            let dir = dirname(t.url.path)
            if seen.insert(dir).inserted { own.append((dir, boardAlbum(t.album))) }
        }
        let ownName = Dictionary(uniqueKeysWithValues: own)
        var keys: [String] = []
        var byKey: [String: [String]] = [:]
        for (dir, name) in own {
            let k = nameKey(name)
            if byKey[k] == nil { keys.append(k) }
            byKey[k, default: []].append(dir)
        }
        var used = Set(keys.filter { byKey[$0]!.count == 1 })
        var out: [String: String] = [:]
        for k in keys {
            let dirs = byKey[k]!
            if dirs.count == 1 { out[dirs[0]] = ownName[dirs[0]]; continue }
            for dir in dirs.sorted() {
                let name = ownName[dir]!, parent = boardAlbum(basename(dirname(dir)))
                let room = 60 - byteCount(" - " + name)
                var pick = !parent.isEmpty && room >= 4 ? boardAlbum(cutBytes(parent, room) + " - " + name) : ""
                var n = 2
                while pick.isEmpty || used.contains(nameKey(pick)) {
                    pick = boardAlbum(cutBytes(name, 60 - byteCount(" (\(n))")) + " (\(n))")
                    n += 1
                }
                used.insert(nameKey(pick))
                out[dir] = pick
            }
        }
        return out
    }

    // Each track's names on the board; with albums the album is spelled as the card has it already, and two songs of one
    // album whose titles are one on the card are told apart by " ~2", " ~3".
    static func trackNames(_ board: Found, _ tracks: [Track]) -> [Step] {
        let albumOf = board.albums ? albumNames(tracks) : [:]
        var spelled: [String: String] = [:]
        for (name, _) in board.list {
            if let i = name.firstIndex(of: "/"), i != name.startIndex {
                let album = String(name[..<i])
                spelled[nameKey(album)] = album
            }
        }
        let steps = tracks.map { t -> Step in
            let title = boardName(t.name)
            let dir = dirname(t.url.path)
            var album = board.albums ? albumOf[dir] ?? "" : ""
            if !album.isEmpty { album = spelled[nameKey(album)] ?? album }
            let s = stampOf(t.url)
            return Step(title: title, album: album, rel: album.isEmpty ? title : album + "/" + title, song: nameKey(t.name), url: t.url,
                        dir: dir, stamp: s.stamp, mtime: s.mtime, size: s.size)
        }
        guard board.albums else { return steps }
        var rels = Set(steps.map { nameKey($0.rel) })
        var groupKeys: [String] = []
        var groups: [String: [Step]] = [:]
        for s in steps {
            let k = nameKey(s.rel)
            if groups[k] == nil { groupKeys.append(k) }
            groups[k, default: []].append(s)
        }
        for k in groupKeys {
            let group = groups[k]!
            var songs: [String] = []
            for s in group where !songs.contains(s.song) { songs.append(s.song) }
            if songs.count < 2 { continue }
            let first = { (song: String) -> String in group.filter { $0.song == song }.map { $0.url.path }.sorted()[0] }
            songs.sort { first($0) < first($1) }
            for song in songs.dropFirst() {
                let base = group[0].title, album = group[0].album
                var title = "", n = 2
                while true {
                    title = cutBytes(base, 76 - byteCount(" ~\(n)")) + " ~\(n)"
                    if !rels.contains(nameKey(album.isEmpty ? title : album + "/" + title)) { break }
                    n += 1
                }
                for s in group where s.song == song { s.title = title; s.rel = album.isEmpty ? title : album + "/" + title }
                if let s = group.first(where: { $0.song == song }) { rels.insert(nameKey(s.rel)) }
            }
        }
        return steps
    }

    // Whether the board's copy from before stamps is this file: the same size, where the file goes as it is.
    static func sameFile(_ step: Step, _ there: Entry) -> Bool? {
        guard let size = there.size, step.size > 0 else { return nil }
        return boardReadsWav(step.url) ? size == step.size : nil
    }

    // What to do with each track (skip / record / move / newer / send / older) - planTracks of board.js.
    static func planTracks(_ board: Found, _ tracks: [Track], everything: Bool) -> [Step] {
        var onBoard: [String: Entry] = [:]
        var boardKeys: [String] = []
        for (name, e) in board.list {
            let k = nameKey(name)
            if onBoard[k] == nil { boardKeys.append(k) }
            onBoard[k] = e
        }
        let steps = trackNames(board, tracks)
        var newest: [String: Step] = [:]
        if board.albums {
            for s in steps { let k = nameKey(s.rel); if let n = newest[k], !(s.mtime > n.mtime) { continue }; newest[k] = s }
        }
        var live: [Step] = []
        for s in steps { if board.albums && newest[nameKey(s.rel)] !== s { s.action = "older" } else { live.append(s) } }
        for s in live {
            guard let there = onBoard[nameKey(s.rel)] else { continue }
            there.taken = true
            s.there = there
            s.rel = there.name
            s.cover = there.cover
        }
        let names = Set(live.map { nameKey($0.rel) })
        var byStamp: [String: [Entry]] = [:]
        if board.albums {
            for k in boardKeys {
                let t = onBoard[k]!
                if !t.source.isEmpty && !t.taken && !names.contains(nameKey(t.name)) { byStamp[t.source, default: []].append(t) }
            }
        }
        for s in live {
            guard s.there == nil, !s.stamp.isEmpty, let t = (byStamp[s.stamp] ?? []).first(where: { !$0.taken }) else { continue }
            t.taken = true
            s.from = t.name
            s.fromSource = t.source
            s.cover = t.cover
        }
        func looseOf(_ s: Step) -> Entry? {
            board.albums && s.there == nil && s.from == nil && s.rel.contains("/") ? onBoard[nameKey(s.title)] : nil
        }
        var claims: [ObjectIdentifier: Int] = [:]
        for s in live { if let l = looseOf(s), !l.taken { claims[ObjectIdentifier(l), default: 0] += 1 } }
        for s in live {
            if let there = s.there {
                if everything { s.action = "send" }
                else if !board.albums || s.stamp.isEmpty || there.source == s.stamp { s.action = "skip" }
                else if !there.source.isEmpty { s.action = "newer" }
                else { s.action = sameFile(s, there) == false ? "newer" : "record" }
                continue
            }
            if s.from != nil { s.action = everything ? "send" : "move"; continue }
            let loose = looseOf(s)
            guard !everything, let loose, !loose.taken, claims[ObjectIdentifier(loose)] == 1 else { s.action = "send"; continue }
            loose.taken = true
            if !loose.source.isEmpty ? loose.source != s.stamp : sameFile(s, loose) == false { s.action = "newer" }
            else { s.action = "move"; s.from = loose.name; s.fromSource = loose.source; s.cover = loose.cover }
        }
        return steps
    }

    // Lines to the board ("<name>.wav<TAB><value>"), in parts of at most 8 KB.
    static func postLines(_ board: Found, _ path: String, _ lines: [String]) async {
        var i = 0
        while i < lines.count {
            var size = 0, j = i
            while j < lines.count && (j == i || size + byteCount(lines[j]) + 1 <= 8192) { size += byteCount(lines[j]) + 1; j += 1 }
            _ = try? await request(board.host, "POST", path, headers: ["Content-Type": "text/plain"],
                                   body: Data(lines[i..<j].joined(separator: "\n").utf8))
            i = j
        }
    }

    static func moveTrack(_ board: Found, _ from: String, _ to: String) async -> Bool {
        guard let r = try? await request(board.host, "POST", "/api/move", headers: ["Content-Type": "text/plain"],
                                         body: Data((from + ".wav\t" + to + ".wav").utf8), timeout: 15) else { return false }
        return r.status == 200 && (r.json?["ok"] as? Bool) == true && ((r.json?["moved"] as? NSNumber)?.intValue ?? 0) >= 1
    }

    static func sendCover(_ board: Found, _ name: String, _ cover: Data?) async -> Bool {
        guard let cover, !board.noCovers else { return false }
        guard let r = try? await request(board.host, "PUT", "/api/covers/" + urlName(name) + ".jpg", headers: ["Content-Type": "image/jpeg"],
                                         body: cover, timeout: 15) else { return false }
        if r.status == 404 { board.noCovers = true }
        return r.status == 200 && (r.json?["ok"] as? Bool) == true
    }

    private static func fixed(_ v: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), v) }

    // The folder's tracks to the board. onEvent while it runs (on any thread). everything: also the tracks it has.
    static func sendTracks(_ tracks: [Track], everything: Bool, host preferred: String, onEvent: @escaping (Event) -> Void) async -> Result<SendResult, Failure> {
        guard let board = await findBoard(preferred) else { return .failure(Failure(notFound)) }
        guard board.card else { return .failure(Failure("The board has no microSD card.")) }
        let steps = planTracks(board, tracks, everything: everything)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("jam-to-board-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        var result = SendResult(host: board.host)
        var sentNow = Set<Int>()
        var sources: [String] = []
        for index in tracks.indices {
            let t = tracks[index], step = steps[index]
            let say = { (status: String, progress: Double?) in onEvent(.track(index: index, name: step.rel, status: status, progress: progress)) }
            if step.action == "older" { result.older += 1; say("not sent: a newer file has this name", nil); continue }
            if step.action == "skip" || step.action == "record" {
                result.skipped += 1
                if step.action == "record" { sources.append(step.rel + ".wav\t" + step.stamp) }
                if t.cover != nil, step.cover == false, await sendCover(board, step.rel, t.cover) { result.covers += 1; say("on the board, cover sent", nil) }
                else { say("on the board", nil) }
                continue
            }
            if let from = step.from {
                say("moving", nil)
                let ok = await moveTrack(board, from, step.rel)
                if ok && step.action == "move" {
                    let last = { (s: String) in String(s[(s.lastIndex(of: "/").map { s.index(after: $0) } ?? s.startIndex)...]) }
                    let renamed = nameKey(last(from)) != nameKey(last(step.rel))
                    if renamed { result.renamed += 1 } else { result.moved += 1 }
                    if !step.stamp.isEmpty && step.fromSource != step.stamp { sources.append(step.rel + ".wav\t" + step.stamp) }
                    if t.cover != nil, step.cover == false, await sendCover(board, step.rel, t.cover) { result.covers += 1 }
                    say(renamed ? "renamed on the board" : "moved into the album", nil)
                    continue
                }
                if step.action == "move" { step.action = "send" }
            }
            let converted = temp.appendingPathComponent("track.wav")
            defer { try? FileManager.default.removeItem(at: converted) }
            do {
                var file = try localize(t.url)
                if !boardReadsWav(file) {
                    say("converting", nil)
                    try writeWav16(from: file, to: converted)
                    file = converted
                }
                var headers = ["Content-Type": "audio/wav"]
                if let lufs = t.lufs, let play = t.play, let peak = t.peak, lufs.isFinite, play.isFinite, peak.isFinite, peak > 0 {
                    headers["X-Lufs"] = fixed(lufs, 2)
                    headers["X-Play"] = fixed(play, 2)
                    headers["X-Peak"] = fixed(min(peak, 1), 5)
                }
                if !step.stamp.isEmpty { headers["X-Source"] = step.stamp }
                say("sending", 0)
                var shown = -1
                let r = try await request(board.host, "PUT", "/api/tracks/" + urlName(step.rel) + ".wav", headers: headers, file: file, timeout: 30) { p in
                    let pct = Int((p * 100).rounded(.down))
                    if pct != shown { shown = pct; say("sending", p) }
                }
                guard r.status == 200, (r.json?["ok"] as? Bool) == true else { throw Failure((r.json?["error"] as? String) ?? "the board said \(r.status)") }
                if step.action == "newer" { result.newer += 1 } else { result.sent += 1 }
                sentNow.insert(index)
                let withCover = await sendCover(board, step.rel, t.cover)
                if withCover { result.covers += 1 }
                say(step.action == "newer" ? "newer version sent" : withCover ? "sent with cover" : "sent", nil)
            } catch {
                result.failed += 1
                say("not sent: " + ((error as? Failure)?.text ?? error.localizedDescription), nil)
            }
        }
        if !sources.isEmpty { await postLines(board, "/api/sources", sources) }
        var lines: [String] = []
        for (i, t) in tracks.enumerated() where steps[i].action != "older" && (t.trim != 0 || sentNow.contains(i)) {
            lines.append(steps[i].rel + ".wav\t" + fixed(t.trim, 1))
        }
        if !lines.isEmpty { await postLines(board, "/api/trims", lines) }
        _ = try? await request(board.host, "POST", "/api/done")
        return .success(result)
    }

    // ---- Loops ----

    static let rate = 48000
    static let loopHead = 512

    struct Loop: Identifiable, Equatable {
        let name: String
        let size: Int
        let fromPhone: Bool       // sent from the iPhone or the Mac (its own name), not one the board saved
        var id: String { name }
    }

    struct Looper: Equatable {
        let max: Int              // frames a part holds
        let bpm: Double           // the Nano's tempo
        let beats: Int
    }

    struct LoopList {
        let host: String
        let card: Bool
        let looper: Looper?
        let loops: [Loop]
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
    }

    // "Loop 0007 A, 120 BPM, 4 bars.wav" -> (7, "A", "120 BPM, 4 bars"), nil: not one of the board's loops
    static func loopName(_ name: String) -> (number: Int, part: String, rest: String)? {
        guard let m = match(#"^Loop (\d+) ([AB]), (.+)\.wav$"#, name), let number = Int(m[1]) else { return nil }
        return (number, m[2].uppercased(), m[3])
    }

    // A name the board takes for a loop's file (its loop_wav_file_ok).
    static func loopFileOk(_ name: String) -> Bool {
        let ok = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ,.-()_&+'")
        return name.count >= 5 && name.utf16.count < 96 && name.lowercased().hasSuffix(".wav") &&
            name.unicodeScalars.allSatisfy { ok.contains($0) } && !name.hasPrefix(".") && !name.hasPrefix(" ") && !name.contains("..")
    }

    // The board and its loops (its own; all: also the ones sent to it). Tells the board the time (loops it saves carry the date).
    static func findLoops(_ preferred: String, all: Bool = false) async -> Result<LoopList, Failure> {
        var older = false
        for host in order(preferred) {
            guard let r = try? await request(host, "GET", "/api/loops", timeout: 4) else { continue }
            if r.status == 404 { older = true; continue }
            guard r.status == 200, let list = r.json?["loops"] as? [Any] else { continue }
            let now = Date()
            _ = try? await request(host, "POST", "/api/time", headers: ["Content-Type": "text/plain"],
                                   body: Data("\(Int(now.timeIntervalSince1970)) \(TimeZone.current.secondsFromGMT(for: now) / 60)".utf8), timeout: 4)
            var loops: [Loop] = []
            for case let l as [String: Any] in list {
                guard let name = l["name"] as? String, let size = (l["size"] as? NSNumber)?.intValue, size >= 44,
                      loopName(name) != nil || (all && loopFileOk(name)) else { continue }
                loops.append(Loop(name: name, size: size, fromPhone: loopName(name) == nil))
            }
            var looper: Looper?
            if let lp = r.json?["looper"] as? [String: Any], let max = (lp["max"] as? NSNumber)?.intValue {
                let beats = (lp["beats"] as? NSNumber)?.intValue ?? 0
                looper = Looper(max: max, bpm: (lp["bpm"] as? NSNumber)?.doubleValue ?? 0, beats: beats > 0 ? beats : 4)
            }
            return .success(LoopList(host: host, card: (r.json?["card"] as? Bool) != false, looper: looper, loops: loops))
        }
        if older { return .failure(Failure("The board answers, but its firmware has no saved loops yet. Send it the new firmware first.")) }
        return .failure(Failure(notFound))
    }

    // Where a loop goes in the folder; onPhone: a file of its name and size is there already.
    static func loopTarget(_ folder: URL, _ loop: Loop) -> (file: URL, onPhone: Bool) {
        let fm = FileManager.default
        func size(_ url: URL) -> Int? {
            guard let a = try? fm.attributesOfItem(atPath: url.path), (a[.type] as? FileAttributeType) == .typeRegular else { return nil }
            return (a[.size] as? NSNumber)?.intValue
        }
        let file = folder.appendingPathComponent(loop.name)
        guard fm.fileExists(atPath: file.path) else { return (file, false) }
        if size(file) == loop.size { return (file, true) }
        let base = (loop.name as NSString).deletingPathExtension
        var n = 2
        while true {
            let other = folder.appendingPathComponent("\(base) (\(n)).wav")
            guard fm.fileExists(atPath: other.path) else { return (other, false) }
            if size(other) == loop.size { return (other, true) }
            n += 1
        }
    }

    struct LoopsResult {
        var host = "", downloaded = 0, onPhone = 0, failed = 0
    }

    // The loops the board has that are not in the folder yet, into it (names: only these).
    static func downloadLoops(into folder: URL, names: [String]?, host preferred: String, onEvent: @escaping (Event) -> Void) async -> Result<LoopsResult, Failure> {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return .failure(Failure("The folder cannot be written: " + error.localizedDescription)) }
        let board: LoopList
        switch await findLoops(preferred) { case .success(let b): board = b; case .failure(let f): return .failure(f) }
        guard board.card else { return .failure(Failure("The board has no microSD card.")) }
        var result = LoopsResult(host: board.host)
        for loop in board.loops {
            if let names, !names.contains(loop.name) { continue }
            let say = { (status: String, progress: Double?) in onEvent(.loop(name: loop.name, status: status, progress: progress)) }
            let target = loopTarget(folder, loop)
            if target.onPhone { result.onPhone += 1; say("on the iPhone", nil); continue }
            do {
                say("downloading", 0)
                var shown = -1
                try await fetchLoop(board.host, loop, to: target.file) { p in
                    let pct = Int((p * 100).rounded(.down))
                    if pct != shown { shown = pct; say("downloading", p) }
                }
                result.downloaded += 1
                say(target.file.lastPathComponent == loop.name ? "downloaded" : "downloaded as " + target.file.lastPathComponent, nil)
            } catch {
                result.failed += 1
                say("not downloaded: " + ((error as? Failure)?.text ?? error.localizedDescription), nil)
            }
        }
        return .success(result)
    }

    static func fetchLoop(_ host: String, _ loop: Loop, to file: URL, onProgress: @escaping (Double) -> Void) async throws {
        guard let base = await base(host), let url = URL(string: base + "/api/loops/" + encode(loop.name)) else { throw Failure("the board does not answer") }
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (temp, response): (URL, URLResponse)
        do { (temp, response) = try await session.download(for: req, delegate: Progress(onProgress, expected: Int64(loop.size))) }
        catch let error as URLError where error.code == .timedOut { throw Failure("the board does not answer") }
        catch { throw Failure("the transfer broke off") }
        defer { try? FileManager.default.removeItem(at: temp) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure(status == 404 ? "not on the board any more" : "the board said \(status)") }
        let got = ((try? FileManager.default.attributesOfItem(atPath: temp.path))?[.size] as? NSNumber)?.intValue ?? 0
        let h = head(temp, 12)
        guard got == loop.size, h.count == 12, String(decoding: h[0..<4], as: UTF8.self) == "RIFF", String(decoding: h[8..<12], as: UTF8.self) == "WAVE" else {
            throw Failure("the transfer broke off")
        }
        try FileManager.default.moveItem(at: temp, to: file)
    }

    // One loop off the board's card.
    static func deleteLoop(_ name: String, host preferred: String) async -> Result<String, Failure> {
        guard loopFileOk(name) else { return .failure(Failure("Not a loop.")) }
        for host in order(preferred) {
            guard let r = try? await request(host, "DELETE", "/api/loops/" + encode(name), timeout: 8) else { continue }
            if r.status == 200, (r.json?["ok"] as? Bool) == true { return .success(host) }
            if r.status == 404, r.json != nil { return .failure(Failure("It is not on the board any more.")) }
        }
        return .failure(Failure("No Nano Board found."))
    }

    // "Funk 96 BPM", "funk_96bpm" -> 96 (30-300), else 0
    static func tempoFromName(_ name: String) -> Double {
        guard let m = match(#"(\d+(?:\.\d+)?)\s*bpm"#, name), let bpm = Double(m[1]) else { return 0 }
        return bpm >= 30 && bpm <= 300 ? bpm : 0
    }

    // The loop's name on the board's card, with ".wav" (letters, digits, spaces and , . - ( ) _ & + ').
    static func loopBoardName(_ file: String) -> String {
        var base = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        base = base.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) }.map(String.init).joined()
        base = base.replacingOccurrences(of: "ß", with: "ss")
        let ok = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ,.-()_&+'")
        base = String(String.UnicodeScalarView(base.unicodeScalars.map { ok.contains($0) ? $0 : "-" }))
        while base.contains("..") { base = base.replacingOccurrences(of: "..", with: ".") }
        while base.contains("--") { base = base.replacingOccurrences(of: "--", with: "-") }
        base = base.split(separator: " ", omittingEmptySubsequences: false).joined(separator: " ")
        while base.contains("  ") { base = base.replacingOccurrences(of: "  ", with: " ") }
        while let f = base.first, f == "." || f == " " { base.removeFirst() }
        base = String(base.prefix(80))
        while let l = base.last, l == "." || l == " " { base.removeLast() }
        if !base.contains(where: { $0.isASCII && ($0.isLetter || $0.isNumber) }) { base = "" }
        if base.lowercased().hasPrefix("loop "), base.dropFirst(5).first?.isNumber == true { base = "Mac " + base }
        return (base.isEmpty ? "Loop from the iPhone" : base) + ".wav"
    }

    // The header of a loop as the board writes its own (main/p4_loops.c, loop_wav_header): 512 bytes.
    static func loopWavHeader(frames: Int, bpm: Double, beatsPerBar: Int = 4) -> Data {
        var h = Data()
        let data = frames * 4
        h.append(contentsOf: Array("RIFF".utf8)); put32(&h, loopHead - 8 + data)
        h.append(contentsOf: Array("WAVE".utf8))
        h.append(contentsOf: Array("fmt ".utf8)); put32(&h, 16); put16(&h, 1); put16(&h, 2); put32(&h, rate); put32(&h, rate * 4)
        put16(&h, 4); put16(&h, 16)
        let beats = bpm > 0 ? Int((Double(frames) / (Double(rate) * 60 / bpm)).rounded()) : 0
        if beats > 0 {
            h.append(contentsOf: Array("acid".utf8)); put32(&h, 24); put32(&h, 0x04); put16(&h, 60); put16(&h, 0x8000); putFloat(&h, 0)
            put32(&h, beats); put16(&h, 4); put16(&h, beatsPerBar); putFloat(&h, bpm)
        }
        let dataHead = loopHead - 8
        h.append(contentsOf: Array("JUNK".utf8)); put32(&h, dataHead - h.count - 4)
        h.append(Data(count: dataHead - h.count))
        h.append(contentsOf: Array("data".utf8)); put32(&h, data)
        return h
    }

    // Whole bars within 10 ms (as the board's loop_wav_fit): the bars, else 0 (free length there).
    static func barsOf(frames: Int, bpm: Double, beats: Int) -> Int {
        guard bpm >= 30 && bpm <= 300, frames > 0 else { return 0 }
        let bar = Int((Double(rate * 60 * 100) / (bpm * 100).rounded() * Double(beats > 0 ? beats : 4)).rounded(.down))
        let n = Int((Double(frames) / Double(bar)).rounded())
        return n >= 1 && n <= 999 && abs(n * bar - frames) <= 480 ? n : 0
    }

    // One file made into the board's kind of loop in `temp`.
    static func prepareLoop(_ src: URL, temp: URL) throws -> (file: URL, name: String, frames: Int, bpm: Double, converted: Bool) {
        let local = try localize(src)
        let info = local.pathExtension.lowercased() == "wav" ? wavInfo(head(local)) : nil
        let bpm = info.map { $0.acidBpm } .flatMap { $0 > 0 ? $0 : nil } ?? tempoFromName(src.lastPathComponent)
        let file = temp.appendingPathComponent("loop.wav")
        let frames: Int, converted: Bool
        if let info, info.format == 1, info.rate == rate, info.channels == 2, info.bits == 16 {
            // as it is: its samples behind the board's header
            let all = try Data(contentsOf: local, options: .mappedIfSafe)
            let bytes = min(info.dataBytes, all.count - info.dataOffset) & ~3
            frames = bytes / 4
            var out = loopWavHeader(frames: frames, bpm: bpm)
            out.append(all.subdata(in: info.dataOffset..<(info.dataOffset + bytes)))
            try out.write(to: file)
            converted = false
        } else {
            frames = try writeWav16(from: local, to: file, rate: Double(rate), stereo: true) { n, _, _ in loopWavHeader(frames: n, bpm: bpm) }
            converted = true
        }
        return (file, loopBoardName(src.lastPathComponent), frames, bpm, converted)
    }

    struct SendLoopsResult {
        var host = "", sent = 0, onBoard = 0, refused = 0, failed = 0
    }

    static func bpmText(_ bpm: Double) -> String { bpm == bpm.rounded() ? String(Int(bpm)) : fixed(bpm, 1) }

    // Audio files from the iPhone to the board's card (into a looper part there: drum menu › Load loop).
    static func sendLoops(_ files: [URL], host preferred: String, onEvent: @escaping (Event) -> Void) async -> Result<SendLoopsResult, Failure> {
        let board: LoopList
        switch await findLoops(preferred, all: true) { case .success(let b): board = b; case .failure(let f): return .failure(f) }
        guard board.card else { return .failure(Failure("The board has no microSD card.")) }
        guard let looper = board.looper, looper.max > 0 else {
            return .failure(Failure("The board’s firmware cannot take loops yet (or its looper has no memory). Send it the new firmware first."))
        }
        var there = Dictionary(board.loops.map { ($0.name.lowercased(), $0.size) }, uniquingKeysWith: { a, _ in a })
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("loops-to-board-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        var result = SendLoopsResult(host: board.host)
        for src in files {
            let name = loopBoardName(src.lastPathComponent)
            var meta = ""
            let say = { (status: String, progress: Double?) in
                onEvent(.sending(name: name, source: src.lastPathComponent, status: status, progress: progress, meta: meta))
            }
            let scoped = src.startAccessingSecurityScopedResource()
            defer {
                if scoped { src.stopAccessingSecurityScopedResource() }
                try? FileManager.default.removeItem(at: temp.appendingPathComponent("loop.wav"))
            }
            do {
                say("converting", nil)
                let loop = try prepareLoop(src, temp: temp)
                let seconds = Double(loop.frames) / Double(rate)
                let bars = barsOf(frames: loop.frames, bpm: looper.bpm, beats: looper.beats)
                meta = [loop.bpm > 0 ? bpmText(loop.bpm) + " BPM" : "", fixed(seconds, 1) + " s",
                        looper.bpm == 0 ? "" : bars > 0 ? "\(bars) " + (bars == 1 ? "bar" : "bars") + " of \(Int(looper.bpm.rounded())) BPM"
                            : "free length on the board (\(Int(looper.bpm.rounded())) BPM)"].filter { !$0.isEmpty }.joined(separator: " · ")
                if loop.frames > looper.max {
                    result.refused += 1
                    say("too long: " + fixed(seconds, 1) + " s, a part holds " + fixed(Double(looper.max) / Double(rate), 1) + " s", nil)
                    continue
                }
                if loop.frames < rate / 10 { result.refused += 1; say("too short", nil); continue }
                let size = ((try? FileManager.default.attributesOfItem(atPath: loop.file.path))?[.size] as? NSNumber)?.intValue ?? 0
                if there[name.lowercased()] == size { result.onBoard += 1; say("on the board", nil); continue }
                say("sending", 0)
                var shown = -1
                let r = try await request(board.host, "PUT", "/api/loops/" + encode(name), headers: ["Content-Type": "audio/wav"], file: loop.file, timeout: 30) { p in
                    let pct = Int((p * 100).rounded(.down))
                    if pct != shown { shown = pct; say("sending", p) }
                }
                if r.status == 404 || r.status == 405 { throw Failure("the board’s firmware cannot take loops yet") }
                guard r.status == 200, (r.json?["ok"] as? Bool) == true else { throw Failure((r.json?["error"] as? String) ?? "the board said \(r.status)") }
                result.sent += 1
                there[name.lowercased()] = size
                say(loop.converted ? "sent (converted to 48 kHz)" : "sent", nil)
            } catch {
                result.failed += 1
                say("not sent: " + ((error as? Failure)?.text ?? error.localizedDescription), nil)
            }
        }
        return .success(result)
    }
}
