import AVFoundation
import Foundation
import UIKit

// The folder of jam tracks: its audio files by name (subfolders count, natural sort), its pictures for the covers.
// iPhone specifics: the folder comes from the Files app (also iCloud Drive) and is kept as a bookmark, so the next start
// opens it again; files that are still in iCloud only are fetched when they are measured or played.

let audioTypes: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "flac", "aif", "aiff", "aifc", "caf", "mp4"]
let imageTypes: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "heic"]
private let coverNames: Set<String> = ["cover", "folder", "front", "album", "artwork"]

struct Track: Identifiable, Equatable {
    let id: String          // "folder/…/file name" - the per-track correction is kept by it
    let url: URL
    let name: String        // file name without extension
    let key: String         // name|size|modified - the measurement cache
    var loud: TrackLoudness?
    var error: String?
    var artist = ""
    var album = ""

    var rel: String { id }
}

struct FolderPicture {
    let rel: String
    let url: URL
}

struct FolderContents {
    var name: String
    var tracks: [Track]
    var pictures: [FolderPicture]
}

enum Library {
    // Lists a folder (and its folders, four deep, at most 3000 files). Files still in iCloud show up as ".name.icloud".
    static func scan(_ root: URL) -> FolderContents {
        let name = root.lastPathComponent
        var tracks: [Track] = []
        var pictures: [FolderPicture] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let fm = FileManager.default
        var stack: [(URL, Int)] = [(root, 0)]
        while let (dir, depth) = stack.popLast(), tracks.count + pictures.count < 3000 {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: []) else { continue }
            for entry in entries {
                var file = entry.lastPathComponent
                var url = entry
                if file.hasPrefix(".") {
                    guard file.hasSuffix(".icloud") else { continue }   // a file not downloaded yet
                    file = String(file.dropFirst().dropLast(".icloud".count))
                    url = dir.appendingPathComponent(file)
                }
                let values = try? entry.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true {
                    // (the loops downloaded from the Nano Board lie in the app's own folder too: not tracks)
                    if depth < 4 && file != BoardModel.loopsFolderName { stack.append((entry, depth + 1)) }
                    continue
                }
                let ext = (file as NSString).pathExtension.lowercased()
                let relPath = name + "/" + relativePath(of: url, in: root)
                if audioTypes.contains(ext) {
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? values?.fileSize ?? 0
                    let modified = ((try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? values?.contentModificationDate)
                        .map { Int(($0.timeIntervalSince1970 * 1000).rounded()) } ?? 0
                    tracks.append(Track(id: relPath, url: url, name: (file as NSString).deletingPathExtension,
                                        key: file + "|" + String(size) + "|" + String(modified)))
                } else if imageTypes.contains(ext) {
                    pictures.append(FolderPicture(rel: relPath, url: url))
                }
            }
        }
        tracks.sort { $0.rel.localizedStandardCompare($1.rel) == .orderedAscending }
        return FolderContents(name: name, tracks: tracks, pictures: pictures)
    }

    static func relativePath(of url: URL, in root: URL) -> String {
        let base = root.standardizedFileURL.path, path = url.standardizedFileURL.path
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
    }

