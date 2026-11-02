import CoreText
import SwiftUI

// The look of the Nano Cortex Editor and the Mac app: black, IBM Plex Sans, light filled controls, segmented boxes,
// round chips, cards with a thin border.
enum Theme {
    static let bg = Color.black
    static let text = Color(hex: 0xF2F2F2)
    static let muted = Color(hex: 0x8E9297)
    static let faint = Color(hex: 0x6F747A)
    static let green = Color(hex: 0x45F862)
    static let amber = Color(hex: 0xFFB02E)
    static let red = Color(hex: 0xFF5A4D)
    static let card = Color(red: 14 / 255, green: 16 / 255, blue: 18 / 255).opacity(0.92)
    static let cardBorder = Color(hex: 0x24282C)
    static let controlBorder = Color(hex: 0x3A3D40)
    static let divider = Color(hex: 0x2B2F33)
    static let lit = Color(hex: 0xECECEC)
    static let litText = Color(hex: 0x0D0F11)
    static let bar = Color(hex: 0x08090A)
    static let control = LinearGradient(colors: [Color(hex: 0x191B1D), Color(hex: 0x111315)], startPoint: .top, endPoint: .bottom)

    static func registerFonts() {
        for name in ["IBMPlexSans-Medium", "IBMPlexSans-SemiBold"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") ?? Bundle.module.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// the PostScript names of these files are shortened
let plexMedium = "IBMPlexSans-Medm", plexBold = "IBMPlexSans-SmBld"

extension Font {
    // IBM Plex Sans (Medium for text, SemiBold for what stands out), digits of equal width

    static func plex(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? plexBold : plexMedium, size: size).monospacedDigit()
    }
}

// "TRACK 3 OF 18": small letters with wide spacing
struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.plex(10.5)).tracking(1.7).foregroundStyle(Theme.muted).lineLimit(1)
    }
}

// An icon button of the top bar: 40 pt, filled light when "on"
struct IconButton: View {
    let symbol: String
    var on = false
    var size: CGFloat = 40
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .medium))
                .frame(width: size, height: size)
                .foregroundStyle(on ? Theme.litText : Color(hex: 0xD6D6D6))
                .background(on ? AnyShapeStyle(Theme.lit) : AnyShapeStyle(Theme.control), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Theme.lit : Theme.controlBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// One frame with segments, as A | B in the editor's top bar: the active segment filled light
struct SegBox<Content: View>: View {
    var height: CGFloat = 40
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 0) { content }
            .frame(height: height)
            .background(Theme.control, in: RoundedRectangle(cornerRadius: 10))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.controlBorder, lineWidth: 1))
    }
}

struct Seg: View {
    var symbol: String?
    var title: String?
    var on = false
    var width: CGFloat? = 44
    var divider = true
    let action: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            if divider { Rectangle().fill(Theme.divider).frame(width: 1) }
            Button(action: action) {
                Group {
                    if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .medium)) }
                    else { Text(title ?? "").font(.plex(13, bold: on)) }
                }
                .frame(minWidth: width, maxWidth: width == nil ? nil : width, maxHeight: .infinity)
                .padding(.horizontal, width == nil ? 14 : 0)
                .foregroundStyle(on ? Theme.litText : Color(hex: 0xD6D6D6))
                .background(on ? Theme.lit : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// "− | −21.0 LUFS · ALL | +": a value with its steps (tapping the value clears it, where that means something)
struct StepperBox: View {
    let value: String
    let unit: String
    var dimmed = false
    var onClear: (() -> Void)?
    let minus: () -> Void
    let plus: () -> Void
    var body: some View {
        SegBox {
            Seg(title: "−", width: 38, divider: false, action: minus)
            Rectangle().fill(Theme.divider).frame(width: 1)
            Button { onClear?() } label: {
                ViewThatFits(in: .horizontal) {
                    valueLine(unit)
                    valueLine(String(unit.split(separator: "·").first ?? "").trimmingCharacters(in: .whitespaces))
                    valueLine("")
                }
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onClear == nil)
            Seg(title: "+", width: 38, action: plus)
        }
    }

    private func valueLine(_ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value).font(.plex(14, bold: true)).foregroundStyle(dimmed ? Theme.muted : Theme.text)
            if !unit.isEmpty { Text(unit.uppercased()).font(.plex(9.5)).tracking(1.2).foregroundStyle(Theme.muted) }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

struct Chip: View {
    var strong: String?
    let text: String
    var warn = false
    var body: some View {
        HStack(spacing: 5) {
            if let strong { Text(strong).font(.plex(12, bold: true)).foregroundStyle(Theme.text) }
            Text(text).font(.plex(12)).foregroundStyle(warn ? Theme.amber : Color(hex: 0xC8CCD1))
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Color(hex: 0x121416), in: Capsule())
        .overlay(Capsule().stroke(warn ? Color(hex: 0x5A4316) : Color(hex: 0x2C3035), lineWidth: 1))
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder let content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.cardBorder, lineWidth: 1))
    }
}

// a light pill button ("Choose folder", "New measurement")
struct PrimaryButton: View {
    let title: String
    var symbol: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
                Text(title).font(.plex(13.5, bold: true))
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .foregroundStyle(Theme.litText)
            .background(Theme.lit, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }
}

// The editor's toggle switch
struct ToggleSwitch: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(on ? Theme.text : Color(hex: 0x1A1D20))
                .overlay(Capsule().stroke(on ? Theme.text : Color(hex: 0x3A3F45), lineWidth: 1))
                .frame(width: 46, height: 26)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(on ? Theme.litText : Color(hex: 0x7D8287)).frame(width: 20, height: 20).padding(3)
                }
                .animation(.easeOut(duration: 0.15), value: on)
        }
        .buttonStyle(.plain)
    }
}
