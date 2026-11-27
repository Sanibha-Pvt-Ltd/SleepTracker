import SwiftUI

struct RelaxView: View {
    private var narrator: RelaxNarrator { RelaxNarrator.shared }
    private var store: RelaxStore { RelaxStore.shared }

    @State private var presented: RelaxItem?
    @State private var presentedMusic: RelaxMusicTrack?
    @State private var storyFilter: RelaxCategory?
    @State private var meditationFilter: RelaxCategory?

    private let storyCategories: [RelaxCategory] = [.nature, .fantasy, .journey, .cozy]
    private let meditationCategories: [RelaxCategory] = [.bodyScan, .mindCalm]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    featuredCard

                    if !store.recents.isEmpty {
                        shelf("Continue listening", items: store.recents)
                    }
                    if !store.favorites.isEmpty {
                        shelf("Your favorites", items: store.favorites)
                    }

                    RelaxMusicSection { presentedMusic = $0 }

                    breathingSection

                    listSection(title: "Bedtime stories", subtitle: "Slow, original tales that wind down toward sleep.",
                                categories: storyCategories, filter: $storyFilter, items: RelaxLibrary.stories)
                    listSection(title: "Sleep meditations", subtitle: "Guided body scans and quiet-mind practices.",
                                categories: meditationCategories, filter: $meditationFilter, items: RelaxLibrary.meditations)

                    Text("Narrated by natural-sounding voices that are bundled with the app, so every story and meditation works offline. Change the voice from the player.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textFaint)
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .navigationTitle("Relax")
            .nightScreen()
            .safeAreaInset(edge: .bottom) {
                if narrator.isActive, presented == nil { miniPlayer }
                if RelaxMusicPlayer.shared.isActive, presentedMusic == nil {
                    RelaxMusicMiniPlayer { presentedMusic = $0 }
                }
            }
            .sheet(item: $presented) { item in
                RelaxPlayerView(item: item)
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $presentedMusic) { track in
                RelaxMusicPlayerView(track: track)
                    .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: Featured

    private var featuredCard: some View {
        let item = RelaxLibrary.featured
        return Button { presented = item } label: {
            ZStack(alignment: .bottomLeading) {
                RelaxArtwork(item: item, iconSize: 64, cornerIcon: true)
                    .frame(height: 210)
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
                    .frame(height: 210)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TONIGHT'S PICK")
                            .font(.caption2.weight(.bold)).tracking(1.2)
                            .foregroundStyle(Palette.accentWarm)
                        Text(item.title)
                            .font(.system(.title2, design: .serif, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .multilineTextAlignment(.leading)
                        Text("\(item.kind == .story ? "Story" : "Meditation")  \u{2022}  \(item.minutes) min")
                            .font(.footnote).foregroundStyle(Palette.textMuted)
                    }
                    Spacer()
                    Image(systemName: "play.fill")
                        .font(.title3).foregroundStyle(Palette.night)
                        .frame(width: 52, height: 52)
                        .background(Palette.accent, in: Circle())
                }
                .padding(16)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("relax.featured")
    }

    // MARK: Shelves

    private func shelf(_ title: String, items: [RelaxItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(items) { item in
                        Button { presented = item } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                RelaxArtwork(item: item, iconSize: 44).frame(width: 150, height: 110)
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.text)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                                    .frame(width: 150, alignment: .leading)
                                Text("\(item.minutes) min").font(.caption).foregroundStyle(Palette.textFaint)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var breathingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Breathing", subtitle: "Paced breathing with a guide circle. No audio needed.")
            VStack(spacing: 10) {
                ForEach(RelaxBreathPattern.all) { p in
                    NavigationLink {
                        RelaxBreathingView(pattern: p)
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                LinearGradient(colors: p.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                                Image(systemName: p.symbol).font(.title3).foregroundStyle(.white.opacity(0.9))
                            }
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.title).font(.headline).foregroundStyle(Palette.text)
                                Text(p.subtitle).font(.footnote).foregroundStyle(Palette.textMuted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.textFaint)
                        }
                        .card(padding: 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Lists

    private func listSection(title: String, subtitle: String, categories: [RelaxCategory],
                             filter: Binding<RelaxCategory?>, items: [RelaxItem]) -> some View {
        let shown = items.filter { filter.wrappedValue == nil || $0.category == filter.wrappedValue }
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle(title, subtitle: subtitle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("All", selected: filter.wrappedValue == nil) { filter.wrappedValue = nil }
                    ForEach(categories) { c in
                        chip(c.rawValue, selected: filter.wrappedValue == c) { filter.wrappedValue = c }
                    }
                }
            }
            VStack(spacing: 10) {
                ForEach(shown) { item in row(item) }
            }
        }
    }

    private func row(_ item: RelaxItem) -> some View {
        Button { presented = item } label: {
            HStack(spacing: 14) {
                RelaxArtwork(item: item, cornerRadius: 14, iconSize: 24).frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.headline).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
                    Text("\(item.category.rawValue)  \u{2022}  \(item.minutes) min")
                        .font(.caption).foregroundStyle(Palette.textMuted)
                    Text(item.blurb).font(.caption).foregroundStyle(Palette.textFaint).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                if store.isFavorite(item) {
                    Image(systemName: "heart.fill").font(.footnote).foregroundStyle(Palette.warn)
                }
                Image(systemName: narrator.item?.id == item.id && narrator.isPlaying ? "waveform" : "play.circle.fill")
                    .font(.title2).foregroundStyle(Palette.accent)
            }
            .card(padding: 12)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(store.isFavorite(item) ? "Remove from favorites" : "Add to favorites",
                   systemImage: store.isFavorite(item) ? "heart.slash" : "heart") { store.toggleFavorite(item) }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(selected ? Palette.night : Palette.text)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(selected ? Palette.accent : Palette.card, in: Capsule())
        }
    }

    private func sectionTitle(_ title: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Palette.text)
            if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(Palette.textMuted) }
        }
    }

    // MARK: Mini player

    private var miniPlayer: some View {
        HStack(spacing: 12) {
            if let item = narrator.item {
                Button { presented = item } label: {
                    HStack(spacing: 12) {
                        RelaxArtwork(item: item, cornerRadius: 10, iconSize: 18).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                            Text(statusText).font(.caption).foregroundStyle(Palette.textMuted)
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                Button { narrator.togglePlayPause() } label: {
                    Image(systemName: narrator.hasFinished ? "arrow.counterclockwise" : (narrator.isPlaying ? "pause.fill" : "play.fill"))
                        .font(.title3).foregroundStyle(Palette.text).frame(width: 40, height: 40)
                }
                .accessibilityLabel(narrator.isPlaying ? "Pause" : "Play")
                Button { narrator.stop() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Palette.textMuted).frame(width: 32, height: 40)
                }
                .accessibilityLabel("Stop and close")
            }
        }
        .padding(10)
        .background(Palette.cardRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .bottom) {
            ProgressView(value: narrator.progress).tint(Palette.accent).padding(.horizontal, 18).offset(y: 4)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var statusText: String {
        if narrator.hasFinished { return "Finished" }
        if narrator.endedBySleepTimer { return "Stopped by sleep timer" }
        return narrator.isPlaying ? "Playing" : "Paused"
    }
}
