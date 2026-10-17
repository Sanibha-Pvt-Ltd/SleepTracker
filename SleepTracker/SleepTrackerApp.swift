import SwiftUI

@main
struct SleepTrackerApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(Palette.cream)
        }
    }
}

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if store.data.onboardingComplete {
                MainTabs()
            } else {
                OnboardingFlow()
            }
        }
        .background(ScreenBackground())
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshClock()
                Task { await store.syncHealth() }
            }
        }
        .task { await store.applyReminders() }
    }
}

struct MainTabs: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        TabView(selection: $store.selectedTab) {
            Tab("Tonight", systemImage: "moon.stars", value: AppTab.tonight) { TonightView() }
            Tab("Experiments", systemImage: "flask", value: AppTab.experiments) { ExperimentsView() }
            Tab("Nights", systemImage: "bed.double", value: AppTab.nights) { NightsView() }
        }
        .toolbarBackground(Palette.midnight, for: .tabBar)
        .sheet(isPresented: $store.showSubscriptionPreview) { SubscriptionPreviewView() }
        .fullScreenCover(isPresented: $store.showSleepMode) { SleepModeView() }
    }
}
