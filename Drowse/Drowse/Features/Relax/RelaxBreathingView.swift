import SwiftUI
import UIKit

/// A paced breathing pattern: a repeating list of phases.
struct RelaxBreathPattern: Identifiable, Hashable {
    enum Phase: String { case inhale = "Breathe in", hold = "Hold", exhale = "Breathe out", rest = "Rest" }
    struct Step: Hashable { let phase: Phase; let seconds: Double }

    let id: String
    let title: String
    let subtitle: String
    let detail: String
    let symbol: String
    let hue: Double
    let steps: [Step]

    var cycleSeconds: Double { steps.reduce(0) { $0 + $1.seconds } }

    static let fourSevenEight = RelaxBreathPattern(
        id: "breath-478", title: "4-7-8", subtitle: "Slow wind-down",
        detail: "Breathe in for four, hold for seven, breathe out for eight. A long exhale tells the body it is safe to slow down.",
        symbol: "moon.stars.fill", hue: 0.70,
        steps: [.init(phase: .inhale, seconds: 4), .init(phase: .hold, seconds: 7), .init(phase: .exhale, seconds: 8)])

    static let box = RelaxBreathPattern(
        id: "breath-box", title: "Box breathing", subtitle: "Steady and even",
        detail: "Four seconds in, four seconds hold, four seconds out, four seconds hold. Even sides, like a square.",
        symbol: "square.dashed", hue: 0.52,
        steps: [.init(phase: .inhale, seconds: 4), .init(phase: .hold, seconds: 4),
                .init(phase: .exhale, seconds: 4), .init(phase: .hold, seconds: 4)])

    static let coherent = RelaxBreathPattern(
        id: "breath-coherent", title: "Coherent", subtitle: "About six breaths a minute",
        detail: "Five and a half seconds in, five and a half out, with no pauses. A smooth rocking rhythm that is easy to keep.",
        symbol: "wind", hue: 0.40,
        steps: [.init(phase: .inhale, seconds: 5.5), .init(phase: .exhale, seconds: 5.5)])

    static let all: [RelaxBreathPattern] = [.fourSevenEight, .box, .coherent]

    var colors: [Color] {
        [Color(hue: hue, saturation: 0.55, brightness: 0.55),
         Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.28)]
    }

    /// Resolves the state at `t` seconds into a session.
    func state(at t: Double) -> (phase: Phase, scale: Double, remaining: Double, cycle: Int) {
        let cycle = Int(t / cycleSeconds)
        var local = t.truncatingRemainder(dividingBy: cycleSeconds)
        var lastScale = 0.0 // scale at the start of the current step
        for step in steps {
            if local < step.seconds {
                let f = local / step.seconds
                let eased = f * f * (3 - 2 * f)
                let scale: Double
                switch step.phase {
                case .inhale: scale = eased
                case .exhale: scale = 1 - eased
                default: scale = lastScale
                }
                return (step.phase, scale, step.seconds - local, cycle)
            }
            local -= step.seconds
            switch step.phase {
            case .inhale: lastScale = 1
            case .exhale: lastScale = 0
            default: break
            }
        }
        return (.rest, 0, 0, cycle)
    }
}

struct RelaxBreathingView: View {
    let pattern: RelaxBreathPattern

    @State private var startDate: Date?
    @State private var lastPhase: RelaxBreathPattern.Phase?
    @State private var finalCycles = 0
    @State private var finalSeconds = 0
    @Environment(\.dismiss) private var dismiss

    private let haptic = UIImpactFeedbackGenerator(style: .soft)

    var body: some View {
        VStack(spacing: 24) {
            Text(pattern.detail)
                .font(.subheadline)
                .foregroundStyle(Palette.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Metrics.margin)

            Spacer(minLength: 0)

            TimelineView(.animation(paused: startDate == nil)) { context in
                let t = startDate.map { context.date.timeIntervalSince($0) } ?? 0
                let s = pattern.state(at: t)
                circle(scale: startDate == nil ? 0 : s.scale, phase: s.phase, remaining: s.remaining, running: startDate != nil)
                    .onChange(of: s.phase) { _, new in
                        if startDate != nil, lastPhase != new { lastPhase = new; haptic.impactOccurred(intensity: 0.5) }
                    }
                    .overlay(alignment: .bottom) {
                        if startDate != nil {
                            Text("Cycle \(s.cycle + 1)  \u{2022}  \(formatted(t))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Palette.textFaint)
                                .offset(y: 44)
                        }
                    }
            }
            .frame(height: 300)

            Spacer(minLength: 0)

            if startDate == nil, finalSeconds > 0 {
                Text("Last session: \(finalCycles) cycles, \(formatted(Double(finalSeconds))).")
                    .font(.footnote)
                    .foregroundStyle(Palette.textMuted)
            }

            Button(startDate == nil ? "Begin" : "Finish") {
                if let start = startDate {
                    let secs = Date().timeIntervalSince(start)
                    finalSeconds = Int(secs)
                    finalCycles = Int(secs / pattern.cycleSeconds)
                    startDate = nil
                    lastPhase = nil
                } else {
                    startDate = Date()
                    haptic.prepare()
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, Metrics.margin)
            .accessibilityIdentifier("breathing.toggle")
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .nightScreen()
        .navigationTitle(pattern.title)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { startDate = nil }
    }

    private func circle(scale: Double, phase: RelaxBreathPattern.Phase, remaining: Double, running: Bool) -> some View {
        let size = 150 + 130 * scale
        return ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(RadialGradient(colors: [Palette.accent.opacity(0.35 - Double(i) * 0.08), .clear],
                                         center: .center, startRadius: 0, endRadius: (size + CGFloat(i) * 46) / 2))
                    .frame(width: size + CGFloat(i) * 46, height: size + CGFloat(i) * 46)
            }
            Circle()
                .fill(LinearGradient(colors: [Palette.accent, Palette.accent.opacity(0.55)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1.5))
                .shadow(color: Palette.accent.opacity(0.5), radius: 24)
            VStack(spacing: 4) {
                Text(running ? phase.rawValue : "Ready")
                    .font(.headline)
                    .foregroundStyle(Palette.night)
                if running {
                    Text("\(Int(remaining.rounded(.up)))")
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Palette.night)
                }
            }
        }
        .frame(width: 320, height: 320)
    }

    private func formatted(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
