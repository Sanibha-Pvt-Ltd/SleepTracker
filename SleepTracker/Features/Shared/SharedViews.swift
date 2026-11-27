import SwiftUI

/// The one daily habit question with Yes / No / Not sure. Records adherence only; a "No" never removes a night.
/// Tapping the selected answer again clears it.
struct HabitQuestion: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let evening: Day
    var showNote = true

    var body: some View {
        let answer = experiment.adherence[evening.key]
        VStack(alignment: .leading, spacing: 12) {
            Text(experiment.kind.question(experiment.target))
                .font(.headline).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { choices(answer) }
                VStack(spacing: 10) { choices(answer) }
            }
            if showNote {
                Text("Saved as plan adherence. Nights still count in the comparison whatever you answer.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
        }
        .calmAnimation(answer)
    }

    @ViewBuilder private func choices(_ current: Adherence?) -> some View {
        ForEach(Adherence.allCases) { a in
            Button {
                store.setAdherence(current == a ? nil : a, experiment: experiment.id, evening: evening)
            } label: {
                Label(a.label, systemImage: a.symbol).fixedSize()
            }
            .buttonStyle(ChoiceStyle(selected: current == a))
            .accessibilityAddTraits(current == a ? .isSelected : [])
            .accessibilityHint(current == a ? "Double tap to clear your answer" : "")
        }
    }
}

/// Picker for an experiment's single behavioural target (time, minutes, or bedroom change).
struct TargetPicker: View {
    let kind: ExperimentKind
    @Binding var target: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kind.targetFieldName).font(.subheadline.weight(.medium)).foregroundStyle(Palette.creamMuted)
            Picker(kind.targetFieldName, selection: $target) {
                ForEach(kind.targetOptions, id: \.self) { v in
                    Text(kind.targetLabel(v)).tag(v)
                }
            }
            .targetPickerStyle(segmented: kind.targetOptions.count <= 5)
        }
    }
}

private extension View {
    /// Segmented for a few options, menu for many.
    @ViewBuilder func targetPickerStyle(segmented: Bool) -> some View {
        if segmented { pickerStyle(.segmented) } else { pickerStyle(.menu).tint(Palette.cream) }
    }
}

/// The seven planned observation nights. With a `startDay` (an evening) each night shows its date; with `nil`
/// (start depends on baseline collection) nights are numbered only, so no date is guessed.
struct PlanPreview: View {
    let kind: ExperimentKind
    let target: Int
    let startDay: Day?
    var nights = 7

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(0..<nights, id: \.self) { i in
                HStack(spacing: 12) {
                    Text("\(i + 1)")
                        .font(.footnote.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Palette.midnight)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(i == 0 ? Palette.cream : Palette.sage.opacity(0.7)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(i)).font(.subheadline.weight(.medium)).foregroundStyle(Palette.cream)
                        Text(i == 0 ? "\(startDay == nil ? "First night" : "Tonight"): \(kind.planTitle(target).lowercased())" : "Same habit, one quick check-in")
                            .font(.caption).foregroundStyle(Palette.creamMuted)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Night \(i + 1)" + (startDay.map { ", \(Fmt.longDate($0 + i))" } ?? ""))
            }
            Text(startDay == nil
                 ? "Night 1 is the first evening after your baseline is ready. Each evening: one question. Each morning: how rested you feel."
                 : "Each evening: one question. Each morning: how rested you feel. Missing nights extend the plan by up to seven evenings.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func title(_ i: Int) -> String {
        startDay.map { Fmt.shortDate($0 + i) } ?? "Night \(i + 1)"
    }
}

/// "Why this is suggested": the explicit rule sentences behind a recommendation.
struct ReasonList: View {
    let reasons: [String]
    var title = "Why this is suggested"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Palette.sage)
            ForEach(reasons, id: \.self) { r in
                Label {
                    Text(r).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(Palette.sage)
                }
                .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Opens a finished or running experiment's result on the Experiments tab, from anywhere.
extension AppStore {
    func openResult(_ id: UUID) {
        experimentsPath = [.result(id)]
        selectedTab = .experiments
    }

    func openLibrary(_ kind: ExperimentKind? = nil) {
        experimentsPath = kind.map { [.detail($0)] } ?? []
        selectedTab = .experiments
    }
}


/// Elapsed, logged and usable nights, kept distinct, with a plain explanation of any gap.
/// - elapsed: evenings of the plan whose morning has arrived (paused days excluded)
/// - logged: of those, mornings that have any record
/// - usable: of those, records inside the usable range, counted in the comparison
struct ProgressCounts: View {
    @Environment(AppStore.self) private var store
    let progress: ExperimentProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(progress.resolved.count) elapsed · \(progress.loggedCount) logged · \(progress.validCount) usable")
                .font(.footnote.weight(.medium)).foregroundStyle(Palette.creamMuted).monospacedDigit()
                .accessibilityLabel("\(Fmt.plural(progress.resolved.count, "night")) elapsed, \(progress.loggedCount) logged, \(progress.validCount) usable")
            if progress.missingCount > 0 {
                Text("\(Fmt.plural(progress.missingCount, "night")) with no record. Missing nights stay missing; you can still log them in the Journal.")
                    .font(.caption).foregroundStyle(Palette.creamMuted).fixedSize(horizontal: false, vertical: true)
            }
            if progress.unusableCount > 0 {
                Text("\(Fmt.plural(progress.unusableCount, "logged night")) outside \(Fmt.duration(store.data.rules.minNightMinutes))–\(Fmt.duration(store.data.rules.maxNightMinutes)), so not counted. Check the times in the Journal.")
                    .font(.caption).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Banner for storage problems (couldn't save, or the saved file couldn't be read).
struct StorageBanner: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "externaldrive.badge.exclamationmark")
            .font(.footnote).foregroundStyle(Palette.caution)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.caution.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.caution.opacity(0.35)))
    }
}

/// "Baseline night" / "Experiment night 3" so the two sets of nights are never confused.
struct NightRoleChip: View {
    let role: AppStore.NightRole
    var body: some View {
        let (text, symbol): (String, String) = switch role {
        case .baseline(let t): ("Baseline for \(t)", "ruler")
        case .experiment(let t, let n): ("Experiment night \(n) · \(t)", "flask")
        }
        Label(text, systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .font(.caption).foregroundStyle(Palette.slate)
            .fixedSize(horizontal: false, vertical: true)
    }
}
