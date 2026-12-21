// The look of Waypoint on the Mac: a full-screen muted map with frosted panels,
// soft grey fills, light-weight numbers and one pink accent.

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

/// A frosted floating panel.
struct Glass: ViewModifier {
    var radius: CGFloat = 22
    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.14), radius: 20, y: 8)
    }
}

extension View {
    func glass(_ radius: CGFloat = 22) -> some View { modifier(Glass(radius: radius)) }
}

/// The pink full-width button.
struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.mark, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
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
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(configuration.isPressed ? Color.fill2 : Color.fill,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// Two options on a sliding white pill, like the Mac's Teleport / Route switch.
struct SlidingTabs<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = value }
                } label: {
                    Text(title)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color(UIColor.systemBackground).opacity(0.9))
                                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// "40.71280° N" and "74.00600° W" side by side, in the Mac's thin, tabular style.
struct Readout: View {
    let latitude: Double
    let longitude: Double

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xl) {
            value(latitude, "N", "S")
            value(longitude, "E", "W")
            Spacer(minLength: 0)
        }
    }

    private func value(_ value: Double, _ plus: String, _ minus: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(String(format: "%.5f°", abs(value)))
                .font(.system(size: 24, weight: .ultraLight))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(value >= 0 ? plus : minus)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.mark)
        }
    }
}

/// The small status capsule with a coloured dot, on frosted glass so it reads over the map.
struct StatusPill: View {
    let text: String
    let on: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(on ? Color.okGreen : Color.secondary).frame(width: 7, height: 7)
                .background(Circle().fill((on ? Color.okGreen : .clear).opacity(0.25)).frame(width: 13, height: 13))
            Text(text).font(.caption.weight(.medium)).foregroundStyle(.primary.opacity(0.75))
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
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
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(UIColor.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
            .padding(.horizontal, Space.m).frame(height: 44)
            .background(Color.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension View {
    func softField() -> some View { modifier(SoftField()) }
}
