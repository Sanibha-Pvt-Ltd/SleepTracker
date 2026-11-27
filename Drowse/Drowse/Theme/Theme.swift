import SwiftUI

/// Shared design tokens. Dark, deep-indigo night theme. All features use these; do not hardcode colours.
enum Palette {
    static let night = Color(red: 0.05, green: 0.06, blue: 0.14)
    static let nightHigh = Color(red: 0.09, green: 0.10, blue: 0.22)
    static let card = Color(red: 0.12, green: 0.13, blue: 0.28)
    static let cardRaised = Color(red: 0.17, green: 0.18, blue: 0.36)
    static let text = Color.white
    static let textMuted = Color.white.opacity(0.68)
    static let textFaint = Color.white.opacity(0.45)
    static let accent = Color(red: 0.55, green: 0.60, blue: 1.0)
    static let accentWarm = Color(red: 1.0, green: 0.78, blue: 0.45)
    static let good = Color(red: 0.45, green: 0.85, blue: 0.70)
    static let warn = Color(red: 1.0, green: 0.55, blue: 0.50)
}

enum Metrics {
    static let margin: CGFloat = 20
    static let gap: CGFloat = 16
    static let radius: CGFloat = 20
    static let control: CGFloat = 52
}

struct NightBackground: View {
    var body: some View {
        LinearGradient(colors: [Palette.nightHigh, Palette.night], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    }
    func nightScreen() -> some View {
        self.background(NightBackground()).preferredColorScheme(.dark)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Palette.night)
            .frame(maxWidth: .infinity, minHeight: Metrics.control)
            .background(Palette.accent, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
