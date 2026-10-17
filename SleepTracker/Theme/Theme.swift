import SwiftUI

enum Palette {
    static let midnight = Color(red: 0.055, green: 0.082, blue: 0.133)
    static let midnightHigh = Color(red: 0.086, green: 0.118, blue: 0.188)
    static let surface = Color(red: 0.102, green: 0.137, blue: 0.208)
    static let surfaceRaised = Color(red: 0.145, green: 0.188, blue: 0.275)
    static let cream = Color(red: 0.957, green: 0.918, blue: 0.847)
    /// Secondary text. ≥ 7:1 on `midnight` and `surface`.
    static let creamMuted = Color(red: 0.957, green: 0.918, blue: 0.847).opacity(0.74)
    static let sage = Color(red: 0.616, green: 0.722, blue: 0.635)
    static let slate = Color(red: 0.553, green: 0.639, blue: 0.761)
    static let divider = Color(red: 0.957, green: 0.918, blue: 0.847).opacity(0.13)
    static let caution = Color(red: 0.91, green: 0.74, blue: 0.52)
}

extension Font {
    /// Editorial serif headline that still scales with Dynamic Type.
    static func serif(_ style: Font.TextStyle, weight: Font.Weight = .medium) -> Font {
        .system(style, design: .serif, weight: weight)
    }
}

/// Night-sky backdrop: deep gradient, a soft moonlit glow at the top, and a static, faint star field.
/// Purely decorative and never animated.
struct ScreenBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Palette.midnightHigh, Palette.midnight, Palette.midnight],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Palette.slate.opacity(0.22), .clear],
                           center: UnitPoint(x: 0.85, y: -0.05), startRadius: 10, endRadius: 420)
            RadialGradient(colors: [Palette.sage.opacity(0.08), .clear],
                           center: UnitPoint(x: 0.0, y: 0.35), startRadius: 10, endRadius: 360)
            StarField().opacity(0.55)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct StarField: View {
    var body: some View {
        Canvas { ctx, size in
            // Deterministic positions so stars never jump between renders.
            for i in 0..<70 {
                let x = SampleData.unit(i, 101) * size.width
                let y = pow(SampleData.unit(i, 202), 1.6) * size.height * 0.55
                let r = 0.4 + SampleData.unit(i, 303) * 1.1
                let a = 0.15 + SampleData.unit(i, 404) * 0.55
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                         with: .color(Palette.cream.opacity(a)))
            }
        }
    }
}

// MARK: - Cards

struct CardModifier: ViewModifier {
    var raised: Bool
    var padding: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(LinearGradient(
                    colors: raised ? [Palette.surfaceRaised, Palette.surface] : [Palette.surface.opacity(0.92), Palette.surface.opacity(0.78)],
                    startPoint: .top, endPoint: .bottom))
            )
            // Lit from above: brighter top edge fading out.
            .overlay(shape.strokeBorder(LinearGradient(colors: [Palette.cream.opacity(0.18), Palette.cream.opacity(0.04)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(raised ? 0.35 : 0.2), radius: raised ? 18 : 10, y: raised ? 10 : 4)
    }
}

/// The single most important card on a screen: glowing sage edge and a moon-lit gradient.
struct HeroCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        content
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack {
                    shape.fill(LinearGradient(colors: [Color(red: 0.17, green: 0.23, blue: 0.30), Palette.surface],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.fill(RadialGradient(colors: [Palette.sage.opacity(0.22), .clear],
                                              center: .topTrailing, startRadius: 0, endRadius: 260))
                }
            )
            .overlay(shape.strokeBorder(LinearGradient(colors: [Palette.sage.opacity(0.55), Palette.cream.opacity(0.06)],
                                                       startPoint: .topTrailing, endPoint: .bottomLeading), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
    }
}

extension View {
    func card(raised: Bool = false, padding: CGFloat = 20) -> some View {
        modifier(CardModifier(raised: raised, padding: padding))
    }

    func heroCard() -> some View { modifier(HeroCardModifier()) }

    /// Gentle press feedback; no scaling when Reduce Motion is on.
    func pressEffect(_ pressed: Bool) -> some View { modifier(PressEffect(pressed: pressed)) }

    /// Animates only when Reduce Motion is off.
    func calmAnimation<V: Equatable>(_ value: V) -> some View {
        modifier(CalmAnimation(value: value))
    }
}

private struct CalmAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: V
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: value)
    }
}

private struct PressEffect: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let pressed: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .opacity(pressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.22), value: pressed)
    }
}

