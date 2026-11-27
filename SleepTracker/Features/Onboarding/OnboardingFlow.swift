import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome, concern, source, baseline, suggestion, plan, premium

    /// Back is offered between the first and last steps. Once a plan or baseline collection has started
    /// (premium step) going back would suggest it can be undone here, so it isn't offered.
    var allowsBack: Bool { self != .welcome && self != .premium }
}

/// First-run flow: welcome → frustration → data source → baseline → suggestion → plan → free/premium.
struct OnboardingFlow: View {
    @Environment(AppStore.self) private var store
    #if DEBUG
    // Dev aid: `-onboardingStep 3` opens a given step (0 = welcome).
    @State private var step = OnboardingStep(rawValue: UserDefaults.standard.integer(forKey: "onboardingStep")) ?? .welcome
    #else
    @State private var step: OnboardingStep = .welcome
    #endif
    @State private var chosenKind: ExperimentKind?
    @State private var target = ExperimentKind.caffeine.defaultTarget
    @State private var recordedBaseline = false

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: step) { go(OnboardingStep(rawValue: step.rawValue - 1) ?? .welcome) }
            ScreenScroll {
                content
            }
            .id(step)
            .transition(.opacity)
        }
        .background(ScreenBackground().ignoresSafeArea())
        .calmAnimation(step)
    }

    /// The kind shown in the suggestion and plan steps: the user's pick, otherwise the top recommendation.
    private var kind: ExperimentKind {
        chosenKind ?? store.recommendations.top?.kind ?? Recommender.libraryOrder[0]
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            OnboardingWelcomeStep { go(.concern) }
        case .concern:
            OnboardingConcernStep { go(.source) }
        case .source:
            OnboardingSourceStep { go(.baseline) }
        case .baseline:
            OnboardingBaselineStep { go(.suggestion) }
                .onAppear {
                    guard !recordedBaseline else { return }
                    recordedBaseline = true
                    store.recordBaselineAvailability()
                }
        case .suggestion:
            OnboardingSuggestionStep(kind: kind) { picked in
                guard picked != chosenKind else { return }
                chosenKind = picked
                target = picked.defaultTarget
            } onContinue: {
                if chosenKind == nil {
                    chosenKind = kind
                    target = kind.defaultTarget
                }
                store.selectExperiment(kind)
                go(.plan)
            }
        case .plan:
            OnboardingPlanStep(kind: kind, target: $target) { go(.premium) }
        case .premium:
            OnboardingPremiumStep()
        }
    }

    private func go(_ next: OnboardingStep) {
        // A changed frustration re-ranks the suggestions, so a previous pick no longer applies.
        if next == .concern { chosenKind = nil }
        step = next
    }
}

// MARK: - Header

private struct OnboardingHeader: View {
    let step: OnboardingStep
    let back: () -> Void

