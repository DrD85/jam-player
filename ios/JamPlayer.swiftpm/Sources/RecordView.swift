import SwiftUI
import UIKit

// The turntable: the record with the track's cover as its label (or a drawn label in a colour of its own with the track
// and folder name), turning at 33⅓ while a track plays and running up and down like a real one; the light on it stays
// where it is; the tonearm goes from the outer to the inner groove with the time. As in the Mac app.
struct Turntable: View {
    let disc: CGFloat
    let cover: UIImage?
    let title: String
    let folder: String
    let hasTrack: Bool
    let spinning: Bool
    let armAngle: Double     // degrees: -7 off the record, 13 … 32 on it

    var body: some View {
        ZStack(alignment: .topLeading) {
            // the platter under the record
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0x1B1D20), Color(hex: 0x101113), Color(hex: 0x0A0A0B)], center: .center, startRadius: disc * 0.36, endRadius: disc * 0.54))
                .overlay(Circle().stroke(Color(hex: 0x24272B), lineWidth: 1))
                .frame(width: disc * 1.07, height: disc * 1.07)
                .offset(x: -disc * 0.035, y: -disc * 0.035)
                .shadow(color: .black.opacity(0.7), radius: disc * 0.06, y: disc * 0.05)
            SpinningRecord(image: RecordArt.image(size: disc, cover: cover, title: hasTrack ? title : "Jam Player",
                                                  folder: hasTrack ? folder : "choose a folder", colour: hasTrack ? RecordArt.colour(title) : UIColor(white: 0.21, alpha: 1)),
                           spinning: spinning)
                .frame(width: disc, height: disc)
            // the light stays where it is while the record turns
            Circle()
                .fill(AngularGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .clear, location: 0.06), .init(color: .white.opacity(0.09), location: 0.11),
                    .init(color: .clear, location: 0.17), .init(color: .clear, location: 0.5), .init(color: .white.opacity(0.07), location: 0.61),
                    .init(color: .clear, location: 0.67), .init(color: .clear, location: 1)
                ], center: .center, angle: .degrees(-70)))
                .mask(Circle().strokeBorder(lineWidth: disc * 0.325).padding(disc * 0.01))
                .frame(width: disc, height: disc)
                .allowsHitTesting(false)
            Tonearm()
                .frame(width: disc * 0.3, height: disc * 0.825)
                .rotationEffect(.degrees(armAngle), anchor: UnitPoint(x: 0.5, y: 12.0 / 110))
                .shadow(color: .black.opacity(0.55), radius: disc * 0.02, y: disc * 0.025)
                .offset(x: disc * 0.875, y: -disc * 0.03)
                .animation(.timingCurve(0.3, 0.7, 0.3, 1, duration: 0.9), value: armAngle)
        }
        .frame(width: disc * 1.16, height: disc, alignment: .topLeading)
    }
}

// The tonearm, drawn in a box of 40 x 110 (pivot at 20, 12) like the Mac app's SVG
struct Tonearm: View {
    var body: some View {
        Canvas { context, size in
            let k = size.width / 40
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            context.fill(Path(roundedRect: CGRect(origin: p(16.2, 0.5), size: CGSize(width: 7.6 * k, height: 6.5 * k)), cornerRadius: 1.6 * k), with: .color(Color(hex: 0x2B2E32)))
            context.fill(Path(ellipseIn: CGRect(origin: p(10.5, 2.5), size: CGSize(width: 19 * k, height: 19 * k))),
                         with: .radialGradient(Gradient(colors: [Color(hex: 0x3A3E43), Color(hex: 0x16181A)]), center: p(18, 8), startRadius: 0, endRadius: 11 * k))
            context.stroke(Path(ellipseIn: CGRect(origin: p(10.5, 2.5), size: CGSize(width: 19 * k, height: 19 * k))), with: .color(Color(hex: 0x3C4045)), lineWidth: 0.6 * k)
            context.fill(Path(ellipseIn: CGRect(origin: p(15.8, 7.8), size: CGSize(width: 8.4 * k, height: 8.4 * k))), with: .color(Color(hex: 0x0E0F10)))
            var tube = Path()
            tube.move(to: p(20, 12))
            tube.addLine(to: p(19.2, 70))
            tube.addQuadCurve(to: p(15.6, 91), control: p(18.9, 82))
            context.stroke(tube, with: .linearGradient(Gradient(colors: [Color(hex: 0x8D9298), Color(hex: 0xE9ECEF), Color(hex: 0x7C8187)]), startPoint: p(17, 50), endPoint: p(21, 50)),
                           style: StrokeStyle(lineWidth: 2.1 * k, lineCap: .round))
            var head = context
            head.translateBy(x: 15.6 * k, y: 91 * k)
            head.rotate(by: .degrees(22))
            head.fill(Path(roundedRect: CGRect(x: -3 * k, y: -1.5 * k, width: 6 * k, height: 12 * k), cornerRadius: 1.2 * k), with: .color(Color(hex: 0x2A2D31)))
            head.stroke(Path(roundedRect: CGRect(x: -3 * k, y: -1.5 * k, width: 6 * k, height: 12 * k), cornerRadius: 1.2 * k), with: .color(Color(hex: 0x5B6066)), lineWidth: 0.5 * k)
            head.fill(Path(roundedRect: CGRect(x: -2 * k, y: 8 * k, width: 4 * k, height: 3.4 * k), cornerRadius: 0.6 * k), with: .color(Theme.green.opacity(0.85)))
            context.fill(Path(ellipseIn: CGRect(origin: p(18.5, 10.5), size: CGSize(width: 3 * k, height: 3 * k))), with: .color(Color(hex: 0xCFD3D7)))
        }
    }
}

