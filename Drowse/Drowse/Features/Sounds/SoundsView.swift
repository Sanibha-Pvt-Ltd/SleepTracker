import SwiftUI

private enum SoundsFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case noise = "Noise"
    case nature = "Nature"
    case ambient = "Ambient"
    case music = "Music"
    case sleep = "Sleep"
    case meditation = "Meditation"

    var id: String { rawValue }

    var category: SoundCategory? {
        switch self {
        case .all: nil
        case .noise: .noise
        case .nature: .nature
        case .ambient: .ambient
        case .music: .music
        case .sleep: .sleep
        case .meditation: .meditation
        }
    }

    var symbol: String { category?.symbol ?? "square.grid.2x2.fill" }
}

struct SoundsView: View {
    private let engine = SoundEngine.shared
    private let library = SoundMixLibrary.shared

    @State private var filter: SoundsFilter = .all
    @State private var showMixer = false
    @State private var showTimer = false
    @State private var showLimitAlert = false
    @State private var showSaveAlert = false
    @State private var renameTarget: SoundMix?
    @State private var renameText = ""
    @State private var tapCount = 0

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    chips
                    mixesSection
                    ForEach(visibleCategories) { category in
                        soundSection(category)
                    }
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 6)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .nightScreen()
            .navigationTitle("Sounds")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showTimer = true } label: {
                        Image(systemName: engine.isTimerActive ? "timer.circle.fill" : "timer")
                            .foregroundStyle(engine.isTimerActive ? Palette.accentWarm : Palette.accent)
                    }
                    .accessibilityLabel("Sleep timer")
                    .disabled(engine.layers.isEmpty)

                    Button { showMixer = true } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Mixer")
                    .disabled(engine.layers.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !engine.layers.isEmpty {
                    SoundMiniPlayer(openMixer: { showMixer = true }, openTimer: { showTimer = true })
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: engine.layers.isEmpty)
        }
        .sheet(isPresented: $showMixer) { SoundMixerSheet() }
        .sheet(isPresented: $showTimer) { SoundTimerSheet() }
        .soundSaveMixAlert(isPresented: $showSaveAlert)
        .alert("Mix is full", isPresented: $showLimitAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("You can layer up to \(SoundEngine.maxLayers) sounds. Remove one to add another.")
        }
        .alert("Rename Mix", isPresented: Binding(get: { renameTarget != nil },
                                                  set: { if !$0 { renameTarget = nil } })) {
            TextField("Mix name", text: $renameText)
            Button("Save") {
                if let mix = renameTarget {
                    let old = mix.name
                    library.rename(mix, to: renameText)
                    if let updated = library.saved.first(where: { $0.id == mix.id }) {
                        engine.renameActiveMix(from: old, to: updated.name)
                    }
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
        .sensoryFeedback(.selection, trigger: tapCount)
        .tint(Palette.accent)
    }

    // MARK: Sections

    private var visibleCategories: [SoundCategory] {
        if let category = filter.category { return [category] }
        return SoundCategory.allCases
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(SoundsFilter.allCases) { item in
                    SoundChip(title: item.rawValue, symbol: item.symbol, isSelected: filter == item) {
                        withAnimation(.snappy) { filter = item }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private var mixesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Featured Mixes")
            mixRow(SoundMix.builtIn)

            HStack {
                sectionHeader("My Mixes")
                Spacer()
                if !engine.layers.isEmpty {
                    Button { showSaveAlert = true } label: {
                        Label("Save current", systemImage: "plus")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Palette.card, in: Capsule())
                    }
                    .foregroundStyle(Palette.accent)
                }
            }
            .padding(.top, 8)

            if library.saved.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.title2)
                        .foregroundStyle(Palette.accent)
                    Text("Layer a few sounds, then save your blend here to bring it back with one tap.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            } else {
                mixRow(library.saved, editable: true)
            }
        }
    }

    private func mixRow(_ mixes: [SoundMix], editable: Bool = false) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(mixes) { mix in
                    SoundMixCard(mix: mix, isActive: engine.activeMixName == mix.name && engine.layers == mix.layers) {
                        tapCount += 1
                        withAnimation(.snappy) { engine.apply(mix) }
                    }
                    .contextMenu {
                        if editable {
                            Button {
                                renameText = mix.name
                                renameTarget = mix
                            } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) {
                                withAnimation { library.delete(mix) }
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func soundSection(_ category: SoundCategory) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(category.rawValue)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(SoundKind.allCases.filter { $0.category == category }) { kind in
                    SoundTile(kind: kind, isActive: engine.contains(kind), isPlaying: engine.isPlaying) {
                        tapCount += 1
                        var added = true
                        withAnimation(.snappy) { added = engine.toggle(kind) }
                        if !added { showLimitAlert = true }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.bold))
            .foregroundStyle(Palette.text)
    }
}
