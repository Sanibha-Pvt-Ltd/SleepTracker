import SwiftUI

extension ProfileKeys {
    static let gender = "drowse.profile.gender"
    /// 0 means "not set".
    static let age = "drowse.profile.age"
    /// Always stored in centimetres; 0 means "not set".
    static let heightCm = "drowse.profile.heightCm"
    /// Always stored in kilograms; 0 means "not set".
    static let weightKg = "drowse.profile.weightKg"
    static let sleepTrouble = "drowse.profile.sleepTrouble"
    static let windDown = "drowse.profile.windDown"
}

enum ProfileChoices {
    static let genders = ["Female", "Male", "Non-binary", "Prefer not to say"]
    static let sleepTroubles = ["Falling asleep", "Waking in the night", "Waking too early", "Snoring", "No problem, just tracking"]
    static let windDowns = ["Scroll my phone", "Watch TV", "Read", "Relax or meditate", "Nothing in particular"]
}

/// Name, gender, age, height and weight. Everything is optional. Height and weight are stored in metric and
/// shown in the unit the user picked in Preferences.
struct ProfileAboutYouFields: View {
    var showName = true
    @FocusState private var nameFocused: Bool

    @AppStorage(ProfileKeys.name) private var name = ""
    @AppStorage(ProfileKeys.gender) private var gender = ""
    @AppStorage(ProfileKeys.age) private var age = 0
    @AppStorage(ProfileKeys.heightCm) private var heightCm = 0
    @AppStorage(ProfileKeys.weightKg) private var weightKg = 0
    @AppStorage(ProfileKeys.units) private var units = "metric"

    private var imperial: Bool { units == "imperial" }

    var body: some View {
        VStack(spacing: 0) {
            if showName {
                row("Name") {
                    TextField("Optional", text: $name)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit { nameFocused = false }
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.words)
                        .textContentType(.givenName)
                        .autocorrectionDisabled()
                        .foregroundStyle(Palette.text)
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("Done") { nameFocused = false }
                                    .font(.body.weight(.semibold))
                            }
                        }
                }
                divider
            }
            row("Gender") {
                Picker("Gender", selection: $gender) {
                    Text("Not set").tag("")
                    ForEach(ProfileChoices.genders, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu).tint(Palette.accent)
            }
            divider
            row("Age") {
                Picker("Age", selection: $age) {
                    Text("Not set").tag(0)
                    ForEach(13...100, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.menu).tint(Palette.accent)
            }
            divider
            row("Height") {
                if imperial {
                    Picker("Height", selection: inches) {
                        Text("Not set").tag(0)
                        ForEach(48...87, id: \.self) { Text("\($0 / 12) ft \($0 % 12) in").tag($0) }
                    }
                    .pickerStyle(.menu).tint(Palette.accent)
                } else {
                    Picker("Height", selection: $heightCm) {
                        Text("Not set").tag(0)
                        ForEach(120...220, id: \.self) { Text("\($0) cm").tag($0) }
                    }
                    .pickerStyle(.menu).tint(Palette.accent)
                }
            }
            divider
            row("Weight") {
                if imperial {
                    Picker("Weight", selection: pounds) {
                        Text("Not set").tag(0)
                        ForEach(66...440, id: \.self) { Text("\($0) lb").tag($0) }
                    }
                    .pickerStyle(.menu).tint(Palette.accent)
                } else {
                    Picker("Weight", selection: $weightKg) {
                        Text("Not set").tag(0)
                        ForEach(30...200, id: \.self) { Text("\($0) kg").tag($0) }
                    }
                    .pickerStyle(.menu).tint(Palette.accent)
                }
            }
            divider
            row("Units") {
                Picker("Units", selection: $units) {
                    Text("Metric").tag("metric")
                    Text("Imperial").tag("imperial")
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 190)
            }
        }
        .card(padding: 14)
    }

    private var inches: Binding<Int> {
        Binding(
            get: { heightCm == 0 ? 0 : min(87, max(48, Int((Double(heightCm) / 2.54).rounded()))) },
            set: { heightCm = $0 == 0 ? 0 : Int((Double($0) * 2.54).rounded()) }
        )
    }

    private var pounds: Binding<Int> {
        Binding(
            get: { weightKg == 0 ? 0 : min(440, max(66, Int((Double(weightKg) * 2.20462).rounded()))) },
            set: { weightKg = $0 == 0 ? 0 : Int((Double($0) / 2.20462).rounded()) }
        )
    }

    private var divider: some View { Divider().overlay(Palette.textFaint.opacity(0.25)) }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).foregroundStyle(Palette.text)
            Spacer(minLength: 12)
            content()
        }
        .frame(minHeight: 48)
    }
}

/// Two short questions about sleep habits, answered by tapping a choice. Tapping the chosen answer again clears it.
struct ProfileSleepHabitFields: View {
    @AppStorage(ProfileKeys.sleepTrouble) private var trouble = ""
    @AppStorage(ProfileKeys.windDown) private var windDown = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            group("What's your biggest sleep problem?", options: ProfileChoices.sleepTroubles, selection: $trouble)
            group("What do you usually do before bed?", options: ProfileChoices.windDowns, selection: $windDown)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func group(_ title: String, options: [String], selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).foregroundStyle(Palette.text)
            VStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let selected = selection.wrappedValue == option
                    Button {
                        ProfileHaptics.tap()
                        selection.wrappedValue = selected ? "" : option
                    } label: {
                        HStack {
                            Text(option).foregroundStyle(selected ? Palette.night : Palette.text)
                            Spacer()
                            if selected { Image(systemName: "checkmark").foregroundStyle(Palette.night) }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .background(selected ? Palette.accent : Palette.card,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
