import SwiftUI

// MARK: - Comparison rules

/// Steppers bound to the provisional comparison rules. New experiments copy these when they start.
struct ComparisonRulesView: View {
    @Environment(AppStore.self) private var store
    @State private var confirmReset = false

    var body: some View {
        @Bindable var store = store
        let rules = store.data.rules
        List {
            Section {
                Text("These simple, provisional rules decide which nights count and how results are worded. They're descriptive heuristics, not validated statistics.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                Label("Changes apply to experiments you start from now on. Past and running experiments keep the rules they started with.",
                      systemImage: "lock.doc")
                    .font(.footnote).foregroundStyle(Palette.cream)
            }
            .listRowBackground(Palette.surface)

            Section {
                Stepper("Aim for \(Fmt.plural(rules.targetValidNights, "usable night"))",
                        value: $store.data.rules.targetValidNights, in: max(3, rules.minValidNights)...14)
                Stepper("Compare with at least \(Fmt.plural(rules.minValidNights, "night"))",
                        value: $store.data.rules.minValidNights, in: 3...rules.targetValidNights)
            } header: {
                Text("Experiment nights").font(.footnote).foregroundStyle(Palette.creamMuted)
            } footer: {
                Text("With fewer usable nights than the minimum, a result says there isn't enough data to compare.")
            }
            .listRowBackground(Palette.surface)

            Section {
                Stepper("Look back \(Fmt.plural(rules.baselineWindowNights, "morning"))",
                        value: $store.data.rules.baselineWindowNights, in: max(7, rules.minBaselineNights)...30)
                Stepper("Need at least \(Fmt.plural(rules.minBaselineNights, "night"))",
                        value: $store.data.rules.minBaselineNights, in: 3...rules.baselineWindowNights)
            } header: {
                Text("Baseline").font(.footnote).foregroundStyle(Palette.creamMuted)
            } footer: {
                Text("Your baseline is the usable nights in this look-back window before an experiment starts. Below the minimum, Tonight collects a baseline first.")
            }
            .listRowBackground(Palette.surface)

            Section {
                Stepper("“Similar” within \(rules.similarMinutes) min",
                        value: $store.data.rules.similarMinutes, in: 5...60, step: 5)
                Stepper("Rested share differs by \(rules.restedSharePoints) points",
                        value: $store.data.rules.restedSharePoints, in: 5...50, step: 5)
                Stepper("\(Fmt.plural(rules.minCheckInsPerSide, "check-in")) needed on each side",
                        value: $store.data.rules.minCheckInsPerSide, in: 1...7)
            } header: {
                Text("Wording thresholds").font(.footnote).foregroundStyle(Palette.creamMuted)
            } footer: {
                Text("Average differences smaller than the “similar” threshold are described as similar. Rested mornings are only compared when both the baseline and the experiment have enough check-ins.")
            }
            .listRowBackground(Palette.surface)

            Section {
                Button("Reset to standard") { confirmReset = true }
                    .disabled(rules == .standard)
            } footer: {
                Text("Nights shorter than \(Fmt.duration(rules.minNightMinutes)) or longer than \(Fmt.duration(rules.maxNightMinutes)) aren't used, so naps and typos don't skew an average.")
            }
            .listRowBackground(Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ScreenBackground())
        .environment(\.defaultMinListRowHeight, 48)
        .tint(Palette.sage)
        .listSectionSpacing(24)
        .listRowSeparatorTint(Palette.divider)
        .navigationTitle("Comparison rules")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .confirmationDialog("Reset the comparison rules?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset to standard") { store.resetRules() }
        } message: {
            Text("Experiments you start from now on use the standard rules. Existing results don't change.")
        }
    }
}

// MARK: - Product measurement

/// On-device engagement counts. Explicitly not evidence of better sleep.
struct ProductMeasurementView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let metrics = store.metrics
        ScreenScroll {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow("Main measure")
                Text("\(metrics.completedExperiments)")
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Palette.cream)
                    .monospacedDigit()
                Text("Completed personal sleep experiments")
                    .font(.serif(.title3))
                    .foregroundStyle(Palette.cream)
                Text("Experiments that finished with enough nights to compare, on this device.")
                    .font(.footnote)
                    .foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .heroCard()
            .accessibilityElement(children: .combine)

            Label("Engagement counts only. They aren't evidence that anyone's sleep improved. Events never include sleep values, Health records or journal text and stay on this device.",
                  systemImage: "info.circle")
                .font(.subheadline)
                .foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Event counts")
                ForEach(Array(metrics.counts.enumerated()), id: \.offset) { i, item in
                    if i > 0 { HairlineDivider() }
                    ValueRow(label: item.0.label, value: "\(item.1)")
                        .frame(minHeight: 32)
                }
            }
        }
        .navigationTitle("Product measurement")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

// MARK: - Info pages

struct ProfileInfoPage: View {
    let title: String
    let sections: [(heading: String, body: String)]

    var body: some View {
        ScreenScroll {
            Text(title)
                .font(.serif(.title))
                .foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)
            ForEach(sections, id: \.heading) { s in
                VStack(alignment: .leading, spacing: 8) {
                    HairlineDivider()
                    Text(s.heading).font(.serif(.title3)).foregroundStyle(Palette.cream)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 8)
                    Text(s.body).font(.subheadline).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    static var privacy: ProfileInfoPage { ProfileInfoPage(title: "Privacy", sections: [
        ("Stays on your device", "Your nights, check-ins, experiments and observations are stored only in this app on this device. There's no account and no server."),
        ("Apple Health", "Read-only and sleep only, after you allow it. Tonight never writes to Health. Change access any time in the Health app → your profile → Apps → Tonight."),
        ("Journal notes", "Notes you write stay with your nights. They're never used for product measurement."),
        ("Product measurement", "Coarse usage counts (for example, “experiment completed”) are kept on this device, separately from your sleep records. They never include sleep values, Health records or journal text."),
        ("Export and delete", "Profile → Your data exports everything as a readable file, or deletes it all from this device.")
    ]) }

    static var safety: ProfileInfoPage { ProfileInfoPage(title: "Safety & guidance", sections: [
        ("Not a medical device", "Tonight doesn't diagnose, treat or screen for any sleep condition. Recorded times describe your records, not a clinical measurement."),
        ("Experiments are small", "A week of nights describes your own history. It can't show what caused a difference; other changes could also explain it."),
        ("When to see a doctor", "If sleep problems last for weeks, affect your mood, work or safety, or you snore loudly, stop breathing in your sleep or struggle to stay awake during the day, consider talking to a doctor or sleep specialist. Don't drive when drowsy.")
    ]) }

    static var platform: ProfileInfoPage { ProfileInfoPage(title: "Platform notes", sections: [
        ("Apple Health", "Importing sleep needs a device with the Health app and the HealthKit capability enabled on the app's App ID. Without it, the manual journal works the same way."),
        ("Prices", "When run from Xcode, plan prices are test prices from the app's StoreKit configuration file."),
        ("Purchases", "Purchases are real StoreKit transactions in whichever environment is configured (Xcode testing, sandbox or App Store). Premium only unlocks after the App Store confirms a verified transaction."),
        ("Comparison rules", "Results use simple, provisional rules you can adjust in Profile → Comparison rules. They're heuristics, not validated statistics."),
        ("Reminders", "Reminders are local notifications and need notification permission in iOS Settings.")
    ]) }
}