/// Rounded tinted square holding an SF Symbol (experiment icons, list leading icons).
struct IconTile: View {
    let systemName: String
    var tint: Color = Palette.sage
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 42
    var body: some View {
        Image(systemName: systemName)
            .font(.title3)
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.25), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// Full-width amber banner saying sample data is on screen. Optional trailing action.
struct SampleNotice: View {
    var text = "Showing sample data"
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Settings, where sample data can be deleted")
        } else {
            content
        }
    }

    private var content: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Image(systemName: "testtube.2").foregroundStyle(Palette.caution).accessibilityHidden(true)
                Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Palette.caution)
                    .fixedSize()
                Spacer(minLength: 4)
                actionLabel
            }
            // Large Dynamic Type: stack instead of squeezing words letter by letter.
            VStack(alignment: .leading, spacing: 6) {
                Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Palette.caution)
                actionLabel
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(shape.fill(Palette.caution.opacity(0.10)))
        .overlay(shape.strokeBorder(Palette.caution.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var actionLabel: some View {
        if let actionTitle {
            HStack(spacing: 6) {
                Text(actionTitle).font(.footnote).foregroundStyle(Palette.creamMuted)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Palette.creamMuted)
                    .accessibilityHidden(true)
            }
            .fixedSize()
        }
    }
}

struct HairlineDivider: View {
    var body: some View {
        Rectangle().fill(Palette.divider).frame(height: 1).accessibilityHidden(true)
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Palette.midnight)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 28)
            .padding(.vertical, 14)
            .padding(.horizontal, 20)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Palette.cream, Color(red: 0.90, green: 0.85, blue: 0.76)],
                                     startPoint: .top, endPoint: .bottom))
                .opacity(isEnabled ? 1 : 0.35))
            .shadow(color: Palette.cream.opacity(isEnabled ? 0.12 : 0), radius: 12, y: 4)
            .pressEffect(configuration.isPressed)
            .contentShape(Rectangle())
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Palette.cream.opacity(isEnabled ? 1 : 0.5))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 28)
            .padding(.vertical, 14)
            .padding(.horizontal, 20)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.divider, lineWidth: 1))
            .pressEffect(configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// Quiet text-only button.
struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Palette.sage)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

/// Large selectable answer (Tired / Okay / Rested, Yes / No, option rows).
struct ChoiceStyle: ButtonStyle {
    var selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(selected ? Palette.midnight : Palette.cream)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(selected ? AnyShapeStyle(Palette.cream) : AnyShapeStyle(Palette.surfaceRaised.opacity(0.85))))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? Palette.sage : Palette.divider, lineWidth: selected ? 2 : 1))
            .shadow(color: selected ? Palette.cream.opacity(0.18) : .clear, radius: 10, y: 3)
            .pressEffect(configuration.isPressed)
            .contentShape(Rectangle())
    }
}

// MARK: - Small pieces

struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .tracking(1.2)
            .foregroundStyle(Palette.sage)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SourceChip: View {
    let source: SleepSource
    var body: some View {
        Label(source.label, systemImage: source.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(source == .sample ? Palette.caution : Palette.creamMuted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Palette.surfaceRaised))
            .overlay(Capsule().strokeBorder(Palette.divider, lineWidth: 1))
            .accessibilityLabel("Source: \(source.label)")
    }
}

struct EditedMarker: View {
    var body: some View {
        Label("Edited", systemImage: "pencil")
            .font(.caption.weight(.medium))
            .foregroundStyle(Palette.slate)
            .labelStyle(.titleAndIcon)
    }
}

struct SampleBadge: View {
    var text = "Sample data"
    var body: some View {
        Label(text, systemImage: "testtube.2")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Palette.caution)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().strokeBorder(Palette.caution.opacity(0.6), lineWidth: 1))
    }
}

/// Custom screen header used on the three root tabs (serif title, optional trailing button).
struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Palette.cream)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(Palette.creamMuted)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.top, 8)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct RoundIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.title3)
                .foregroundStyle(Palette.cream)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Palette.surfaceRaised))
                .overlay(Circle().strokeBorder(Palette.divider, lineWidth: 1))
        }
        .accessibilityLabel(label)
    }
}

/// Label/value pair that wraps under large Dynamic Type instead of truncating.
struct ValueRow: View {
    let label: String
    let value: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(Palette.creamMuted)
                Spacer(minLength: 12)
                Text(value).foregroundStyle(Palette.cream).monospacedDigit().multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).foregroundStyle(Palette.creamMuted)
                Text(value).foregroundStyle(Palette.cream).monospacedDigit()
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// Wraps children onto new lines instead of overflowing (large Dynamic Type, long badges).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, maxX: CGFloat = 0
        var frames: [CGRect] = []
        for s in subviews {
            var size = s.sizeThatFits(.unspecified)
            if size.width > width { size = s.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0 && x + size.width > width {
                x = 0; y += lineH + lineSpacing; lineH = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + spacing
            lineH = max(lineH, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (frames, CGSize(width: maxX, height: y + lineH))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(bounds.width, subviews)
        for (s, f) in zip(subviews, r.frames) {
            s.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}

struct ScreenScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(ScreenBackground())
    }
}
