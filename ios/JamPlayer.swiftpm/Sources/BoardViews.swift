import SwiftUI
import UIKit
import UniformTypeIdentifiers

// The Nano Board sheet (1.6.0, as the Mac app's two dialogs "Send to the Nano Board" and "Loops on the Nano Board"):
// the folder's tracks to the 7" board's card, and the looper's loops both ways. The work is Board.swift's.

@MainActor @Observable
final class BoardModel {
    static let shared = BoardModel()

    struct Row: Equatable {
        var status: String
        var progress: Double?
        var ok: Bool { status.hasPrefix("sent") || status.hasPrefix("on the") || status.hasPrefix("newer version") || status.hasPrefix("moved")
            || status.hasPrefix("renamed") || status.hasPrefix("downloaded") }
        var bad: Bool { status.hasPrefix("not ") || status.hasPrefix("too ") }
    }

    static let sendHint = "The tracks of this folder go over Wi-Fi to the board’s microSD card, each folder as an album, with their loudness, " +
        "your corrections by ear and their covers. A track the board has goes again only as a newer version. On the board: jam player › " +
        "Wi-Fi on; the iPhone in the same network (or in “Nano Board”)."
    static let loopsHint = "The board’s own loops (drum menu › Save loops) download into the folder “\(loopsFolderName)” of Jam Player " +
        "(Files app › On My iPhone). Loops from the iPhone go to its card with Send loops… and into a looper part on the board (drum menu › " +
        "Load loop). On the board: jam player › Wi-Fi on; the iPhone in the same network (or in “Nano Board”)."
    nonisolated static let loopsFolderName = "Loops from the Nano Board"   // (Library.scan leaves it out, off the main thread)
    static var loopsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(loopsFolderName, isDirectory: true)
    }

    var host = UserDefaults.standard.string(forKey: "boardHost") ?? "" {
        didSet { UserDefaults.standard.set(host, forKey: "boardHost") }
    }

    // ---- tracks ----
    var trackRows: [String: Row] = [:]        // by the track's id
    var boardNames: [String: String] = [:]    // its name on the board, as the run said
    var trackStatus = BoardModel.sendHint
    var sending = false
    var everything = false

    // ---- loops ----
    var loops: [Board.Loop] = []
    var onPhone: Set<String> = []
    var looper: Board.Looper?
    var loopRows: [String: Row] = [:]
    var outgoing: [(name: String, source: String, meta: String)] = []   // the ones being sent, in their order
    var loopStatus = ""
    var loopsBusy = false
    var card = true

    init() {
        Board.localize = { try Library.readable($0) }
    }

    // Events come from Board's work on any thread: onto the main thread in their order.
    private nonisolated func post(_ e: Board.Event) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(e) } }
    }

    private func apply(_ e: Board.Event) {
        switch e {
        case .track(let index, let name, let status, let progress):
            guard let id = trackIds.indices.contains(index) ? trackIds[index] : nil else { return }
            trackRows[id] = Row(status: status, progress: progress)
            boardNames[id] = name
            trackStatus = "Sending to the board …"
        case .loop(let name, let status, let progress):
            loopRows[name] = Row(status: status, progress: progress)
        case .sending(let name, let source, let status, let progress, let meta):
            if let at = outgoing.firstIndex(where: { $0.source == source }) {
                outgoing[at] = (name, source, meta.isEmpty ? outgoing[at].meta : meta)
            } else {
                outgoing.append((name, source, meta))
            }
            loopRows["send:" + source] = Row(status: status, progress: progress)
        }
    }
    @ObservationIgnored private var trackIds: [String] = []

    // ---- Send the tracks ----

    func send(_ jam: JamModel) async {
        guard !sending, !jam.tracks.isEmpty else { return }
        sending = true
        defer { sending = false }
        trackRows = [:]
        boardNames = [:]
        trackStatus = "Making the covers …"
        var list: [Board.Track] = []
        for (i, t) in jam.tracks.enumerated() {
            // its album: the folder it lies in (the chosen folder for the tracks at its top)
            let parts = t.id.split(separator: "/", omittingEmptySubsequences: false)
            let album = parts.count > 1 ? String(parts[parts.count - 2]) : jam.folderName
            var cover: Data?
            if let image = await jam.coverImage(i), let cg = image.upright.cgImage {
                cover = await Task.detached { Board.coverJPEG(cg) }.value
            }
            list.append(Board.Track(url: t.url, name: t.name, album: album, lufs: t.loud?.lufs, play: t.loud?.play, peak: t.loud?.peak,
                                    trim: jam.trim(t), cover: cover))
        }
        trackIds = jam.tracks.map(\.id)
        trackStatus = "Looking for the board …"
        let everything = everything, preferred = host
        let result = await Task.detached { [weak self] in
            await Board.sendTracks(list, everything: everything, host: preferred) { e in self?.post(e) }
        }.value
        await Task.yield()
        switch result {
        case .failure(let f):
            trackStatus = f.text
        case .success(let r):
            host = r.host
            var text = "\(r.sent) sent"
            if r.newer > 0 { text += ", \(r.newer) newer " + (r.newer == 1 ? "version" : "versions") }
            if r.moved > 0 { text += ", \(r.moved) moved into " + (r.moved == 1 ? "its album" : "their albums") }
            if r.renamed > 0 { text += ", \(r.renamed) renamed on the board" }
            if r.skipped > 0 { text += ", \(r.skipped) already on the board" }
            if r.older > 0 { text += ", \(r.older) left out (a newer file has the same name)" }
            if r.covers > 0 { text += ", \(r.covers) " + (r.covers == 1 ? "cover" : "covers") }
            if r.failed > 0 { text += ", \(r.failed) not sent" }
            trackStatus = text + " (\(r.host)). The board reads its folder again and measures what came without values."
        }
    }

    // ---- Loops ----

    func listLoops() async {
        loopStatus = "Looking for the board …"
        let preferred = host
        let result = await Task.detached { await Board.findLoops(preferred, all: true) }.value
        switch result {
        case .failure(let f):
            loops = []
            looper = nil
            loopStatus = f.text
        case .success(let l):
            host = l.host
            card = l.card
            looper = l.looper
            loops = l.loops
            let folder = Self.loopsFolder
            onPhone = Set(l.loops.filter { !$0.fromPhone && Board.loopTarget(folder, $0).onPhone }.map(\.name))
            loopStatus = l.card ? Self.loopsHint : "The board has no microSD card."
        }
    }

    var freshLoops: [Board.Loop] { loops.filter { !$0.fromPhone && !onPhone.contains($0.name) } }

    func download() async {
        guard !loopsBusy else { return }
        let names = freshLoops.map(\.name)
        guard !names.isEmpty else { return }
        loopsBusy = true
        defer { loopsBusy = false }
        loopStatus = "Downloading from the board …"
        let preferred = host, folder = Self.loopsFolder
        let result = await Task.detached { [weak self] in
            await Board.downloadLoops(into: folder, names: names, host: preferred) { e in self?.post(e) }
        }.value
        await Task.yield()
        switch result {
        case .failure(let f): loopStatus = f.text
        case .success(let r):
            let text = "\(r.downloaded) " + (r.downloaded == 1 ? "loop" : "loops") + " downloaded into “\(Self.loopsFolderName)”" +
                (r.failed > 0 ? ", \(r.failed) not" : "") + "."
            await listLoops()
            loopStatus = text
        }
    }

    func sendLoops(_ files: [URL]) async {
        guard !loopsBusy, !files.isEmpty else { return }
        loopsBusy = true
        defer { loopsBusy = false }
        outgoing = files.map { (Board.loopBoardName($0.lastPathComponent), $0.lastPathComponent, "") }
        for f in files { loopRows["send:" + f.lastPathComponent] = Row(status: "waiting") }
        loopStatus = "Sending to the board …"
        let preferred = host
        let result = await Task.detached { [weak self] in
            await Board.sendLoops(files, host: preferred) { e in self?.post(e) }
        }.value
        await Task.yield()
        switch result {
        case .failure(let f):
            loopStatus = f.text
            outgoing = []
        case .success(let r):
            let bad = r.refused + r.failed
            let text = "\(r.sent) " + (r.sent == 1 ? "loop" : "loops") + " sent to the board" + (r.onBoard > 0 ? ", \(r.onBoard) there already" : "") +
                (bad > 0 ? ", \(bad) not" : "") + ". On the board: drum menu › Load loop."
            // the ones that did not go stay in sight
            outgoing = outgoing.filter { loopRows["send:" + $0.source]?.bad == true }
            await listLoops()
            loopStatus = text
        }
    }

    func delete(_ loop: Board.Loop) async {
        guard !loopsBusy else { return }
        let preferred = host
        if case .failure(let f) = await Task.detached(operation: { await Board.deleteLoop(loop.name, host: preferred) }).value {
            await listLoops()
            loopStatus = f.text
            return
        }
        await listLoops()
    }

    // "Loop 0007 A, 120 BPM, 4 bars, 2026-11-28 14.05.wav" -> "Loop 7 · A" and "120 BPM · 4 bars · 0:08 · 1.5 MB · 2026-11-28 14:05"
    static func info(_ loop: Board.Loop) -> (title: String, meta: String) {
        let length = clock(max(0, Double(loop.size - 512) / 192_000)), size = String(format: "%.1f MB", Double(loop.size) / 1_048_576)
        guard let m = Board.loopName(loop.name) else { return ((loop.name as NSString).deletingPathExtension, [length, size].joined(separator: " · ")) }
        var parts = m.rest.components(separatedBy: ", ")
        var date = ""
        if let last = parts.last, last.range(of: #"^\d{4}-\d\d-\d\d \d\d\.\d\d$"#, options: .regularExpression) != nil {
            parts.removeLast()
            date = String(last.dropLast(3)) + ":" + last.suffix(2)
        }
        let what = parts.filter { $0.range(of: #"^\d+(\.\d+)? s$"#, options: .regularExpression) == nil }
        return ("Loop \(m.number) · \(m.part)", (what + [length, size, date]).filter { !$0.isEmpty }.joined(separator: " · "))
    }

    // the order of the Mac: the ones sent from a phone or Mac first (by name), then the board's own, newest first
    var sortedLoops: [Board.Loop] {
        loops.sorted { a, b in
            if a.fromPhone != b.fromPhone { return a.fromPhone }
            if a.fromPhone { return Self.info(a).title.localizedCompare(Self.info(b).title) == .orderedAscending }
            let ma = Board.loopName(a.name), mb = Board.loopName(b.name)
            if ma?.number != mb?.number { return (ma?.number ?? 0) > (mb?.number ?? 0) }
            return (ma?.part ?? "") < (mb?.part ?? "")
        }
    }
}

extension UIImage {
    // drawn upright (a JPEG with an EXIF turn gives its CGImage unturned)
    var upright: UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }
}

