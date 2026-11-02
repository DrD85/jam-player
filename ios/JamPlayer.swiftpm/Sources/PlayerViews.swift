import SwiftUI
import AVKit

// The parts of the player that every layout uses.

struct Brand: View {
    var showVersion = true
    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(RadialGradient(stops: [.init(color: Theme.text, location: 0), .init(color: Theme.text, location: 0.18), .init(color: Theme.green, location: 0.2),
                                             .init(color: Theme.green, location: 0.6), .init(color: Color(hex: 0x111111), location: 0.62), .init(color: Color(hex: 0x1C1D1F), location: 0.7)],
                                     center: .center, startRadius: 0, endRadius: 14))
                .frame(width: 26, height: 26)
                .overlay(Circle().stroke(Color(hex: 0x333333), lineWidth: 1))
            Text("JAM PLAYER").font(.plex(14, bold: true)).tracking(2.2).foregroundStyle(Theme.text).lineLimit(1).fixedSize()
            if showVersion {
                Text(appVersion).font(.plex(9.5)).tracking(1.2).foregroundStyle(Color(hex: 0x8A8A8A))
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .overlay(Capsule().stroke(Color(hex: 0x3A3A3A), lineWidth: 1))
            }
        }
    }
}

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0"

// The folder button: a folder from the Files app (iCloud Drive too), or the app's own folder
struct FolderButton: View {
    @Environment(JamModel.self) private var jam
    @State private var choosing = false
    var body: some View {
        Menu {
            Button { choosing = true } label: { Label("Choose a folder …", systemImage: "folder") }
            Button { jam.openAppFolder() } label: { Label("Jam Player's own folder", systemImage: "iphone") }
        } label: {
            Image(systemName: "folder")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 40, height: 40)
                .foregroundStyle(Color(hex: 0xD6D6D6))
                .background(Theme.control, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.controlBorder, lineWidth: 1))
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { jam.open(url) }
        }
    }
}

// iOS chooses the output itself (the Nano when it is plugged in); this is the system's own output menu
struct OutputButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor(white: 0.84, alpha: 1)
        view.activeTintColor = UIColor(red: 0.27, green: 0.97, blue: 0.38, alpha: 1)
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

struct NowPlaying: View {
    @Environment(JamModel.self) private var jam
    var titleSize: CGFloat = 28
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let track = jam.track {
                Eyebrow(text: "Track \(jam.index + 1) of \(jam.tracks.count)" + (jam.playing ? " · playing" : jam.loading ? " · getting it ready" : ""))
                Text(track.name).font(.plex(titleSize, bold: true)).foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.7)
                let sub = [track.artist, track.album.isEmpty ? jam.folderName : track.album].filter { !$0.isEmpty }.joined(separator: " · ")
                Text(sub).font(.plex(13.5)).foregroundStyle(Color(hex: 0x9AA0A6)).lineLimit(1)
                chips(track).padding(.top, compact ? 2 : 8)
            } else {
                Eyebrow(text: "No folder yet")
                Text("Choose the folder with your jam tracks").font(.plex(titleSize * 0.8, bold: true)).foregroundStyle(Theme.text).lineLimit(3)
                Text("Every track is measured once and played at one loudness, so you never touch a volume between two songs.")
                    .font(.plex(13)).foregroundStyle(Color(hex: 0x9AA0A6)).fixedSize(horizontal: false, vertical: true)
                ChooseFolder().padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func chips(_ track: Track) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let error = track.error { Chip(text: error, warn: true) }
                else if let loud = track.loud {
                    let g = jam.gain(track), b = jam.bass(track), t = jam.trim(track)
                    Chip(strong: db(loud.lufs), text: "LUFS")
                    if abs(b) >= JamModel.bassNoteDb { Chip(text: (b > 0 ? "much bass " : "little bass ") + db(b, signed: true) + " dB") }
                    if t != 0 { Chip(text: "by ear " + db(t, signed: true) + " dB") }
                    Chip(strong: db(g.db, signed: true), text: "dB played")
                    if g.limited { Chip(text: "peaks allow no more", warn: true) }
                } else { Chip(text: "measuring …") }
            }
        }
    }
}

struct ChooseFolder: View {
    @Environment(JamModel.self) private var jam
    @State private var choosing = false
    var body: some View {
        HStack(spacing: 10) {
            PrimaryButton(title: "Choose folder", symbol: "folder") { choosing = true }
            Button("Own folder") { jam.openAppFolder() }.font(.plex(13)).foregroundStyle(Theme.muted)
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { jam.open(url) }
        }
    }
}

// The time line: tap or drag to jump
struct Scrub: View {
    @Environment(JamModel.self) private var jam
    @State private var dragging: Double?

