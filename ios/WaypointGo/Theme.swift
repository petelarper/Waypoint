// The look of Waypoint on the Mac: a full-screen muted map with frosted panels,
// soft grey fills, light-weight numbers and one pink accent. Everything is kept small,
// so the map stays the main thing on screen.

import MapKit
import SwiftUI

extension Color {
    /// Waypoint's accent, a little brighter in dark mode, as on the Mac.
    static let mark = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 1.0, green: 0.31, blue: 0.66, alpha: 1)
        : UIColor(red: 0.82, green: 0.12, blue: 0.50, alpha: 1) })
    static let okGreen = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.28, green: 0.80, blue: 0.54, alpha: 1)
        : UIColor(red: 0.07, green: 0.63, blue: 0.31, alpha: 1) })
    static let fill = Color.primary.opacity(0.055)
    static let fill2 = Color.primary.opacity(0.10)
}

/// One spacing scale for the whole app, so panels and screens line up.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

/// A frosted floating panel. Kept light: a thin edge and a soft shadow, so it sits on the map
/// without looking like a slab.
struct Glass: ViewModifier {
    var radius: CGFloat = 20
    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.primary.opacity(0.07)))
            .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }
}

extension View {
    func glass(_ radius: CGFloat = 20) -> some View { modifier(Glass(radius: radius)) }
}

/// The pink button for the one main action on screen.
struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1).minimumScaleFactor(0.85)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.mark, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The soft grey button.
struct SoftButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var tint: Color = .primary
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .lineLimit(1).minimumScaleFactor(0.85)
            .foregroundStyle(tint)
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
    var tint: Color = .primary
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 44, height: 44)
            .background(configuration.isPressed ? Color.fill2 : Color.fill,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(enabled ? 1 : 0.35)
    }
}

/// A round button for the running-route bar: grey, or pink when `filled`.
struct RoundButton: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(filled ? Color.white : Color.primary)
            .frame(width: 40, height: 40)
            .background(Circle().fill(filled ? Color.mark : (configuration.isPressed ? Color.fill2 : Color.fill)))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

/// A small chip: a symbol or a short word, pink when chosen.
struct Chip: ButtonStyle {
    var on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(on ? .semibold : .regular))
            .lineLimit(1).minimumScaleFactor(0.8)
            .monospacedDigit()
            .foregroundStyle(on ? Color.mark : Color.primary.opacity(0.8))
            .frame(minWidth: 38, minHeight: 34)
            .padding(.horizontal, 2)
            .background(on ? Color.mark.opacity(0.13) : (configuration.isPressed ? Color.fill2 : Color.fill),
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
                        .foregroundStyle(on ? Color.mark : Color.secondary)
                        .frame(width: 40, height: 30)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(UIColor.systemBackground).opacity(0.95))
                                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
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
                .font(.system(size: 17, weight: .light)).monospacedDigit()
            Text(value >= 0 ? plus : minus)
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.mark)
        }
    }
}

/// A thin progress line.
struct ProgressLine: View {
    let fraction: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.fill2)
                Capsule().fill(Color.mark)
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
                    .animation(.linear(duration: 1), value: fraction)
            }
        }
        .frame(height: 3)
    }
}

/// A small label that sits above a card, like "CONNECT".
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .tracking(0.6)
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
