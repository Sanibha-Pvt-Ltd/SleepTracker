import SwiftUI

/// In-app privacy statement and medical disclaimer. Works offline.
struct ProfilePrivacyView: View {
    @Environment(\.dismiss) private var dismiss

    private let sections: [(title: String, body: String)] = [
        ("Your data stays on your device",
         "Drowse has no accounts, no servers and no analytics. Sleep sessions, sound mixes, alarms and settings are stored only on this iPhone."),
        ("Microphone",
         "During a sleep session the microphone is used to detect snoring and sleep sounds. Audio is analysed on your device and is never uploaded. Drowse only listens while you have started a sleep session."),
        ("Apple Health",
         "If you allow it, Drowse writes your sleep sessions to Apple Health. You choose what to share and can change it any time in the Health app or Settings. Deleting local data in Drowse does not remove records already saved in Apple Health."),
        ("Notifications",
         "Reminders and alarms are scheduled locally on your device."),
        ("Purchases",
         "Purchases and subscriptions are handled entirely by Apple through the App Store. Drowse never sees your payment details. Manage or cancel subscriptions in Settings › Apple ID › Subscriptions."),
        ("Not a medical device",
         "Drowse is for general wellness and information only. It is not a medical device and does not diagnose, treat or prevent any condition. If you have concerns about your sleep, snoring or breathing, talk to a healthcare professional."),
        ("Your control",
         "You can export everything Drowse stores as a JSON file, or delete all local data, from the Profile tab."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                ForEach(sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title)
                            .font(.headline)
                            .foregroundStyle(Palette.text)
                        Text(section.body)
                            .font(.subheadline)
                            .foregroundStyle(Palette.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card(padding: 18)
                }
            }
            .padding(Metrics.margin)
        }
        .nightScreen()
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }
}
