import SwiftUI

/// Copy helpers shared by the Experiments screens.
enum ExperimentCopy {
    static func status(_ e: Experiment) -> String {
        switch e.status {
        case .active: "Running"
        case .paused: "Paused"
        case .completed: "Completed"
        case .stopped: "Stopped early"
        }
    }

    static func range(_ from: Day, _ to: Day) -> String {
        from == to ? Fmt.shortDate(from) : "\(Fmt.shortDate(from)) – \(Fmt.shortDate(to))"
    }

    static func spokenRange(_ from: Day, _ to: Day) -> String {
        from == to ? Fmt.longDate(from) : "\(Fmt.longDate(from)) to \(Fmt.longDate(to))"
    }

    /// "38 min longer" / "1h 05m shorter" / "No difference".
    static func difference(_ d: Int) -> String {
        d == 0 ? "No difference" : "\(Fmt.magnitude(d)) \(d > 0 ? "longer" : "shorter")"
    }

    static func lowercasingFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.lowercased() + s.dropFirst()
    }
}

/// A plain titled block for the experiment detail and result screens. No card chrome: sections are
/// separated by dividers and whitespace. `quiet` makes it a small overline-titled block.
struct ExperimentSection<Content: View>: View {
    let title: String
    var quiet = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: quiet ? 10 : 14) {
            if quiet {
                Eyebrow(title)
            } else {
                Text(title)
                    .font(.serif(.title3)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Small capsule badge ("Suggested", "Running").
struct ExperimentBadge: View {
    let text: String
    var symbol: String?
    var tint: Color = Palette.sage

    var body: some View {
        Group {
            if let symbol {
                Label(text, systemImage: symbol)
            } else {
                Text(text)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.4), lineWidth: 1))
    }
}

/// Body text style used across the Experiments screens.
extension Text {
    func experimentBody() -> some View {
        font(.subheadline).foregroundStyle(Palette.creamMuted).fixedSize(horizontal: false, vertical: true)
    }
}