// The record as a picture, drawn once per track and size; Core Animation turns it.
enum RecordArt {
    private static var cache: (key: String, image: UIImage)?

    // a colour of its own for a track without a picture (as in the Mac app: hsl(hash % 360, 34 %, 38 %))
    static func colour(_ name: String) -> UIColor {
        var hash: UInt32 = 0
        for scalar in name.unicodeScalars { hash = hash &* 31 &+ scalar.value }
        let h = Double(hash % 360) / 360, s = 0.34, l = 0.38
        let v = l + s * min(l, 1 - l), sv = v == 0 ? 0 : 2 * (1 - l / v)
        return UIColor(hue: h, saturation: sv, brightness: v, alpha: 1)
    }

    static func image(size: CGFloat, cover: UIImage?, title: String, folder: String, colour: UIColor) -> UIImage {
        let key = "\(Int(size))|\(cover.map { ObjectIdentifier($0).hashValue } ?? 0)|\(title)|\(folder)"
        if let cache, cache.key == key { return cache.image }
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { ctx in
            let c = ctx.cgContext
            let r = size / 2, centre = CGPoint(x: r, y: r)
            func circle(_ radius: CGFloat) -> CGRect { CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2) }
            UIColor(white: 0.05, alpha: 1).setFill()
            c.fillEllipse(in: circle(r))
            // grooves
            var radius = r * 0.965
            var odd = false
            c.setLineWidth(max(0.5, size / 900))
            while radius > r * 0.36 {
                (odd ? UIColor(white: 0.055, alpha: 1) : UIColor(white: 0.1, alpha: 1)).setStroke()
                c.strokeEllipse(in: circle(radius))
                radius -= max(1.1, size / 380)
                odd.toggle()
            }
            // the gaps between songs and the rim
            UIColor(white: 1, alpha: 0.05).setStroke()
            c.setLineWidth(max(1, size / 400))
            for f in [0.635, 0.797] as [CGFloat] { c.strokeEllipse(in: circle(r * f)) }
            UIColor(white: 0.17, alpha: 1).setStroke()
            c.setLineWidth(max(1, size / 300))
            c.strokeEllipse(in: circle(r * 0.975))
            // a faint uneven sheen that turns with the record, so the turning shows
            for (start, width, alpha) in [(0.0, 0.12, 0.035), (0.31, 0.16, 0.02), (0.66, 0.17, 0.03)] as [(Double, Double, CGFloat)] {
                c.move(to: centre)
                c.addArc(center: centre, radius: r * 0.96, startAngle: start * 2 * .pi, endAngle: (start + width) * 2 * .pi, clockwise: false)
                c.closePath()
                UIColor(white: 1, alpha: alpha).setFill()
                c.fillPath()
            }
            // the label
            let labelR = r * 0.36
            c.saveGState()
            c.addEllipse(in: circle(labelR))
            c.clip()
            if let cover {
                let scale = max(labelR * 2 / cover.size.width, labelR * 2 / cover.size.height)
                let w = cover.size.width * scale, h = cover.size.height * scale
                cover.draw(in: CGRect(x: centre.x - w / 2, y: centre.y - h / 2, width: w, height: h))
            } else {
                colour.setFill()
                c.fill(circle(labelR))
                let ink = UIColor(red: 1, green: 0.98, blue: 0.94, alpha: 0.92)
                let d = labelR * 2
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                style.lineBreakMode = .byTruncatingTail
                let titleFont = UIFont(name: plexBold, size: d * 0.076) ?? .boldSystemFont(ofSize: d * 0.076)
                let titleText = NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: ink, .paragraphStyle: style])
                let titleBox = CGRect(x: centre.x - d * 0.36, y: centre.y - d * 0.15 - titleFont.lineHeight * 2, width: d * 0.72, height: titleFont.lineHeight * 2.1)
                titleText.draw(with: titleBox, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                let small = UIFont(name: plexMedium, size: d * 0.052) ?? .systemFont(ofSize: d * 0.052)
                let folderText = NSAttributedString(string: folder.uppercased(), attributes: [.font: small, .foregroundColor: ink.withAlphaComponent(0.75), .kern: d * 0.007, .paragraphStyle: style])
                folderText.draw(with: CGRect(x: centre.x - d * 0.34, y: centre.y + d * 0.15, width: d * 0.68, height: small.lineHeight * 1.2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                let speed = NSAttributedString(string: "33⅓", attributes: [.font: UIFont(name: plexMedium, size: d * 0.05) ?? .systemFont(ofSize: d * 0.05), .foregroundColor: ink.withAlphaComponent(0.7)])
                speed.draw(at: CGPoint(x: centre.x + d * 0.24, y: centre.y - d * 0.035))
                UIColor(white: 0, alpha: 0.18).setStroke()
                c.setLineWidth(max(1, d * 0.01))
                c.strokeEllipse(in: circle(labelR * 0.94))
            }
            c.restoreGState()
            UIColor(white: 0, alpha: 0.35).setStroke()
            c.setLineWidth(max(1, size / 250))
            c.strokeEllipse(in: circle(labelR))
            // the spindle
            let spindle = circle(size * 0.013)
            c.saveGState()
            c.addEllipse(in: spindle)
            c.clip()
            c.drawRadialGradient(CGGradient(colorsSpace: nil, colors: [UIColor(white: 0.95, alpha: 1).cgColor, UIColor(white: 0.6, alpha: 1).cgColor, UIColor(white: 0.3, alpha: 1).cgColor] as CFArray, locations: [0, 0.45, 1])!,
                                 startCenter: CGPoint(x: spindle.minX + spindle.width * 0.35, y: spindle.minY + spindle.height * 0.35), startRadius: 0,
                                 endCenter: centre, endRadius: spindle.width / 2, options: [])
            c.restoreGState()
        }
        cache = (key, image)
        return image
    }
}

