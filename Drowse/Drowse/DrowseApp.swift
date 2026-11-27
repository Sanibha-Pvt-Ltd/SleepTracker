import SwiftUI

@main
struct DrowseApp: App {
    init() {
        _ = PremiumStore.shared
        SleepMetricKitRecorder.shared.start()
    }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}

/// Five tabs. Each tab root is owned by one feature folder (see Drowse/README.md for the contract).
struct RootView: View {
    @AppStorage("drowse.onboarded") private var onboarded = false
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            SleepView().tabItem { Label("Sleep", systemImage: "moon.zzz.fill") }.tag(0)
            SoundsView().tabItem { Label("Sounds", systemImage: "waveform") }.tag(1)
            RelaxView().tabItem { Label("Relax", systemImage: "book.closed.fill") }.tag(2)
            AlarmView().tabItem { Label("Alarm", systemImage: "alarm.fill") }.tag(3)
            ProfileView().tabItem { Label("Profile", systemImage: "person.crop.circle") }.tag(4)
        }
        .onChange(of: SleepAutoStart.shared.pendingStart) { _, pending in if pending { selection = 0 } }
        .tint(Palette.accent)
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { _ in })) { OnboardingView() }
    }
}
