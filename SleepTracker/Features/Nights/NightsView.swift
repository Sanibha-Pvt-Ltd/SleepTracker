import SwiftUI

struct NightsView: View {
    @Environment(AppStore.self) private var store
    #if DEBUG
    @State private var showForm = UserDefaults.standard.bool(forKey: "showNightForm")
    #else
    @State private var showForm = false
    #endif
    @State private var path: [UUID] = []

    private var sections: [(title: String, nights: [Night])] {
        var out: [(String, [Night])] = []
        for n in store.nights {
            let title = Fmt.monthTitle(n.wakeDay)
            if let i = out.indices.last, out[i].0 == title { out[i].1.append(n) } else { out.append((title, [n])) }
        }
        return out
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScreenScroll {
                ScreenHeader(title: "Nights", subtitle: "Your recorded history") {
                    RoundIconButton(systemName: "plus", label: "Add a night") { showForm = true }
                }

                if store.hasSampleNights {
                    SampleNotice(text: "Some nights below are sample data")
                }

                trendCard

                if store.nights.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("No nights yet", systemImage: "moon.zzz").font(.headline).foregroundStyle(Palette.cream)
                        Text("Add a night by entering when you went to bed and woke up, track tonight with the microphone, or connect Apple Health in Settings.")
                            .font(.subheadline).foregroundStyle(Palette.creamMuted)
                        Button("Log a night") { showForm = true }.buttonStyle(PrimaryButtonStyle())
                    }
                    .card()
                }

                ForEach(sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        Eyebrow(section.title)
                        VStack(spacing: 0) {
                            ForEach(Array(section.nights.enumerated()), id: \.element.id) { i, n in
                                if i > 0 { HairlineDivider().padding(.horizontal, 12) }
                                NavigationLink(value: n.id) { NightRow(night: n) }.buttonStyle(.plain)
                            }
                        }
                        .card(padding: 4)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { NightDetailView(nightID: $0) }
        }
        #if DEBUG
        .onAppear {
            if UserDefaults.standard.bool(forKey: "openLatestNight"), path.isEmpty, let n = store.nights.first { path = [n.id] }
        }
        #endif
        .sheet(isPresented: $showForm) {
            NightFormView(editing: nil, defaultWakeDay: store.today)
        }
    }

    private var trendCard: some View {
        let valid = store.validNights(endingAt: store.today, days: 30)
        let avg = valid.isEmpty ? nil : Int((Double(valid.map(\.durationMinutes).reduce(0, +)) / Double(valid.count)).rounded())
        return VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Last 30 nights")
            HStack(alignment: .firstTextBaseline) {
                Text(avg.map(Fmt.duration) ?? "–").font(.serif(.title)).monospacedDigit().foregroundStyle(Palette.cream)
                Text("average").font(.subheadline).foregroundStyle(Palette.creamMuted)
                Spacer()
                Text("\(valid.count) of 30 nights").font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
            }
            .accessibilityElement(children: .combine)
            TrendChart(nights: store.data.nights, endDay: store.today)
            Text("Dots show each night's duration. Manual nights are logged windows, not measured sleep. Small marks are days with no night.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .card()
    }
}

struct NightRow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let night: Night
    @ScaledMetric(relativeTo: .body) private var dateWidth: CGFloat = 44

    var body: some View {
        let feeling = store.checkIn(on: night.wakeDay)
        HStack(alignment: .center, spacing: 14) {
            if !typeSize.isAccessibilitySize { dateBlock }
            VStack(alignment: .leading, spacing: 6) {
                if typeSize.isAccessibilitySize {
                    Text(Fmt.shortDate(night.wakeDay)).font(.subheadline.weight(.medium)).foregroundStyle(Palette.cream)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.duration(night.durationMinutes)).font(.title3.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Palette.cream)
                    Spacer(minLength: 8)
                    if let feeling {
                        Image(systemName: feeling.symbol).font(.subheadline).foregroundStyle(Palette.slate)
                            .accessibilityLabel(feeling.label)
                    }
                }
                DurationBar(minutes: night.durationMinutes)
                FlowLayout(spacing: 10) {
                    Text("\(Fmt.time(night.bedtime)) – \(Fmt.time(night.wakeTime))").monospacedDigit()
                    Label(night.source.label, systemImage: night.source.symbol)
                        .foregroundStyle(night.source == .sample ? Palette.caution : Palette.creamMuted)
                    if night.edited { EditedMarker() }
                }
                .font(.caption).foregroundStyle(Palette.creamMuted)
            }
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.creamMuted)
                .accessibilityHidden(true)
        }
        .padding(14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var dateBlock: some View {
        VStack(spacing: 0) {
            Text(night.wakeDay.date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(Palette.sage)
            Text("\(night.wakeDay.day)").font(.serif(.title2, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Palette.cream)
        }
        .frame(width: dateWidth)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.midnight.opacity(0.5)))
        .accessibilityLabel(Fmt.longDate(night.wakeDay))
    }
}