    // A file that can be read now: one still in iCloud is downloaded first (call this off the main thread).
    static func readable(_ url: URL) throws -> URL {
        var result: URL?
        var failure: Error?
        var coordination: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordination) { local in
            if FileManager.default.isReadableFile(atPath: local.path) { result = local } else { failure = CocoaError(.fileReadNoPermission) }
        }
        if let coordination { throw coordination }
        if let failure { throw failure }
        return result ?? url
    }

    // A picture for a track: one named like the track, else cover / folder / front … next to it or in the chosen
    // folder, else the only picture next to it (as in the Mac app).
    static func folderPicture(for track: Track, in folder: FolderContents) -> FolderPicture? {
        func dirOf(_ rel: String) -> String { (rel as NSString).deletingLastPathComponent }
        func base(_ rel: String) -> String { ((rel as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() }
        let dir = dirOf(track.rel)
        let here = folder.pictures.filter { dirOf($0.rel) == dir }
        return here.first { base($0.rel) == track.name.lowercased() }
            ?? here.first { coverNames.contains(base($0.rel)) }
            ?? folder.pictures.first { dirOf($0.rel) == folder.name && coverNames.contains(base($0.rel)) }
            ?? (here.count == 1 ? here[0] : nil)
    }

    // The picture and names in the file's tags: AVFoundation reads ID3 and MP4; FLAC is read here.
    static func tags(of url: URL) async -> (image: UIImage?, title: String, artist: String, album: String) {
        if url.pathExtension.lowercased() == "flac" { return flacTags(url) }
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return (nil, "", "", "") }
        var image: UIImage?, title = "", artist = "", album = ""
        for item in items {
            switch item.commonKey {
            case .commonKeyArtwork?:
                if image == nil, let data = try? await item.load(.dataValue) { image = UIImage(data: data) }
            case .commonKeyTitle?: title = (try? await item.load(.stringValue)) ?? ""
            case .commonKeyArtist?: artist = (try? await item.load(.stringValue)) ?? ""
            case .commonKeyAlbumName?: album = (try? await item.load(.stringValue)) ?? ""
            default: break
            }
        }
        return (image, title, artist, album)
    }

    // FLAC: metadata blocks PICTURE (6) and VORBIS_COMMENT (4)
    private static func flacTags(_ url: URL) -> (image: UIImage?, title: String, artist: String, album: String) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return (nil, "", "", "") }
        defer { try? handle.close() }
        func read(_ n: Int) -> [UInt8] { (try? handle.read(upToCount: n)).map { [UInt8]($0) } ?? [] }
        func be32(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3]) }
        func le32(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 | Int(b[at + 2]) << 16 | Int(b[at + 3]) << 24 }
        guard read(4) == Array("fLaC".utf8) else { return (nil, "", "", "") }
        var image: UIImage?, title = "", artist = "", album = ""
        for _ in 0..<64 {
            let h = read(4)
            guard h.count == 4 else { break }
            let last = h[0] & 0x80 != 0, type = h[0] & 0x7F, length = Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
            if (type == 6 && image == nil) || (type == 4 && length < 1 << 20) {
                let b = read(length)
                guard b.count == length else { break }
                if type == 6 {
                    var p = 4
                    p += 4 + be32(b, p)   // MIME type
                    p += 4 + be32(b, p)   // description
                    p += 16               // width, height, depth, colours
                    let size = be32(b, p)
                    if p + 4 + size <= b.count { image = UIImage(data: Data(b[(p + 4)..<(p + 4 + size)])) }
                } else {
                    var p = 4 + le32(b, 0)
                    let n = le32(b, p)
                    p += 4
                    for _ in 0..<n where p + 4 <= b.count {
                        let size = le32(b, p)
                        guard p + 4 + size <= b.count else { break }
                        let text = String(decoding: b[(p + 4)..<(p + 4 + size)], as: UTF8.self)
                        p += 4 + size
                        let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                        guard parts.count == 2 else { continue }
                        switch parts[0].lowercased() {
                        case "title": title = parts[1]
                        case "artist": artist = parts[1]
                        case "album": album = parts[1]
                        default: break
                        }
                    }
                }
            } else {
                try? handle.seek(toOffset: (try? handle.offset()).map { $0 + UInt64(length) } ?? 0)
            }
            if last { break }
        }
        return (image, title, artist, album)
    }
}

// What is kept between starts: the folder (as a bookmark), the level, the corrections by ear, the measurements.
enum Store {
    private static let defaults = UserDefaults.standard

    static var target: Double {
        get { defaults.object(forKey: "target") as? Double ?? -21 }
        set { defaults.set(newValue, forKey: "target") }
    }
    static var repeatTrack: Bool {
        get { defaults.bool(forKey: "repeat") }
        set { defaults.set(newValue, forKey: "repeat") }
    }
    static var trims: [String: Double] {
        get { defaults.dictionary(forKey: "trims") as? [String: Double] ?? [:] }
        set { defaults.set(newValue, forKey: "trims") }
    }

    // measurements by name|size|modified (the oldest go beyond 600)
    private static var cacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("measurements.json")
    }
    static func loadCache() -> [String: TrackLoudness] {
        guard let data = try? Data(contentsOf: cacheURL) else { return [:] }
        return (try? JSONDecoder().decode([String: TrackLoudness].self, from: data)) ?? [:]
    }
    static func saveCache(_ cache: [String: TrackLoudness]) {
        var cache = cache
        if cache.count > 600 { cache.keys.sorted().prefix(cache.count - 600).forEach { cache[$0] = nil } }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
    }

    static func saveFolder(_ url: URL) {
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) { defaults.set(data, forKey: "folder") }
    }
    static func lastFolder() -> URL? {
        guard let data = defaults.data(forKey: "folder") else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale { saveFolder(url) }
        return url
    }
}
