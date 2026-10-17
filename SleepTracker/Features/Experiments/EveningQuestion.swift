import SwiftUI

/// The one daily yes/no question. Records adherence only; "No" never removes a night from the comparison.
struct EveningQuestion: View {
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
            HStack(spacing: 10) {
                choice("Yes", symbol: "checkmark", value: true, current: answer)
                choice("No", symbol: "xmark", value: false, current: answer)
            }
            if showNote {
                Text("Saved as plan adherence. Nights where you answer No still count in the comparison.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
        }
        .calmAnimation(answer)
    }

    private func choice(_ title: String, symbol: String, value: Bool, current: Bool?) -> some View {
        Button {
            store.setAdherence(current == value ? nil : value, experiment: experiment.id, evening: evening)
        } label: {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(ChoiceStyle(selected: current == value))
        .accessibilityAddTraits(current == value ? .isSelected : [])
        .accessibilityHint(current == value ? "Double tap to clear your answer" : "")
    }
}
