import AppKit
import SwiftUI

/// Splurter's look for the menu-bar popover: Material 3 tonal colours (one blue-violet seed, a rose and a green accent), very round
/// shapes, and a few expressive details (a wavy progress line, a play button that changes shape, pill sliders). Colours follow light/dark.
enum M3 {
    private static func c(_ l: UInt32, _ d: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: d) : NSColor(hex: l) })
    }
    static let surface = c(0xF8F6FD, 0x1C1B22)
    static let container = c(0xEEEBF6, 0x27262F)
    static let containerHigh = c(0xE3E0EF, 0x32313B)
    static let primary = c(0x4355C9, 0xBAC3FF)
    static let onPrimary = c(0xFFFFFF, 0x0B1670)
    static let primaryContainer = c(0xDDE0FF, 0x2E3CA6)
    static let onPrimaryContainer = c(0x00105C, 0xDDE0FF)
    static let secondaryContainer = c(0xDEDFF5, 0x434459)
    static let onSecondaryContainer = c(0x171A2C, 0xDEDFF5)
    static let tertiaryContainer = c(0xFFD8E4, 0x5A3646)
    static let onTertiaryContainer = c(0x3A0A1E, 0xFFD8E4)
    static let successContainer = c(0xC9EFCF, 0x1C4A2A)
    static let onSuccessContainer = c(0x00210C, 0xC9EFCF)
    static let danger = c(0xBA1A1A, 0xFFB4AB)
    static let text = c(0x1B1B21, 0xE6E1EA)
    static let text2 = c(0x47464F, 0xC9C5D1)
    static let text3 = c(0x77757F, 0x938F9B)
    static let radius: CGFloat = 28
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

/// Springy press, the same on every button.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1).animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// A round (or rounded) tonal button with an SF Symbol.
struct IconButton: View {
    let icon: String, size: CGFloat
    var fill: Color = M3.containerHigh, ink: Color = M3.text, radius: CGFloat? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(ink)
                .frame(width: size, height: size).background(fill, in: RoundedRectangle(cornerRadius: radius ?? size / 2, style: .continuous))
        }.buttonStyle(PressStyle())
    }
}

/// Material 3 switch: a pill that fills when on, with a thumb that grows and shows a check.
struct M3SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        return Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? M3.primary : M3.containerHigh)
                    .overlay(Capsule().strokeBorder(M3.text3.opacity(on ? 0 : 0.7), lineWidth: 1.5))
                Circle().fill(on ? M3.onPrimary : M3.text3).frame(width: on ? 22 : 14, height: on ? 22 : 14)
                    .overlay(Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(M3.primary).opacity(on ? 1 : 0))
                    .padding(.horizontal, on ? 4 : 7)
            }.frame(width: 44, height: 28)
        }.buttonStyle(.plain).animation(.spring(response: 0.3, dampingFraction: 0.72), value: on)
    }
}

/// A thick pill you drag, like the expressive volume slider: the fill grows from the left and carries the icon.
struct PillSlider: View {
    @Binding var value: Double
    let icon: String
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(M3.containerHigh)
                Capsule().fill(M3.primary).frame(width: max(36, g.size.width * value))
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(M3.onPrimary).frame(width: 36)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value = min(max(($0.location.x - 18) / max(g.size.width - 36, 1), 0), 1) })
        }.frame(height: 36)
    }
}

/// Playback progress as the expressive wavy line: the played part waves while music plays, the rest is a calm track. Drag to seek.
struct WaveSeek: View {
    let m: Link.Media
    let seek: (Double) -> Void
    @State private var drag: Double?
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !m.playing && drag == nil)) { ctx in
            let pos = min(m.dur, m.pos + (m.playing ? ctx.date.timeIntervalSince(m.stamp) * m.speed : 0)), p = drag ?? pos
            VStack(spacing: 4) {
                GeometryReader { g in
                    let w = g.size.width, x = w * CGFloat(m.dur > 0 ? p / m.dur : 0)
                    Canvas { c, size in
                        let mid = size.height / 2, phase = ctx.date.timeIntervalSinceReferenceDate * 4, amp: CGFloat = m.playing ? 3 : 0
                        var wave = Path(); wave.move(to: CGPoint(x: 0, y: mid))
                        var px: CGFloat = 0
                        while px <= x { wave.addLine(to: CGPoint(x: px, y: mid + sin(Double(px) / 7 - phase) * amp)); px += 1.5 }
                        c.stroke(wave, with: .color(M3.primary), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        var rest = Path(); rest.move(to: CGPoint(x: min(x + 8, w), y: mid)); rest.addLine(to: CGPoint(x: w, y: mid))
                        c.stroke(rest, with: .color(M3.containerHigh), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        c.fill(Path(roundedRect: CGRect(x: x - 2, y: mid - 10, width: 4, height: 20), cornerRadius: 2), with: .color(M3.primary))
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag = min(max(Double($0.location.x / max(w, 1)), 0), 1) * m.dur }
                        .onEnded { _ in if let d = drag { seek(d) }; drag = nil })
                }.frame(height: 22)
                HStack { Text(clock(p)); Spacer(); Text(clock(m.dur)) }.font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(M3.text3).monospacedDigit()
            }
        }
    }
    private func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
}

/// One big action: an icon in a coloured chip over a label, in a rounded tile.
struct M3Tile: View {
    let icon: String, label: String, enabled: Bool
    var fill: Color = M3.container, ink: Color = M3.text, chip: Color = M3.containerHigh, chipInk: Color = M3.text
    var radius: CGFloat = 26
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(chipInk).frame(width: 40, height: 40).background(chip, in: Circle())
                Spacer(minLength: 10)
                Text(label).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(ink)
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }.buttonStyle(PressStyle()).disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }
}

/// A settings row: title and one line of detail on the left, a switch on the right.
struct SettingRow: View {
    let title: String, detail: String
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(M3.text)
                Text(detail).font(.system(size: 11)).foregroundStyle(M3.text3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn).toggleStyle(M3SwitchStyle()).labelsHidden()
        }
    }
}

/// Compact action: a round icon chip over a short label, centred, in a rounded tile. Four fit in one row.
struct M3MiniTile: View {
    let icon: String, label: String, enabled: Bool
    var fill: Color = M3.container, ink: Color = M3.text, chip: Color = M3.containerHigh, chipInk: Color = M3.text
    var radius: CGFloat = 24
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(chipInk).frame(width: 36, height: 36).background(chip, in: Circle())
                Text(label).font(.system(size: 11.5, weight: .semibold, design: .rounded)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.vertical, 11).frame(maxWidth: .infinity)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }.buttonStyle(PressStyle()).disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }
}