/// Thin horizontal bar: night duration on a fixed 0–10 h scale, with an 8 h tick for orientation.
struct DurationBar: View {
    let minutes: Int
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.cream.opacity(0.07))
                Capsule().fill(Palette.sage.opacity(0.85))
                    .frame(width: max(4, w * min(Double(minutes) / 600, 1)))
                Rectangle().fill(Palette.cream.opacity(0.35)).frame(width: 1, height: 8).offset(x: w * 0.8)
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

// MARK: - Detail

struct NightDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let nightID: UUID
    @State private var editing = false
    @State private var confirmDelete = false

    var body: some View {
        ScreenScroll {
            if let n = store.night(id: nightID) {
                content(n)
            } else {
                Text("This night no longer exists.").foregroundStyle(Palette.creamMuted)
            }
        }
        .navigationTitle("Night")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(isPresented: $editing) {
            if let n = store.night(id: nightID) { NightFormView(editing: n, defaultWakeDay: n.wakeDay) }
        }
    }

    @ViewBuilder private func content(_ n: Night) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Fmt.longDate(n.wakeDay)).font(.subheadline).foregroundStyle(Palette.creamMuted)
            Text(Fmt.duration(n.durationMinutes)).font(.serif(.largeTitle)).monospacedDigit().foregroundStyle(Palette.cream)
                .accessibilityLabel(Fmt.spokenDuration(n.durationMinutes))
            FlowLayout {
                SourceChip(source: n.source)
                if n.edited { EditedMarker() }
            }
            Text(n.durationMeaning).font(.footnote).foregroundStyle(Palette.creamMuted)
        }

        SleepReportSections(night: n)

        VStack(alignment: .leading, spacing: 10) {
            ValueRow(label: n.source == .microphone ? "Started tracking" : "Bedtime",
                     value: n.bedtime.formatted(date: .abbreviated, time: .shortened))
            ValueRow(label: n.source == .microphone ? "Stopped tracking" : "Wake time",
                     value: n.wakeTime.formatted(date: .abbreviated, time: .shortened))
            ValueRow(label: "Source", value: n.source.label)
            if n.edited {
                Text("Edited after it was first recorded.").font(.footnote).foregroundStyle(Palette.creamMuted)
            }
        }
        .card()

        detailsCard(n)

        VStack(spacing: 10) {
            Button("Edit night") { editing = true }.buttonStyle(SecondaryButtonStyle())
            Button("Delete night", role: .destructive) { confirmDelete = true }
                .buttonStyle(LinkButtonStyle()).foregroundStyle(Palette.caution)
        }
        .confirmationDialog("Delete this night?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete night", role: .destructive) {
                store.deleteNight(id: n.id)
                dismiss()
            }
        } message: {
            Text("Experiments that already finished keep their saved results. A running experiment will no longer count this night.")
        }
    }

    @ViewBuilder private func detailsCard(_ n: Night) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("From \(n.source.label)")
            if n.source == .microphone {
                if let a = n.estimatedSleepStart, let b = n.estimatedSleepEnd {
                    ValueRow(label: "Estimated asleep from", value: "\(Fmt.time(a)) to \(Fmt.time(b))")
                }
                SoundActivityChart(night: n)
                Text("Each bar is the number of sounds picked up in a minute. Long quiet stretches are counted as sleep; busy stretches in the middle as awake. Sleep stages can't be estimated from sound and aren't shown.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            if n.stages == nil && n.awakenings == nil && n.source != .microphone {
                Text(n.source == .manual
                     ? "Sleep stages and awakenings aren't available for manually logged nights."
                     : "This source didn't supply sleep stages or awakenings for this night.")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            if n.source == .sample {
                Text("Sample stages and awakenings are made up for demonstration.")
                    .font(.footnote).foregroundStyle(Palette.caution)
            }
        }
        .card()
    }
}

