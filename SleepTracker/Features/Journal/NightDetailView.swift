import SwiftUI

/// One night's record: what was recorded, where it came from, how it compares, and how to correct it.
struct NightDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let nightID: UUID

    @State private var showEdit = false
    @State private var confirmDelete = false
    @State private var confirmRestore = false

    init(nightID: UUID) { self.nightID = nightID }

    var body: some View {
        Group {
            if let n = store.night(id: nightID) {
                content(n)
            } else {
                ScreenScroll {
                    Text("This night is no longer in your journal.")
                        .font(.serif(.title3)).foregroundStyle(Palette.cream)
                        .padding(.top, 12)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(isPresented: $showEdit) {
            if let n = store.night(id: nightID) {
                JournalEntryForm(entry: store.journalEntry(editing: n))
            }
        }
    }

    private func content(_ n: Night) -> some View {
        ScreenScroll {
            hero(n)
            facts(n)
            WindowTimeline(night: n)
            if let stages = n.stages { divided { stagesSection(stages, n) } }
            if n.source == .microphone && !n.isCorrected && n.soundActivity != nil { divided { soundSection(n) } }
            divided { comparison(n) }
            if let note = n.note { divided { noteSection(note) } }
            if let e = store.experimentCovering(evening: n.wakeDay - 1) {
                divided {
                    VStack(alignment: .leading, spacing: 12) {
                        Eyebrow("Experiment · \(e.planTitle)")
                        Text("Evening of \(Fmt.shortDate(n.wakeDay - 1))")
                            .font(.caption).foregroundStyle(Palette.creamMuted)
                        HabitQuestion(experiment: e, evening: n.wakeDay - 1)
                    }
                }
            }
            if let orig = n.imported { divided { originalSection(orig, n) } }
            divided { actions(n) }
            Text("Durations are estimates from your entries or the source app, not medical measurements. This app doesn't diagnose or treat sleep conditions.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .navigationTitle(Fmt.shortDate(n.wakeDay))
        .confirmationDialog("Delete this night?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete night", role: .destructive) {
                store.deleteNight(id: n.id)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(JournalView.deleteMessage(n))
        }
        .confirmationDialog("Restore the original values?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore original values") { store.revertCorrection(id: n.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your corrected times are replaced by the values \(n.source == .healthKit ? "Apple Health" : n.source.label) supplied. Your note and morning check-in stay.")
        }
    }

    // MARK: Sections

    /// A hairline above a block, so sections read as a divided page rather than stacked cards.
    private func divided<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HairlineDivider()
            content()
        }
    }

    private func hero(_ n: Night) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Morning of")
            Text(Fmt.longDate(n.wakeDay))
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Fmt.duration(n.durationMinutes))
                    .font(.display).monospacedDigit()
                    .foregroundStyle(Palette.cream)
                Text(n.hasAsleepData ? "asleep" : "in bed")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Fmt.spokenDuration(n.durationMinutes)) \(n.hasAsleepData ? "asleep" : "in bed")")
            FlowLayout(spacing: 8) {
                RecordChip(n)
                if let role = store.role(of: n) { NightRoleChip(role: role) }
            }
            Text(n.durationMeaning)
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            if !store.isUsable(n) {
                Label("Not counted (outside 2–16 h). This night isn't used in averages or experiment comparisons.",
                      systemImage: "minus.circle")
                    .font(.footnote).foregroundStyle(Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 8)
    }

    /// Plain divided rows; missing values stay missing.
    private func facts(_ n: Night) -> some View {
        let feeling = store.checkIn(on: n.wakeDay)
        var rows: [(String, String?, String?)] = [
            ("Time asleep", n.asleepMinutes.map(Fmt.duration), n.asleepMinutes.map(Fmt.spokenDuration)),
            ("Time in bed", Fmt.duration(n.windowMinutes), Fmt.spokenDuration(n.windowMinutes)),
            ("Awake time", n.awakeMinutes.map(Fmt.duration), n.awakeMinutes.map(Fmt.spokenDuration)),
        ]
        if let a = n.awakenings { rows.append(("Awakenings", "\(a)", "\(a)")) }
        rows.append(("Morning feeling", feeling?.label, feeling?.label))
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HairlineDivider()
                ValueRow(label: r.0, value: r.1 ?? "Not recorded")
                    .padding(.vertical, 14)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(r.0): \(r.2 ?? "Not recorded")")
            }
        }
    }

    private func soundSection(_ n: Night) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Sound through the night")
            if let a = n.estimatedSleepStart, let b = n.estimatedSleepEnd {
                ValueRow(label: "Estimated asleep from", value: "\(Fmt.time(a)) to \(Fmt.time(b))")
            }
            SoundActivityChart(night: n)
            Text("Each bar is the number of sounds picked up in a minute. Long quiet stretches count as sleep; busy stretches in the middle as awake. Stages can't be estimated from sound. No audio was saved.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stagesSection(_ s: SleepStages, _ n: Night) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Stages")
            ValueRow(label: "Core", value: Fmt.duration(s.coreMinutes))
            ValueRow(label: "Deep", value: Fmt.duration(s.deepMinutes))
            ValueRow(label: "REM", value: Fmt.duration(s.remMinutes))
            ValueRow(label: "Awake", value: Fmt.duration(s.awakeMinutes))
            Text(n.source == .sample
                 ? "Demo data. Not a real recording."
                 : "As supplied by \(n.source == .healthKit ? "Apple Health" : n.source.label). Device stage estimates can be imprecise.")
                .font(.caption).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func comparison(_ n: Night) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Compared with the nights before")
            if !store.isUsable(n) {
                Text("This night is outside 2–16 hours, so it isn't compared.")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
            } else if let avg = store.recentAverage(before: n.wakeDay) {
                Text(comparisonSentence(n.durationMinutes, avg.minutes))
                    .font(.body).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                ComparisonBar(value: n.durationMinutes, reference: avg.minutes)
                TraceLine(avg.trace)
            } else {
                Text("Not enough nights before this morning to compare. A comparison needs at least 3 counted nights in the previous 14 mornings.")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func comparisonSentence(_ value: Int, _ reference: Int) -> String {
        let diff = value - reference
        if abs(diff) < store.data.rules.similarMinutes {
            return "Similar to your recent average of \(Fmt.duration(reference))."
        }
        return "\(Fmt.magnitude(diff)) \(diff > 0 ? "longer" : "shorter") than your recent average of \(Fmt.duration(reference))."
    }

    private func noteSection(_ note: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("Note")
            Text(note)
                .font(.body).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            Text("Stays on this device.").font(.caption).foregroundStyle(Palette.creamMuted)
        }
    }

    private func originalSection(_ orig: ImportedValues, _ n: Night) -> some View {
        let sourceName = n.source == .healthKit ? "Apple Health" : n.source.label
        return VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Original from \(sourceName)")
            Text("You corrected this night. The values \(sourceName) supplied are kept here unchanged.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            ValueRow(label: "Bedtime", value: "\(Fmt.time(orig.bedtime)) \(orig.bedtime.formatted(.dateTime.weekday(.abbreviated)))")
            ValueRow(label: "Wake time", value: "\(Fmt.time(orig.wakeTime)) \(orig.wakeTime.formatted(.dateTime.weekday(.abbreviated)))")
            ValueRow(label: "Time in bed",
                     value: Fmt.duration(max(0, Int(orig.wakeTime.timeIntervalSince(orig.bedtime) / 60))))
            ValueRow(label: "Time asleep", value: orig.asleepMinutes.map(Fmt.duration) ?? "Not recorded")
            ValueRow(label: "Awake time", value: orig.awakeMinutes.map(Fmt.duration) ?? "Not recorded")
            ValueRow(label: "Awakenings", value: orig.awakenings.map { "\($0)" } ?? "Not recorded")
            if let s = orig.stages {
                ValueRow(label: "Stages",
                         value: "Core \(Fmt.duration(s.coreMinutes)) · Deep \(Fmt.duration(s.deepMinutes)) · REM \(Fmt.duration(s.remMinutes))")
            }
            Button("Restore original values") { confirmRestore = true }
                .buttonStyle(LinkButtonStyle())
        }
    }

    private func actions(_ n: Night) -> some View {
        VStack(spacing: 6) {
            Button {
                showEdit = true
            } label: {
                Label(n.source == .manual ? "Edit" : "Correct this night", systemImage: "pencil")
            }
            .buttonStyle(SecondaryButtonStyle())
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Delete night", systemImage: "trash").foregroundStyle(Palette.caution)
            }
            .buttonStyle(LinkButtonStyle())
        }
    }
}

