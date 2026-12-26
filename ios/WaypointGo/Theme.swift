// The look of Waypoint on the Mac: road paint. Asphalt greys, one yellow, and dashes for anything
// that is a route. Everything is kept small, so the map stays the main thing on screen.

import MapKit
import SwiftUI

extension Color {
    private static func pair(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1) -> Color {
        Color(UIColor {
            let hex = $0.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: alpha)
        })
    }
    /// Road-paint yellow. A fill only, with `onMark` on top: yellow text on white is unreadable.
    static let mark = pair(0xFFD21A, 0xFFD21A)
    static let onMark = pair(0x141413, 0x141413)
    /// The accent as small text, and as the tint of system controls.
    static let markInk = pair(0x765B00, 0xFFD21A)
    static let control = pair(0x171716, 0xFFD21A)
    static let asphalt = pair(0x1C1C1B, 0x1C1C1B)
    static let strip = pair(0x1C1C1B, 0x2B2B29)
    static let panel = pair(0xFFFFFF, 0x121211, alpha: 0.96)
    static let okGreen = pair(0x16A34A, 0x4CC38A)
    static let bad = pair(0xC4281C, 0xFF7A6B)
    static let fill = Color.primary.opacity(0.06)
    static let fill2 = Color.primary.opacity(0.12)
}

/// One spacing scale for the whole app, so panels and screens line up.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

/// A floating panel: a solid surface with a thin edge and a soft shadow.
struct Panel: ViewModifier {
    var radius: CGFloat = 20
    func body(content: Content) -> some View {
        content
            .background(Color.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.primary.opacity(0.07)))
            .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }
}

extension View {
    func panel(_ radius: CGFloat = 20) -> some View { modifier(Panel(radius: radius)) }
}

/// The yellow button for the one main action on screen.
struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1).minimumScaleFactor(0.85)
            .foregroundStyle(enabled ? Color.onMark : .secondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(enabled ? Color.mark : .fill2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The soft grey button.
struct SoftButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .lineLimit(1).minimumScaleFactor(0.85)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(configuration.isPressed ? Color.fill2 : Color.fill,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// A square grey button holding one symbol, the same height as PrimaryButton.
struct IconButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .background(configuration.isPressed ? Color.fill2 : Color.fill,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(enabled ? 1 : 0.35)
    }
}

/// A round button for the running-route bar: grey, or yellow when `filled`.
struct RoundButton: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(filled ? Color.onMark : Color.primary)
            .frame(width: 40, height: 40)
            .background(Circle().fill(filled ? Color.mark : (configuration.isPressed ? Color.fill2 : Color.fill)))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

/// A small chip: a symbol or a short word, solid when chosen.
struct Chip: ButtonStyle {
    var on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(on ? .semibold : .regular))
            .lineLimit(1).minimumScaleFactor(0.8)
            .monospacedDigit()
            .foregroundStyle(on ? Color(UIColor.systemBackground) : Color.primary.opacity(0.8))
            .frame(minWidth: 38, minHeight: 34)
            .padding(.horizontal, 2)
            .background(on ? Color.primary : (configuration.isPressed ? Color.fill2 : Color.fill),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Two symbols on a sliding pill: the Teleport / Route switch, small enough to sit beside the readout.
struct ModeSwitch<T: Hashable>: View {
    let options: [(T, String, String)]   // value, symbol, accessibility name
    @Binding var selection: T
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, symbol, name in
                let on = value == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = value }
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color(UIColor.systemBackground) : Color.secondary)
                        .frame(width: 40, height: 30)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
            }
        }
        .padding(2)
        .background(Color.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// "48.85840 N  2.29450 E" on one line, small and tabular.
struct Coordinates: View {
    let point: CLLocationCoordinate2D

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            value(point.latitude, "N", "S")
            value(point.longitude, "E", "W")
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .textSelection(.enabled)
    }

    private func value(_ value: Double, _ plus: String, _ minus: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(String(format: "%.5f", abs(value)))
                .font(.system(size: 17, weight: .semibold)).monospacedDigit()
            Text(value >= 0 ? plus : minus)
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.markInk)
        }
    }
}

/// The dashed centre line of a road, from the leading edge to `fraction` of the width.
private struct Lane: Shape {
    var fraction: Double
    var animatableData: Double { get { fraction } set { fraction = newValue } }
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.midY))
        }
        .strokedPath(StrokeStyle(lineWidth: rect.height, dash: [16, 8]))
    }
}

/// Route progress as a strip of road: each dash is painted yellow as the route passes it.
struct ProgressLine: View {
    let fraction: Double
    var body: some View {
        ZStack {
            Lane(fraction: 1).fill(.white.opacity(0.22))
            Lane(fraction: min(max(fraction, 0), 1)).fill(Color.mark)
                .animation(.linear(duration: 1), value: fraction)
        }
        .frame(height: 4)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.strip, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// A small label that sits above a card, like "Connect".
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.xs)
    }
}

/// A rounded card on the grouped background, used by Setup.
struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(Space.m + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(UIColor.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(Card()) }
}

/// A rounded field with the soft grey fill, for text entry.
struct SoftField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline)
            .padding(.horizontal, Space.m).frame(height: 40)
            .background(Color.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension View {
    func softField() -> some View { modifier(SoftField()) }
}