// MARK: - Add / edit

struct NightFormView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let editing: Night?
    @State private var bedtime: Date
    @State private var wakeTime: Date
    @State private var feeling: RestedLevel?
    @State private var error: String?

    init(editing: Night?, defaultWakeDay: Day) {
        self.editing = editing
        if let n = editing {
            _bedtime = State(initialValue: n.bedtime)
            _wakeTime = State(initialValue: n.wakeTime)
            _feeling = State(initialValue: nil)   // Filled in onAppear (needs the store).
        } else {
            let wake = min(defaultWakeDay.at(minutes: 7 * 60), Date())
            _wakeTime = State(initialValue: wake)
            _bedtime = State(initialValue: (defaultWakeDay - 1).at(minutes: 23 * 60))
            _feeling = State(initialValue: nil)
        }
    }

    private var windowMinutes: Int { Int(wakeTime.timeIntervalSince(bedtime) / 60) }

    private var timesChanged: Bool {
        guard let e = editing else { return false }
        return e.bedtime != bedtime || e.wakeTime != wakeTime
    }

    var body: some View {
        NavigationStack {
            ScreenScroll {
                Text(editing == nil ? "Log a night" : "Edit night")
                    .font(.serif(.largeTitle)).foregroundStyle(Palette.cream)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 14) {
                    DatePicker("Bedtime", selection: $bedtime, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                    HairlineDivider()
                    DatePicker("Wake time", selection: $wakeTime, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                }
                .foregroundStyle(Palette.cream)
                .card()

                VStack(alignment: .leading, spacing: 6) {
                    if windowMinutes > 0 {
                        ValueRow(label: "Logged window", value: Fmt.duration(windowMinutes))
                    } else {
                        Label("Wake time must be after bedtime.", systemImage: "exclamationmark.triangle")
                            .font(.subheadline).foregroundStyle(Palette.caution)
                    }
                    Text("This is the time between bed and wake, not measured time asleep.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                }
                .card()

                VStack(alignment: .leading, spacing: 12) {
                    Eyebrow("Morning feeling (optional)")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { feelingButtons }
                        VStack(spacing: 10) { feelingButtons }
                    }
                    Text("How rested you felt on waking up this morning.").font(.footnote).foregroundStyle(Palette.creamMuted)
                }
                .card()

                if let e = editing {
                    VStack(alignment: .leading, spacing: 6) {
                        SourceChip(source: e.source)
                        Text("Changing the times marks this night as Edited and keeps its original source.")
                            .font(.footnote).foregroundStyle(Palette.creamMuted)
                        if e.stages != nil || e.awakenings != nil || e.asleepMinutes != nil || e.soundActivity != nil {
                            Text("Changing the times removes the details \(e.source.label) supplied (time asleep, stages, awakenings, sound), since they no longer match. The night becomes a logged window.")
                                .font(.footnote).foregroundStyle(Palette.caution)
                        }
                    }
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Palette.caution)
                }

                Button("Save night", action: save).buttonStyle(PrimaryButtonStyle()).disabled(windowMinutes <= 0)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .onAppear {
            if let e = editing { feeling = store.checkIn(on: e.wakeDay) }
        }
    }

    @ViewBuilder private var feelingButtons: some View {
        ForEach(RestedLevel.allCases) { level in
            Button {
                feeling = feeling == level ? nil : level
            } label: {
                Label(level.label, systemImage: level.symbol)
            }
            .buttonStyle(ChoiceStyle(selected: feeling == level))
            .accessibilityAddTraits(feeling == level ? .isSelected : [])
        }
    }

    private func save() {
        var n = editing ?? Night(bedtime: bedtime, wakeTime: wakeTime, source: .manual)
        n.bedtime = bedtime
        n.wakeTime = wakeTime
        if timesChanged { n.clearSourceDetails() }
        if let err = store.saveNight(n, feeling: feeling) {
            error = err.message
        } else {
            dismiss()
        }
    }
}
