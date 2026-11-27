import SwiftUI

// Reusable pieces for the one-question-per-screen onboarding. Everything respects Reduce Motion.

/// Header icon with a bounce on entry and a slow, soft halo.
struct OnboardingHeaderIcon: View {
    let symbol: String
    var tint: Color = Palette.accent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.14))
                .frame(width: 112, height: 112)
                .scaleEffect(pulse ? 1.12 : 0.92)
                .opacity(pulse ? 0.35 : 0.9)
            Circle()
                .fill(tint.opacity(0.18))
                .frame(width: 88, height: 88)
            Image(systemName: symbol)
                .font(.system(size: 40))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: appeared)
        }
        .scaleEffect(appeared || reduceMotion ? 1 : 0.55)
        .opacity(appeared || reduceMotion ? 1 : 0)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.6)) { appeared = true }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

/// Fades and lifts a view in after a short, index-based delay so a screen builds from the top down.
private struct OnboardingReveal: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 16)
            .onAppear {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.42).delay(Double(index) * 0.07)) { shown = true }
            }
    }
}

extension View {
    func onboardingReveal(_ index: Int) -> some View { modifier(OnboardingReveal(index: index)) }
}

/// Name entry. Optional; the return key and the keyboard's Done button both close the keyboard.
struct OnboardingNameField: View {
    @AppStorage(ProfileKeys.name) private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $name, prompt: Text("Your name").foregroundStyle(Palette.textFaint))
            .focused($focused)
            .submitLabel(.done)
            .onSubmit { focused = false }
            .multilineTextAlignment(.center)
            .font(.title2.weight(.semibold))
            .textInputAutocapitalization(.words)
            .textContentType(.givenName)
            .autocorrectionDisabled()
            .foregroundStyle(Palette.text)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(focused ? Palette.accent : .clear, lineWidth: 1.5)
            )
            .animation(.easeOut(duration: 0.2), value: focused)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = false }.font(.body.weight(.semibold))
                }
            }
    }
}

/// A list of single-choice answers. Tapping the chosen answer again clears it.
struct OnboardingChoiceList: View {
    let options: [String]
    @Binding var selection: String

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(options.enumerated()), id: \.element) { index, option in
                let selected = selection == option
                Button {
                    ProfileHaptics.tap()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        selection = selected ? "" : option
                    }
                } label: {
                    HStack {
                        Text(option)
                            .font(.body.weight(.medium))
                            .foregroundStyle(selected ? Palette.night : Palette.text)
                        Spacer()
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Palette.night)
                            .scaleEffect(selected ? 1 : 0.3)
                            .opacity(selected ? 1 : 0)
                            .symbolEffect(.bounce, value: selected)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 54)
                    .background(selected ? Palette.accent : Palette.card,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .scaleEffect(selected ? 1.02 : 1)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .onboardingReveal(index + 3)
            }
        }
    }
}

/// A scroll wheel for age. Nothing is saved until the user moves the wheel, so continuing without touching it
/// leaves the answer unset.
struct OnboardingAgeWheel: View {
    @AppStorage(ProfileKeys.age) private var age = 0
    @State private var value = 28

    var body: some View {
        VStack(spacing: 10) {
            Picker("Age", selection: $value) {
                ForEach(13...100, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.wheel)
            .frame(height: 170)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onChange(of: value) { _, new in age = new }
            .onAppear { if age != 0 { value = age } }
            OnboardingWheelFooter(isSet: age != 0) { age = 0 }
        }
    }
}

/// A height or weight wheel that shows metric or imperial units. The value is always stored in metric.
struct OnboardingMeasureWheel: View {
    @AppStorage private var stored: Int
    @AppStorage(ProfileKeys.units) private var units = "metric"
    @State private var metricValue: Int

    private let metricRange: ClosedRange<Int>
    private let imperialRange: ClosedRange<Int>
    /// How many metric units one imperial unit is (2.54 cm per inch, 0.45359 kg per pound).
    private let metricPerImperial: Double
    private let metricLabel: (Int) -> String
    private let imperialLabel: (Int) -> String

    init(key: String, defaultMetric: Int, metricRange: ClosedRange<Int>, imperialRange: ClosedRange<Int>,
         metricPerImperial: Double, metricLabel: @escaping (Int) -> String, imperialLabel: @escaping (Int) -> String) {
        _stored = AppStorage(wrappedValue: 0, key)
        _metricValue = State(initialValue: defaultMetric)
        self.metricRange = metricRange
        self.imperialRange = imperialRange
        self.metricPerImperial = metricPerImperial
        self.metricLabel = metricLabel
        self.imperialLabel = imperialLabel
    }

    private var imperial: Bool { units == "imperial" }

    private var imperialValue: Binding<Int> {
        Binding(
            get: { min(imperialRange.upperBound, max(imperialRange.lowerBound, Int((Double(metricValue) / metricPerImperial).rounded()))) },
            set: { metricValue = Int((Double($0) * metricPerImperial).rounded()) }
        )
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Units", selection: $units.animation(.easeInOut(duration: 0.25))) {
                Text("Metric").tag("metric")
                Text("Imperial").tag("imperial")
            }
            .pickerStyle(.segmented)

            Group {
                if imperial {
                    Picker("Value", selection: imperialValue) {
                        ForEach(Array(imperialRange), id: \.self) { Text(imperialLabel($0)).tag($0) }
                    }
                } else {
                    Picker("Value", selection: $metricValue) {
                        ForEach(Array(metricRange), id: \.self) { Text(metricLabel($0)).tag($0) }
                    }
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 170)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onChange(of: metricValue) { _, new in stored = new }
            .onAppear { if stored != 0 { metricValue = stored } }

            OnboardingWheelFooter(isSet: stored != 0) { stored = 0 }
        }
    }
}

private struct OnboardingWheelFooter: View {
    let isSet: Bool
    let clear: () -> Void

    var body: some View {
        HStack {
            Text(isSet ? "Saved" : "Scroll to choose, or continue to skip")
                .font(.footnote)
                .foregroundStyle(isSet ? Palette.good : Palette.textFaint)
                .contentTransition(.opacity)
            Spacer()
            if isSet {
                Button("Prefer not to say") { withAnimation { clear() } }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.accent)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isSet)
    }
}