/// Bed → wake on one thin line, with the clock times and days at each end.
private struct WindowTimeline: View {
    let night: Night

    private func stamp(_ d: Date) -> String {
        "\(Fmt.time(d)) \(d.formatted(.dateTime.weekday(.abbreviated)))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HairlineDivider()
            Eyebrow("In bed")
            HStack(spacing: 10) {
                Circle().fill(Palette.slate).frame(width: 8, height: 8)
                Capsule().fill(Palette.sage.opacity(0.7)).frame(height: 3)
                Circle().fill(Palette.sage).frame(width: 8, height: 8)
            }
            .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(stamp(night.bedtime))
                    Spacer(minLength: 8)
                    Text(Fmt.duration(night.windowMinutes)).foregroundStyle(Palette.creamMuted)
                    Spacer(minLength: 8)
                    Text(stamp(night.wakeTime))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bed \(stamp(night.bedtime))")
                    Text("Wake \(stamp(night.wakeTime))")
                    Text("\(Fmt.duration(night.windowMinutes)) in bed").foregroundStyle(Palette.creamMuted)
                }
            }
            .font(.footnote.weight(.medium)).monospacedDigit()
            .foregroundStyle(Palette.cream)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In bed from \(Fmt.time(night.bedtime)), \(night.bedtime.formatted(.dateTime.weekday(.wide))), to \(Fmt.time(night.wakeTime)), \(night.wakeTime.formatted(.dateTime.weekday(.wide))). \(Fmt.spokenDuration(night.windowMinutes)) in bed.")
    }
}
