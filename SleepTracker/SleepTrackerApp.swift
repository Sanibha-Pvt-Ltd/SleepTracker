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
        @Bindable var store = store
        Group {
            if store.data.onboardingComplete {
                MainTabs()
            } else {
                OnboardingFlow()
            }
        }
        .background(ScreenBackground())
        .sheet(isPresented: $store.showPaywall) { PaywallView() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshClock()
                Task { await store.syncHealth() }
            }
        }
        .task {
            await store.applyReminders()
            await store.refreshEntitlement()
        }
    }
}

struct MainTabs: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        TabView(selection: $store.selectedTab) {
            Tab("Tonight", systemImage: "moon", value: AppTab.tonight) { TonightView() }
            Tab("Experiments", systemImage: "flask", value: AppTab.experiments) { ExperimentsView() }
            Tab("Journal", systemImage: "book.closed", value: AppTab.journal) { JournalView() }
            Tab("Insights", systemImage: "chart.xyaxis.line", value: AppTab.insights) { InsightsView() }
        }
        .toolbarVisibility(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $store.selectedTab) }
        .sheet(isPresented: $store.showProfile) { ProfileView() }
        .fullScreenCover(isPresented: $store.showSleepMode) { SleepModeView() }
    }
}