    var body: some View {
        HStack(spacing: 10) {
            Text(clock(dragging ?? jam.time)).font(.plex(11)).foregroundStyle(Theme.muted).frame(minWidth: 32, alignment: .leading)
            GeometryReader { geo in
                let fraction = jam.duration > 0 ? min(1, max(0, (dragging ?? jam.time) / jam.duration)) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0x2A2E33)).frame(height: 4)
                    Capsule().fill(Color(hex: 0xE6E8EA)).frame(width: geo.size.width * fraction, height: 4)
                    Circle().fill(.white).frame(width: dragging == nil ? 0 : 12, height: 12).offset(x: geo.size.width * fraction - 6)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard jam.duration > 0 else { return }
                        dragging = min(1, max(0, value.location.x / geo.size.width)) * jam.duration
                    }
                    .onEnded { _ in
                        if let target = dragging { jam.seek(to: target) }
                        dragging = nil
                    })
            }
            .frame(height: 22)
            Text(clock(jam.duration > 0 ? jam.duration : .nan)).font(.plex(11)).foregroundStyle(Theme.muted).frame(minWidth: 32, alignment: .trailing)
        }
    }
}

struct Transport: View {
    @Environment(JamModel.self) private var jam
    var body: some View {
        let willPlay = jam.playing || (jam.loading && jam.intent)
        SegBox {
            Seg(symbol: "backward.end", width: 46, divider: false) { jam.step(-1) }
            Seg(symbol: willPlay ? "pause" : "play", on: willPlay, width: 60) { jam.track == nil ? () : jam.playPause() }
            Seg(symbol: "forward.end", width: 46) { jam.step(1) }
        }
    }
}

struct Levels: View {
    @Environment(JamModel.self) private var jam
    var body: some View {
        let trim = jam.trim(jam.track)
        HStack(spacing: 8) {
            StepperBox(value: db(trim, signed: true), unit: "dB · track", dimmed: trim == 0, onClear: trim == 0 ? nil : { jam.setTrim(0) },
                       minus: { jam.nudgeTrim(-0.5) }, plus: { jam.nudgeTrim(0.5) })
                .opacity(jam.track == nil ? 0.45 : 1)
                .disabled(jam.track == nil)
            StepperBox(value: db(jam.target), unit: "LUFS · all", minus: { jam.nudgeTarget(-0.5) }, plus: { jam.nudgeTarget(0.5) })
        }
    }
}

struct RepeatButton: View {
    @Environment(JamModel.self) private var jam
    var body: some View {
        @Bindable var jam = jam
        IconButton(symbol: "repeat", on: jam.repeatTrack) { jam.repeatTrack.toggle() }
    }
}

// The track list: rows made once per folder; it scrolls to the current track only when that changes
struct TrackList: View {
    @Environment(JamModel.self) private var jam

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if jam.tracks.isEmpty {
                        Text("The tracks of the folder show up here.").font(.plex(13)).foregroundStyle(Theme.muted).padding(26)
                    }
                    ForEach(Array(jam.tracks.enumerated()), id: \.element.id) { i, track in
                        row(i, track).id(track.id)
                    }
                }
                .padding(6)
            }
            .onChange(of: jam.index) { _, i in
                guard jam.tracks.indices.contains(i) else { return }
                withAnimation(.easeOut(duration: 0.25)) { reader.scrollTo(jam.tracks[i].id) }
            }
        }
    }

    private func row(_ i: Int, _ track: Track) -> some View {
        let current = i == jam.index
        return Button { jam.load(i, play: true) } label: {
            HStack(spacing: 8) {
                Group {
                    if current { Image(systemName: "play").font(.system(size: 11, weight: .semibold)).foregroundStyle(jam.playing ? Theme.green : Theme.text) }
                    else { Text("\(i + 1)").font(.plex(12)).foregroundStyle(Theme.faint) }
                }
                .frame(width: 24)
                Text(track.name).font(.plex(14, bold: current)).foregroundStyle(track.error != nil ? Theme.faint : current ? .white : Color(hex: 0xD6D6D6)).lineLimit(1)
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {   // the short note where the full one has no room
                    Text(jam.note(track)).lineLimit(1).fixedSize()
                    Text(jam.note(track, withDetails: false)).lineLimit(1)
                }
                .font(.plex(11.5)).foregroundStyle(track.error != nil ? Theme.faint : Theme.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(current ? Color(hex: 0x202428) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// The list's head: folder name, how many, the level
struct ListHead: View {
    @Environment(JamModel.self) private var jam
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(jam.folderName.isEmpty ? "No folder yet" : jam.folderName).font(.plex(15, bold: true)).foregroundStyle(Theme.text).lineLimit(1)
            let trimmed = jam.tracks.filter { jam.trim($0) != 0 }.count
            Text(jam.tracks.isEmpty ? "Choose a folder" : "\(jam.tracks.count) tracks"
                 + (jam.measuring > 0 ? " · measuring \(jam.measuring) …" : " · levelled to \(db(jam.target)) LUFS")
                 + (trimmed > 0 ? " · \(trimmed) set by ear" : ""))
                .font(.plex(11.5)).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }
}

// The angle of the tonearm: off the record until a track has started, then from the outer to the inner groove
extension JamModel {
    var armAngle: Double {
        let on = track != nil && !loading && (playing || time > 0.05)
        guard on else { return -7 }
        let progress = duration > 0 ? min(1, max(0, time / duration)) : 0
        return ((13 + 19 * progress) * 3).rounded() / 3   // (a hair at a time: no need to move it four times a second)
    }
}
