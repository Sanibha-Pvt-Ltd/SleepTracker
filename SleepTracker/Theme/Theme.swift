import SwiftUI

/// Colour tokens. Midnight ground, ivory text, one sage accent. Everything else is a tint of these.
enum Palette {
    /// #11191B
    static let midnight = Color(red: 17 / 255, green: 25 / 255, blue: 27 / 255)
    /// Slightly lifted ground for large quiet areas.
    static let midnightHigh = Color(red: 21 / 255, green: 30 / 255, blue: 32 / 255)
    /// #1B2527 elevated surface.
    static let surface = Color(red: 27 / 255, green: 37 / 255, blue: 39 / 255)
    /// Controls that sit on a surface.
    static let surfaceRaised = Color(red: 36 / 255, green: 48 / 255, blue: 50 / 255)
    /// #F4EFE5 warm ivory, primary text.
    static let cream = Color(red: 244 / 255, green: 239 / 255, blue: 229 / 255)
    /// Secondary text: about 8:1 on midnight and 7:1 on surface.
    static let creamMuted = Color(red: 244 / 255, green: 239 / 255, blue: 229 / 255).opacity(0.70)
    /// Tertiary labels and inactive icons (large or non-essential text only).
    static let creamFaint = Color(red: 244 / 255, green: 239 / 255, blue: 229 / 255).opacity(0.52)
    /// #ACC3AE muted sage, the single accent.
    static let sage = Color(red: 172 / 255, green: 195 / 255, blue: 174 / 255)
    /// A neutral, used where the old design used a second accent colour.
    static let slate = Color(red: 244 / 255, green: 239 / 255, blue: 229 / 255).opacity(0.58)
    static let divider = Color(red: 244 / 255, green: 239 / 255, blue: 229 / 255).opacity(0.09)
    /// Demo labels and gentle warnings only.
    static let caution = Color(red: 217 / 255, green: 185 / 255, blue: 138 / 255)
}

/// Spacing and shape tokens, so every screen shares the same margins and corners.
enum Metrics {
    static let margin: CGFloat = 24
    /// Between major blocks on a page.
    static let section: CGFloat = 36
    /// Between related items inside a block.
    static let item: CGFloat = 16
    static let surfaceRadius: CGFloat = 20
    static let panelRadius: CGFloat = 24
    static let controlRadius: CGFloat = 14
    static let controlHeight: CGFloat = 52
}

extension Font {
    /// Editorial serif for headings. Scales with Dynamic Type.
    static func serif(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .serif, weight: weight)
    }
    /// Large page heading ("A small change for tonight.").
    static var display: Font { .system(.largeTitle, design: .serif, weight: .regular) }
    /// Small label above a section.
    static var overline: Font { .system(.caption2, design: .default, weight: .semibold) }
}

/// Flat midnight ground. No gradients, glows or decoration.
struct ScreenBackground: View {
    var body: some View {
        Palette.midnight
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

// MARK: - Surfaces

/// A quiet elevated surface: flat fill, hairline edge, consistent radius, no shadow.
struct CardModifier: ViewModifier {
    var raised: Bool
    var padding: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.surfaceRadius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(raised ? Palette.surfaceRaised : Palette.surface))
            .overlay(shape.strokeBorder(Palette.divider, lineWidth: 1))
    }
}

/// The one dominant panel on a screen. Same flat surface, slightly larger and a touch lighter, with a sage hairline.
struct HeroCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
        content
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Palette.surface))
            .overlay(shape.strokeBorder(Palette.sage.opacity(0.28), lineWidth: 1))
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
        content.animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: value)
    }
}

private struct PressEffect: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let pressed: Bool
    func body(content: Content) -> some View {
        content
            .opacity(pressed ? 0.78 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: pressed)
    }
}

/// Small category icon: a plain sage symbol on a faint rounded square. Used sparingly, never oversized.
struct IconTile: View {
    let systemName: String
    var tint: Color = Palette.sage
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 36
    var body: some View {
        Image(systemName: systemName)
            .font(.system(.subheadline, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.cream.opacity(0.06)))
            .accessibilityHidden(true)
    }
}

