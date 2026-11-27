import SwiftUI

/// Journal tab: log a night, sync Apple Health, and browse every recorded night by month.
struct JournalView: View {
    @Environment(AppStore.self) private var store
    @State private var showForm = false
    @State private var pendingDelete: Night?

    private var sections: [(title: String, nights: [Night])] {
        var out: [(title: String, nights: [Night])] = []
        for n in store.nights {
            let title = Fmt.monthTitle(n.wakeDay)
            if let i = out.indices.last, out[i].title == title { out[i].nights.append(n) } else { out.append((title, [n])) }
        }
        return out
    }

    private static let rowInsets = EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin)

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 20) {
                        RootHeader(title: "Journal", subtitle: "Your sleep diary")
                        logButton
                        if store.healthConnected { HealthSyncRow() }
                        if store.nights.isEmpty { emptyState }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                    .listRowInsets(Self.rowInsets)
                    // Keeps the header's buttons independently tappable inside a List row.
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                ForEach(sections, id: \.title) { section in
                    Section {
                        Text(section.title)
                            .font(.serif(.title3)).foregroundStyle(Palette.cream)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 20).padding(.bottom, 4)
                            .listRowInsets(Self.rowInsets)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        ForEach(section.nights) { n in
                            NavigationLink(value: n.id) { JournalNightRow(night: n) }
                                .listRowInsets(Self.rowInsets)
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(Palette.divider)
                                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                                .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button { pendingDelete = n } label: { Label("Delete", systemImage: "trash") }
                                        .tint(.red)
                                }
                                .contextMenu {
                                    Button(role: .destructive) { pendingDelete = n } label: {
                                        Label("Delete night", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(ScreenBackground())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { NightDetailView(nightID: $0) }
            .calmAnimation(store.nights.map(\.id))
        }
        .sheet(isPresented: $showForm) {
            JournalEntryForm(entry: store.journalEntry(for: store.today))
        }
        .confirmationDialog("Delete this night?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible,
                            presenting: pendingDelete) { n in
            Button("Delete night", role: .destructive) { store.deleteNight(id: n.id) }
            Button("Cancel", role: .cancel) {}
        } message: { n in
            Text(Self.deleteMessage(n))
        }
    }

    static func deleteMessage(_ n: Night) -> String {
        var s = "The record for the morning of \(Fmt.longDate(n.wakeDay)) will be removed from your journal."
        if n.source == .healthKit {
            s += " Apple Health keeps its own copy, so a later sync may bring it back."
        }
        return s
    }

    private var logButton: some View {
        let existing = store.night(wakeDay: store.today)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                showForm = true
            } label: {
                Label(existing == nil ? "Log a night" : "Edit this morning's night",
                      systemImage: existing == nil ? "plus" : "pencil")
            }
            .buttonStyle(PrimaryButtonStyle())
            if existing != nil {
                Text("This morning is logged")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            HairlineDivider().padding(.bottom, 8)
            Text("No nights yet").font(.serif(.title3)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            Text("Log a night by entering when you went to bed and woke up. You can add an estimate of time asleep, how rested you felt, and a short note.")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text(store.healthConnected
                 ? "Apple Health is connected. Nights it has recorded appear here after a sync."
                 : "Prefer automatic records? Connect Apple Health from your profile, and recorded nights appear here labelled “Imported · Apple Health”.")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            if !store.healthConnected {
                Button("Open profile") { store.showProfile = true }
                    .buttonStyle(LinkButtonStyle())
            }
        }
    }
}

/// Apple Health status: last sync, "Sync now", and the latest notice or error. Quiet, no container.
private struct HealthSyncRow: View {
    @Environment(AppStore.self) private var store

    private var lastSyncText: String {
        guard let d = store.data.healthLastSync else { return "Not synced yet" }
        return "Last synced \(d.formatted(.relative(presentation: .named)))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    status
                    Spacer(minLength: 8)
                    syncButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    status
                    syncButton
                }
            }
            if let error = store.healthError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let notice = store.healthNotice {
                Text(notice)
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .calmAnimation(store.isSyncingHealth)
    }

    private var status: some View {
        HStack(spacing: 10) {
            Image(systemName: SleepSource.healthKit.symbol).foregroundStyle(Palette.sage)
                .font(.footnote)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Apple Health").font(.footnote.weight(.medium)).foregroundStyle(Palette.cream)
                Text(lastSyncText).font(.caption).foregroundStyle(Palette.creamMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var syncButton: some View {
        Button {
            Task { await store.syncHealth() }
        } label: {
            HStack(spacing: 6) {
                if store.isSyncingHealth {
                    ProgressView().tint(Palette.sage)
                    Text("Syncing…")
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath").accessibilityHidden(true)
                    Text("Sync now")
                }
            }
            .fixedSize()
        }
        .buttonStyle(LinkButtonStyle())
        .disabled(store.isSyncingHealth)
        .accessibilityLabel(store.isSyncingHealth ? "Syncing with Apple Health" : "Sync now with Apple Health")
    }
}

/// One night in the journal list: date at left, duration and times in the middle, quiet details below.
private struct JournalNightRow: View {
    @Environment(AppStore.self) private var store
    let night: Night

    var body: some View {
        let feeling = store.checkIn(on: night.wakeDay)
        let usable = store.isUsable(night)
        HStack(alignment: .top, spacing: 16) {
            dateColumn
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        durationText
                        Spacer(minLength: 4)
                        if let feeling { rested(feeling) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        durationText
                        if let feeling { rested(feeling) }
                    }
                }
                Text("\(Fmt.time(night.bedtime)) – \(Fmt.time(night.wakeTime))")
                    .font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    RecordChip(night)
                    if night.note != nil {
                        Label("Note", systemImage: "text.alignleft")
                            .font(.caption).foregroundStyle(Palette.creamMuted)
                    }
                }
                if let role = store.role(of: night) { NightRoleChip(role: role) }
                if !usable {
                    Label("Not counted (outside 2–16 h)", systemImage: "minus.circle")
                        .font(.footnote).foregroundStyle(Palette.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 14)
        .labelStyle(.titleAndIcon)   // List rows otherwise apply an icon-column style to Labels.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(feeling: feeling, usable: usable))
    }

    private var dateColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(night.wakeDay.day)")
                .font(.serif(.title2)).monospacedDigit().foregroundStyle(Palette.cream)
            Text(night.wakeDay.date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.caption).textCase(.uppercase).foregroundStyle(Palette.creamMuted)
        }
        .frame(minWidth: 40, alignment: .leading)
    }

    private func rested(_ feeling: RestedLevel) -> some View {
        Label(feeling.label, systemImage: feeling.symbol)
            .font(.caption).foregroundStyle(Palette.slate).fixedSize()
    }

    private var durationText: some View {
        Text(Fmt.duration(night.durationMinutes))
            .font(.serif(.title3)).monospacedDigit()
            .foregroundStyle(Palette.cream)
    }

    private func accessibilityText(feeling: RestedLevel?, usable: Bool) -> String {
        var parts = ["Morning of \(Fmt.longDate(night.wakeDay))",
                     "\(Fmt.spokenDuration(night.durationMinutes)) \(night.hasAsleepData ? "asleep" : "in bed")",
                     "\(Fmt.time(night.bedtime)) to \(Fmt.time(night.wakeTime))",
                     night.recordKind.label]
        if let feeling { parts.append("Felt \(feeling.label)") }
        if night.note != nil { parts.append("Has a note") }
        if !usable { parts.append("Not counted, outside 2 to 16 hours") }
        return parts.joined(separator: ", ")
    }
}