    private var total: Int { OnboardingStep.allCases.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if step.allowsBack {
                    Button(action: back) {
                        Label("Back", systemImage: "chevron.left").font(.subheadline)
                    }
                    .buttonStyle(LinkButtonStyle())
                } else {
                    Color.clear.frame(width: 1, height: 44).accessibilityHidden(true)
                }
                Spacer(minLength: 12)
                Text("Step \(step.rawValue + 1) of \(total)")
                    .font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
            }
            HStack(spacing: 4) {
                ForEach(OnboardingStep.allCases, id: \.self) { s in
                    Capsule()
                        .fill(s.rawValue <= step.rawValue ? Palette.sage : Palette.cream.opacity(0.14))
                        .frame(height: 2)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Shared pieces

struct OnboardingTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.serif(.title))
            .foregroundStyle(Palette.cream)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct OnboardingBody: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(Palette.creamMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct OnboardingBullet: View {
    let text: String
    var symbol = "checkmark"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("·").foregroundStyle(Palette.creamFaint).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(Palette.creamMuted)
    }
}

// MARK: - 1 Welcome

private struct OnboardingWelcomeStep: View {
    @Environment(AppStore.self) private var store
    let onStart: () -> Void
    @State private var confirmDemo = false

    private let loop: [(String, String)] = [
        ("", "See your baseline"),
        ("", "Choose one small change"),
        ("", "Observe seven nights"),
        ("", "Compare with your baseline"),
        ("", "Decide what to try next"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                Eyebrow("Tonight · Sleep Detective")
                Text("Better sleep starts tonight.")
                    .font(.display)
                    .foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.top, 24)
            OnboardingBody("Try one small habit change for seven nights, then compare what you recorded with your own baseline and decide what to try next.")

            VStack(alignment: .leading, spacing: 0) {
                HairlineDivider()
                ForEach(Array(loop.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text("\(i + 1)")
                            .font(.footnote).monospacedDigit()
                            .foregroundStyle(Palette.sage)
                            .frame(width: 16, alignment: .leading)
                        Text(item.1)
                            .font(.body)
                            .foregroundStyle(Palette.cream)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 14)
                    .accessibilityElement(children: .combine)
                    HairlineDivider()
                }
            }
            Label("Not a medical device. All numbers are estimates.", systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 4) {
                Button("Get started", action: onStart).buttonStyle(PrimaryButtonStyle())
                Button("Explore a demo instead") {
                    if hasOwnRecords { confirmDemo = true } else { store.loadScenario(.inProgress) }
                }
                .buttonStyle(LinkButtonStyle())
                .frame(maxWidth: .infinity)
                Text("The demo uses made-up nights, clearly labelled as demo data.")
                    .font(.caption).foregroundStyle(Palette.creamMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog("Replace your records with demo data?", isPresented: $confirmDemo, titleVisibility: .visible) {
            Button("Replace with demo data", role: .destructive) { store.loadScenario(.inProgress) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The demo replaces the nights and experiments stored on this iPhone.")
        }
    }

    /// Replaying onboarding with real records: loading the demo would replace them, so ask first.
    private var hasOwnRecords: Bool {
        store.data.nights.contains { $0.source != .sample } || (!store.data.experiments.isEmpty && !store.isDemo)
    }
}

// MARK: - 2 Concern

private struct OnboardingConcernStep: View {
    @Environment(AppStore.self) private var store
    let onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OnboardingTitle("What frustrates you most about your sleep?")
            OnboardingBody("Pick one. It only changes the order of the suggestions later.")
            ForEach(Concern.allCases) { c in
                let selected = store.data.concern == c
                Button { store.setConcern(c) } label: {
                    HStack(spacing: 12) {
                        Text(c.label)
                            .font(.body)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Palette.sage : Palette.creamFaint)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 8)
                }
                .buttonStyle(ChoiceStyle(selected: selected))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            .calmAnimation(store.data.concern)
            Button("Continue", action: onContinue)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(store.data.concern == nil)
                .padding(.top, 4)
            Button("Skip this question") {
                store.setConcern(nil)
                onContinue()
            }
            .buttonStyle(LinkButtonStyle())
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - 3 Data source

private struct OnboardingSourceStep: View {
    @Environment(AppStore.self) private var store
    let onContinue: () -> Void
    @State private var connecting = false

    private var busy: Bool { connecting || store.isSyncingHealth }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OnboardingTitle("Where should your nights come from?")
            Text("All three are on the free plan. Nothing to buy before you see your own data.")
                .font(.subheadline)
                .foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)

            healthCard
            HairlineDivider()
            microphoneCard
            HairlineDivider()
            manualCard
            Text("You can add manual nights alongside Apple Health at any time.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var healthCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SourceHeading(symbol: "heart.text.square", title: "Apple Health", subtitle: "Read-only. Tonight never writes to Health.")
            VStack(alignment: .leading, spacing: 8) {
                OnboardingBullet(text: "Time in bed")
                OnboardingBullet(text: "Time asleep")
                OnboardingBullet(text: "Awakenings and sleep stages, only if a watch or sleep app recorded them")
            }
            if !store.healthAvailable {
                Label("Apple Health isn't available on this device. You can log nights manually instead.", systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
            } else if store.healthConnected {
                Label("Connected to Apple Health", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.sage)
            }
            if busy {
                HStack(spacing: 10) {
                    ProgressView().tint(Palette.cream)
                    Text("Reading sleep from Apple Health…").font(.footnote).foregroundStyle(Palette.creamMuted)
                }
                .accessibilityElement(children: .combine)
            }
            if let notice = store.healthNotice, !busy {
                Text(notice).font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = store.healthError, !busy {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if store.healthConnected && !busy {
                Button("Continue", action: onContinue).buttonStyle(PrimaryButtonStyle())
            } else {
                Button(busy ? "Connecting…" : "Connect Apple Health") { connect() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || !store.healthAvailable)
            }
        }
        .card(raised: true)
        .calmAnimation(store.healthConnected)
    }

    private var microphoneCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SourceHeading(symbol: "waveform", title: "Your iPhone's microphone", subtitle: "No watch needed. No audio is saved.")
            VStack(alignment: .leading, spacing: 8) {
                OnboardingBullet(text: "Estimated time asleep, from quiet and busy stretches of sound")
                OnboardingBullet(text: "Estimated awake periods")
                OnboardingBullet(text: "A per-minute sound chart. No sleep stages")
            }
            Text("A rough estimate with untested thresholds. The microphone permission is asked only when you first start tracking.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Track with my iPhone") {
                store.chooseMicrophonePath()
                onContinue()
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(busy)
        }
        .padding(.vertical, 4)
    }

    private var manualCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SourceHeading(symbol: "pencil.line", title: "Manual diary", subtitle: "A quick entry each morning.")
            VStack(alignment: .leading, spacing: 8) {
                OnboardingBullet(text: "Bedtime and wake time")
                OnboardingBullet(text: "Your own estimate of time asleep and time awake")
                OnboardingBullet(text: "How rested you feel")
                OnboardingBullet(text: "Short notes")
            }
            Button("Log nights manually") {
                store.chooseManualPath()
                onContinue()
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(busy)
        }
        .padding(.vertical, 4)
    }

    private func connect() {
        connecting = true
        Task {
            await store.connectHealth()
            connecting = false
        }
    }
}

private struct SourceHeading: View {
    let symbol: String
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.serif(.title3)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
