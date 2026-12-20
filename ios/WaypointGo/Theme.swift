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
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 42)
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
                        .frame(maxWidth: .infinity, minHeight: 34)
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

/// "40.71280° N" in the Mac's thin, tabular style.
struct Readout: View {
    let latitude: Double
    let longitude: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(latitude, "N", "S")
            line(longitude, "E", "W")
        }
    }

    private func line(_ value: Double, _ plus: String, _ minus: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(String(format: "%.5f°", abs(value)))
                .font(.system(size: 30, weight: .ultraLight))
                .monospacedDigit()
            Text(value >= 0 ? plus : minus)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.mark)
        }
    }
}

/// The small status capsule with a coloured dot.
struct StatusPill: View {
    let text: String
    let on: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(on ? Color.okGreen : Color.secondary).frame(width: 6, height: 6)
                .background(Circle().fill((on ? Color.okGreen : .clear).opacity(0.22)).frame(width: 12, height: 12))
            Text(text).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Color.fill, in: Capsule())
    }
}
