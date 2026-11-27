import AVFoundation
import Charts
import Observation
import SwiftUI

// MARK: - Score ring

struct SleepScoreRing: View {
    let score: Int?
    var size: CGFloat = 120
    var lineWidth: CGFloat = 12

    var body: some View {
        ZStack {
            Circle().stroke(Palette.cardRaised, lineWidth: lineWidth)
            if let score {
                Circle()
                    .trim(from: 0, to: CGFloat(score) / 100)
                    .stroke(AngularGradient(colors: [Palette.accent, Palette.good], center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * Double(score) / 100)),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(score)").font(.system(size: size * 0.34, weight: .bold, design: .rounded)).foregroundStyle(Palette.text)
                    Text(SleepFormat.scoreLabel(score)).font(.caption.weight(.medium)).foregroundStyle(Palette.textMuted)
                }
            } else {
                Text("No\nscore").multilineTextAlignment(.center).font(.caption.weight(.medium)).foregroundStyle(Palette.textFaint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "Sleep score \($0), \(SleepFormat.scoreLabel($0))" } ?? "No sleep score")
    }
}

// MARK: - Stat tile

struct SleepStatTile: View {
    let icon: String
    let title: String
    let value: String
    var tint: Color = Palette.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(Palette.textMuted)
                .labelStyle(.titleAndIcon)
                .imageScale(.small)
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.text)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
        .accessibilityElement(children: .combine)
    }
}

struct SleepSectionTitle: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline).foregroundStyle(Palette.text)
            if let subtitle { Text(subtitle).font(.caption).foregroundStyle(Palette.textFaint) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Charts

/// Stepped Awake / Light / Deep chart.
struct SleepHypnogramChart: View {
    let night: SleepNight

    var body: some View {
        Chart {
            ForEach(night.summary.phases.filter { $0.phase.isStage }, id: \.startMinute) { seg in
                RectangleMark(
                    xStart: .value("From", night.date(atMinute: seg.startMinute)),
                    xEnd: .value("To", night.date(atMinute: seg.endMinute)),
                    yStart: .value("Row", seg.phase.row - 0.36),
                    yEnd: .value("Row", seg.phase.row + 0.36)
                )
                .cornerRadius(3)
                .foregroundStyle(seg.phase.color)
            }
        }
        .chartYScale(domain: -0.5...3.5)
        .chartXScale(domain: night.start...night.end)
        .chartYAxis {
            // Legacy rule-based estimates never had REM, so that row is not drawn for them.
            AxisMarks(values: night.stageSource == .legacyRules ? [0.0, 1.0, 3.0] : [0.0, 1.0, 2.0, 3.0]) { value in
                AxisGridLine().foregroundStyle(Palette.textFaint.opacity(0.25))
                AxisValueLabel {
                    if let v = value.as(Double.self), let phase = SleepPhase.allCases.first(where: { $0.row == v }) {
                        Text(phase.label).font(.caption2).foregroundStyle(Palette.textMuted)
                    }
                }
            }
        }
        .chartXAxis { SleepTimeAxis.marks }
        .frame(height: 150)
        .accessibilityLabel("Sleep stage estimate chart")
    }
}

/// Loudness (faint area) with snoring intensity bars on top.
struct SleepSnoreChart: View {
    let night: SleepNight

    var body: some View {
        Chart {
            ForEach(Array(night.bins.enumerated()), id: \.offset) { i, bin in
                AreaMark(x: .value("Time", night.date(atMinute: i)), y: .value("Loudness", bin.covered ? Double(bin.level) : 0))
                    .foregroundStyle(Palette.accent.opacity(0.25))
                    .interpolationMethod(.monotone)
            }
            ForEach(Array(night.bins.enumerated()).filter { $0.element.isSnoring }, id: \.offset) { i, bin in
                BarMark(x: .value("Time", night.date(atMinute: i), unit: .minute), y: .value("Snoring", Double(bin.snore)), width: .fixed(2))
                    .foregroundStyle(Palette.warn)
            }
        }
        .chartYScale(domain: 0...1)
        .chartXScale(domain: night.start...night.end)
        .chartYAxis(.hidden)
        .chartXAxis { SleepTimeAxis.marks }
        .frame(height: 120)
        .accessibilityLabel("Snoring timeline")
    }
}

/// Last 7 wake-up days: hours asleep with an 8 h goal line.
struct SleepWeekChart: View {
    let nights: [SleepNight]

    var body: some View {
        Chart {
            ForEach(nights.filter(\.hasStageData)) { n in
                BarMark(x: .value("Night", n.wakeDay, unit: .day), y: .value("Hours asleep", Double(n.summary.asleepMinutes) / 60))
                    .foregroundStyle(Double(n.summary.asleepMinutes) >= Double(SleepAnalyzer.targetMinutes) * 0.875 ? Palette.accent : Palette.accent.opacity(0.45))
                    .cornerRadius(4)
                    .annotation(position: .top, spacing: 2) {
                        if let score = n.summary.score {
                            Text("\(score)").font(.caption2.weight(.semibold)).foregroundStyle(Palette.textMuted)
                        }
                    }
            }
            RuleMark(y: .value("Goal", 8))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Palette.accentWarm.opacity(0.8))
                .annotation(position: .top, alignment: .leading, spacing: 0) {
                    Text("8h goal").font(.caption2).foregroundStyle(Palette.accentWarm)
                }
        }
        .chartYScale(domain: 0...10.5)
        .chartYAxis {
            AxisMarks(values: [0, 4, 8]) { _ in
                AxisGridLine().foregroundStyle(Palette.textFaint.opacity(0.2))
                AxisValueLabel().foregroundStyle(Palette.textFaint)
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow)).foregroundStyle(Palette.textMuted)
            }
        }
        .frame(height: 150)
        .accessibilityLabel("Hours asleep over the last week")
    }
}

enum SleepTimeAxis {
    @AxisContentBuilder
    static var marks: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(Palette.textFaint.opacity(0.2))
            AxisValueLabel(format: .dateTime.hour()).foregroundStyle(Palette.textFaint)
        }
    }
}

// MARK: - Clip playback

@Observable
final class SleepClipPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var playingID: UUID?
    private(set) var failed = false
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(clip: SleepClip, url: URL) {
        if playingID == clip.id { stop(); return }
        stop()
        do {
            try SleepAudioPipeline.configureSession()
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            guard p.play() else { failed = true; return }
            player = p
            playingID = clip.id
            failed = false
        } catch {
            failed = true
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        // Delegate callbacks arrive on the main thread.
        MainActor.assumeIsolated { playingID = nil }
    }
}
