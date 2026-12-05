import SwiftUI
import UIKit

enum Theme {
    static let bg = Color(hex: 0x0a0b0f)
    static let panel = Color(hex: 0x14161e)
    static let panel2 = Color(hex: 0x1a1d27)
    static let line = Color(hex: 0x232734)
    static let text = Color(hex: 0xecedf2)
    static let muted = Color(hex: 0x8a8fa0)
    static let dim = Color(hex: 0x5d6273)
    static let line2 = Color(hex: 0x2e3342)
    static let accent = Color(hex: 0xff5b37)   // DotBase Music
    /// The five DotBase "worlds" — used for artwork placeholders.
    static let worlds: [Color] = [
        Color(hex: 0xff5b37), Color(hex: 0x8b4af0), Color(hex: 0x2f93d6),
        Color(hex: 0x19c0e6), Color(hex: 0x5d67ee)
    ]

    static func stableHash(_ s: String) -> Int {
        s.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255,
                  opacity: alpha)
    }
}

enum Haptic {
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
}

func fmtTime(_ t: Double) -> String {
    guard t.isFinite, t >= 0 else { return "0:00" }
    let s = Int(t.rounded(.down))
    if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// Shrinks a little when pressed — used for every tappable control.
struct PressScale: ButtonStyle {
    var scale: CGFloat = 0.88
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// List row highlight without tinting the text.
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.white.a(0.07) : Color.clear)
    }
}

extension Color {
    /// Same as opacity(), but always returns Color (avoids the Color/ShapeStyle ambiguity).
    func a(_ v: Double) -> Color { Color(uiColor: UIColor(self).withAlphaComponent(CGFloat(v))) }
}

extension Font {
    /// DM Sans, the desktop DotBase font. Scales with Dynamic Type.
    static func dm(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        Font.custom("DM Sans", size: size, relativeTo: style).weight(weight)
    }

    static func dm(_ style: Font.TextStyle) -> Font {
        switch style {
        case .largeTitle: return dm(34, .bold, relativeTo: style)
        case .title: return dm(28, .bold, relativeTo: style)
        case .title2: return dm(22, .regular, relativeTo: style)
        case .title3: return dm(20, .regular, relativeTo: style)
        case .headline: return dm(17, .semibold, relativeTo: style)
        case .callout: return dm(16, .regular, relativeTo: style)
        case .subheadline: return dm(15, .regular, relativeTo: style)
        case .footnote: return dm(13, .regular, relativeTo: style)
        case .caption: return dm(12, .regular, relativeTo: style)
        case .caption2: return dm(11, .regular, relativeTo: style)
        default: return dm(17, .regular, relativeTo: style)
        }
    }
}