// The picture turned by Core Animation at 33⅓ rpm (1.8 s a turn); only its speed is changed, in steps of 50 ms - up in
// 0.7 s, down in 1.6 s. Nothing is redrawn while it turns.
struct SpinningRecord: UIViewRepresentable {
    let image: UIImage
    let spinning: Bool

    func makeUIView(context: Context) -> SpinView { SpinView(frame: .zero) }

    func updateUIView(_ view: SpinView, context: Context) {
        if view.image !== image { view.image = image }
        view.setSpinning(spinning)
    }
}

final class SpinView: UIImageView {
    private var rate: Float = 0
    private var target: Float = 0
    private var ramp: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFit
        layer.speed = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { addSpin() }
    }

    func setSpinning(_ on: Bool) {
        let next: Float = on ? 1 : 0
        guard next != target else { return }
        target = next
        addSpin()
        ramp?.invalidate()
        let step: Float = on ? 0.05 / 0.7 : 0.05 / 1.6
        ramp = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.rate = self.target > self.rate ? min(self.target, self.rate + step) : max(self.target, self.rate - step)
            self.setSpeed(self.rate)
            if self.rate == self.target { timer.invalidate() }
        }
    }

    private func addSpin() {
        guard layer.animation(forKey: "spin") == nil else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * Double.pi
        spin.duration = 1.8
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        layer.add(spin, forKey: "spin")
    }

    // a new speed from where the record is now (no jump)
    private func setSpeed(_ speed: Float) {
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.timeOffset = now
        layer.beginTime = CACurrentMediaTime()
        layer.speed = speed
    }
}