// ---- The sheet ----

struct BoardSheet: View {
    @Environment(JamModel.self) private var jam
    private let board = BoardModel.shared
    @State private var tab = UserDefaults.standard.string(forKey: "boardTab") == "loops" ? "loops" : "tracks"   // -boardTab loops: tests
    @State private var choosing = false
    @State private var deleting: Board.Loop?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Nano Board").font(.plex(17, bold: true)).foregroundStyle(Theme.text)
                Spacer()
                SegBox(height: 34) {
                    Seg(title: "Send tracks", on: tab == "tracks", width: nil, divider: false) { tab = "tracks" }
                    Seg(title: "Loops", on: tab == "loops", width: nil) { tab = "loops" }
                }
                .fixedSize()
            }
            if tab == "tracks" { tracks } else { loops }
        }
        .padding(20)
        .background(Color(hex: 0x111315))
        .task(id: tab) { if tab == "loops" && !board.loopsBusy { await board.listLoops() } }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await board.sendLoops(urls) } }
        }
        .alert("Delete it on the board?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { loop in
            Button("Delete", role: .destructive) { Task { await board.delete(loop) } }
            Button("Cancel", role: .cancel) {}
        } message: { loop in
            Text("“\(BoardModel.info(loop).title)” is gone from the card then" +
                 (loop.fromPhone ? " (the file it came from stays)." : board.onPhone.contains(loop.name) ? " (the copy on the iPhone stays)." : " – it is not on the iPhone."))
        }
    }

    // ---- Send tracks ----

    private var tracks: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(board.trackStatus).font(.plex(12.5)).foregroundStyle(Color(hex: 0x9AA0A6)).fixedSize(horizontal: false, vertical: true)
            rows {
                if jam.tracks.isEmpty { empty("Choose a folder first: its tracks go to the board.") }
                ForEach(jam.tracks) { track in
                    row(title: board.boardNames[track.id] ?? track.name, meta: nil, row: board.trackRows[track.id])
                }
            }
            HStack(spacing: 12) {
                Button { board.everything.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: board.everything ? "checkmark.square.fill" : "square").font(.system(size: 16))
                        Text("Also the tracks the board has already").font(.plex(12.5)).lineLimit(2)
                    }
                    .foregroundStyle(Color(hex: 0xC8CCD1))
                }
                .buttonStyle(.plain)
                Spacer(minLength: 8)
                PrimaryButton(title: board.sending ? "Sending …" : "Send", symbol: "arrow.up") { Task { await board.send(jam) } }
                    .disabled(board.sending || jam.tracks.isEmpty)
                    .opacity(board.sending || jam.tracks.isEmpty ? 0.5 : 1)
            }
        }
    }

    // ---- Loops ----

    private var loops: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(board.loopStatus).font(.plex(12.5)).foregroundStyle(Color(hex: 0x9AA0A6)).fixedSize(horizontal: false, vertical: true)
            rows {
                ForEach(board.outgoing, id: \.source) { o in
                    row(title: (o.name as NSString).deletingPathExtension, meta: o.meta.isEmpty ? o.source : o.meta, row: board.loopRows["send:" + o.source])
                }
                ForEach(board.sortedLoops.filter { l in !board.outgoing.contains { $0.name == l.name } }) { loop in
                    let info = BoardModel.info(loop)
                    let status = board.loopRows[loop.name] ?? BoardModel.Row(status: loop.fromPhone ? "sent to the board" : board.onPhone.contains(loop.name) ? "on the iPhone" : "new")
                    row(title: info.title, meta: info.meta, row: status) {
                        Button { deleting = loop } label: {
                            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .disabled(board.loopsBusy)
                    }
                }
                if board.loops.isEmpty && board.outgoing.isEmpty && board.looper != nil { empty("No loops on the board’s card yet.") }
            }
            HStack(spacing: 10) {
                Button { choosing = true } label: {
                    Text("Send loops…").font(.plex(13, bold: true)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 14).frame(height: 36)
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.controlBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(board.loopsBusy || board.looper == nil)
                .opacity(board.loopsBusy || board.looper == nil ? 0.5 : 1)
                Spacer(minLength: 8)
                let fresh = board.freshLoops.count
                PrimaryButton(title: fresh > 0 ? "Download \(fresh) " + (fresh == 1 ? "loop" : "loops") : "Download", symbol: "arrow.down") {
                    Task { await board.download() }
                }
                .disabled(board.loopsBusy || fresh == 0)
                .opacity(board.loopsBusy || fresh == 0 ? 0.5 : 1)
            }
            if let looper = board.looper {
                Text("A part of the board’s looper holds \(String(format: "%.1f", Double(looper.max) / 48000)) s; anything that is not 48 kHz / 16 bit / stereo is converted first.")
                    .font(.plex(11.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // ---- Rows ----

    private func rows<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView { LazyVStack(spacing: 2) { content() }.padding(6) }
            .frame(maxHeight: .infinity)
            .background(Color(hex: 0x0D0F11), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.cardBorder, lineWidth: 1))
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.plex(13)).foregroundStyle(Theme.muted).padding(20).frame(maxWidth: .infinity)
    }

    private func row(title: String, meta: String?, row: BoardModel.Row?) -> some View {
        self.row(title: title, meta: meta, row: row) { EmptyView() }
    }

    private func row<Trailing: View>(title: String, meta: String?, row: BoardModel.Row?, @ViewBuilder trailing: () -> Trailing) -> some View {
        let moving = row?.progress != nil && (row?.status == "sending" || row?.status == "downloading")
        let status = row.map { moving ? $0.status + " \(Int((($0.progress ?? 0) * 100).rounded())) %" : $0.status } ?? ""
        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.plex(13.5)).foregroundStyle(Color(hex: 0xD6D6D6)).lineLimit(1)
                    if let meta, !meta.isEmpty { Text(meta).font(.plex(11)).foregroundStyle(Theme.faint).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Text(status).font(.plex(11.5)).lineLimit(2).multilineTextAlignment(.trailing)
                    .foregroundStyle(row?.bad == true ? Theme.red : row?.ok == true ? Theme.green : Theme.muted)
                trailing()
            }
            if moving, let p = row?.progress {
                GeometryReader { g in
                    Capsule().fill(Theme.divider).overlay(alignment: .leading) { Capsule().fill(Theme.text).frame(width: g.size.width * p) }
                }
                .frame(height: 3)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(minHeight: 40)
    }
}