/// Section title used between blocks: serif heading, optional quiet detail underneath.
struct SectionTitle: View {
    let title: String
    var detail: String?
    init(_ title: String, detail: String? = nil) { self.title = title; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.serif(.title2)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Full-width amber banner saying demo data is on screen. Optional trailing action.
struct SampleNotice: View {
    var text = "Showing demo data"
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .accessibilityHint("Opens your profile, where demo data can be deleted")
        } else {
            content
        }
    }

    private var content: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Image(systemName: "testtube.2").font(.caption).foregroundStyle(Palette.caution).accessibilityHidden(true)
                Text(text).font(.footnote.weight(.medium)).foregroundStyle(Palette.caution).fixedSize()
                Spacer(minLength: 4)
                actionLabel
            }
            // Large Dynamic Type: stack instead of squeezing words letter by letter.
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.footnote.weight(.medium)).foregroundStyle(Palette.caution)
                actionLabel
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Palette.caution.opacity(0.09)))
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

/// The one filled action on a screen: solid ivory, no gradient or glow.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Palette.midnight)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: Metrics.controlHeight)
            .padding(.horizontal, 20)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .fill(Palette.cream.opacity(isEnabled ? 1 : 0.35)))
            .pressEffect(configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// Outlined, quiet alternative. Never competes with the primary action.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Palette.cream.opacity(isEnabled ? 1 : 0.5))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: Metrics.controlHeight)
            .padding(.horizontal, 20)
            .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .strokeBorder(Palette.cream.opacity(0.22), lineWidth: 1))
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

/// Selectable answer (Tired / Okay / Rested, Yes / No / Not sure, option rows).
struct ChoiceStyle: ButtonStyle {
    var selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(selected ? Palette.midnight : Palette.cream)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .fill(selected ? Palette.cream : Palette.surfaceRaised))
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
            .font(.overline)
            .textCase(.uppercase)
            .tracking(1.1)
            .foregroundStyle(Palette.creamMuted)
            .accessibilityAddTraits(.isHeader)
    }
}

/// How a night's record is labelled: Imported · Apple Health, Manual, Corrected, or Demo data.
struct RecordChip: View {
    let kind: RecordKind
    init(_ night: Night) { kind = night.recordKind }
    init(kind: RecordKind) { self.kind = kind }
    var body: some View {
        Label(kind.label, systemImage: kind.symbol)
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.medium))
            .foregroundStyle(kind == .demo ? Palette.caution : Palette.creamMuted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Palette.cream.opacity(0.07)))
            .accessibilityLabel("Record: \(kind.label)")
    }
}

struct DemoBadge: View {
    var text = "Demo data"
    var body: some View {
        Label(text, systemImage: "testtube.2")
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Palette.caution)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Palette.caution.opacity(0.10)))
    }
}

/// Small caption showing where a number comes from (dates, sources, sample size).
struct TraceLine: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label(text, systemImage: "doc.text.magnifyingglass")
            .font(.caption).foregroundStyle(Palette.creamMuted)
            .labelStyle(.titleAndIcon)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Based on \(text)")
    }
}

/// Opens the profile sheet (settings, data, membership). Quiet: a plain glyph with a 44 pt target.
struct ProfileButton: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        Button { store.showProfile = true } label: {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Palette.creamMuted)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Profile and settings")
    }
}

/// Banners that sit above a screen's content: storage problems and the demo label.
struct StatusBanners: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        if let issue = store.storageIssue { StorageBanner(message: issue) }
        if store.isDemo {
            SampleNotice(text: "Demo · \(store.data.demoScenario ?? "Demo data")", actionTitle: "Manage") { store.showProfile = true }
        }
    }
}

/// Root tab header: serif title, quiet subtitle, profile button; then any status banners.
struct RootHeader: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: title, subtitle: subtitle) { ProfileButton() }
            StatusBanners()
        }
    }
}

/// Serif title with an optional subtitle and trailing control.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.display)
                    .foregroundStyle(Palette.cream)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(Palette.creamMuted)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.top, 4)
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
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Palette.cream)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Palette.surfaceRaised))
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
            VStack(alignment: .leading, spacing: 28) { content }
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 8)
                .padding(.bottom, 40)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(ScreenBackground())
    }
}
