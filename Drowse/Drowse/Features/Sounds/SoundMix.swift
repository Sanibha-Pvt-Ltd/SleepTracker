import Foundation
import Observation

/// A named combination of up to `SoundEngine.maxLayers` layers.
nonisolated struct SoundMix: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var layers: [SoundLayer]
    /// SF Symbol for built-in presets; user mixes derive an icon from their first layer.
    var symbol: String?
    var isBuiltIn: Bool = false

    var iconName: String {
        symbol ?? layers.first?.kind?.symbol ?? "waveform"
    }

    var subtitle: String {
        layers.count == 1 ? "1 sound" : "\(layers.count) sounds"
    }

    static let builtIn: [SoundMix] = [
        preset("rain-and-pads", "Rain & Soft Pads", "cloud.rain.fill", [(.rain, 0.5), (.calmPads, 0.25)]),
        preset("ocean-calm", "Ocean Calm", "water.waves", [(.ocean, 0.5), (.deepRelaxation, 0.3)]),
        preset("forest-hush", "Forest Hush", "tree.fill", [(.stream, 0.35), (.crickets, 0.2), (.deepSpace, 0.25)]),
        preset("night-rain-piano", "Night Rain & Piano", "pianokeys.inverse", [(.rain, 0.4), (.quietPiano, 0.3)]),
        preset("wind-and-bowls", "Soft Wind & Bowls", "wind", [(.wind, 0.25), (.singingBowls, 0.3), (.calmPads, 0.2)]),
        preset("rainy-cabin", "Rainy Cabin", "house.fill", [(.rain, 0.55), (.fireplace, 0.3), (.thunder, 0.12)]),
        preset("deep-ocean-night", "Deep Ocean Night", "moon.haze.fill", [(.ocean, 0.6), (.drone, 0.2), (.chimes, 0.08)]),
        preset("forest-night", "Forest Night", "tree.fill", [(.crickets, 0.3), (.stream, 0.4), (.wind, 0.12)]),
        preset("night-train", "Night Train", "tram.fill", [(.train, 0.6), (.rain, 0.2), (.hum, 0.1)]),
        preset("cozy-storm", "Cozy Storm", "cloud.bolt.rain.fill", [(.heavyRain, 0.55), (.thunder, 0.2), (.wind, 0.15)]),
        preset("drifting-dreams", "Drifting Dreams", "sparkles", [(.drone, 0.4), (.chimes, 0.15), (.brown, 0.15)]),
        preset("quiet-mind", "Quiet Mind", "brain.head.profile", [(.calmPads, 0.5), (.softPiano, 0.35), (.rain, 0.25)]),
        preset("bowl-meditation", "Bowl Meditation", "circle.circle.fill", [(.singingBowls, 0.5), (.deepSpace, 0.4), (.pink, 0.1)]),
        preset("lullaby", "Lullaby", "moon.zzz.fill", [(.musicBox, 0.4), (.calmPads, 0.35), (.brown, 0.12)]),
        preset("deep-calm", "Deep Calm", "sparkles", [(.deepRelaxation, 0.6), (.rain, 0.2)]),
        preset("sleep-drift", "Sleep Drift", "bed.double.fill", [(.sleepPad, 0.55), (.brown, 0.1)]),
        preset("deep-sleep-rain", "Deep Sleep Rain", "moon.zzz.fill", [(.deltaDrift, 0.5), (.rain, 0.3)]),
        preset("still-evening", "Still Evening", "pianokeys.inverse", [(.quietPiano, 0.55), (.fireplace, 0.2)]),
        preset("bowl-breath", "Bowl & Breath", "circle.circle.fill", [(.medStrikes, 0.55), (.medHimalayan, 0.3)]),
        preset("gong-stillness", "Gong Stillness", "figure.mind.and.body", [(.medGong, 0.5), (.medBowl, 0.25)]),
    ]

    private static func preset(_ id: String, _ name: String, _ symbol: String,
                               _ layers: [(SoundKind, Float)]) -> SoundMix {
        SoundMix(id: "preset.\(id)", name: name,
                 layers: layers.map { SoundLayer(soundID: $0.0.rawValue, volume: $0.1) },
                 symbol: symbol, isBuiltIn: true)
    }
}

/// Persists the user's saved mixes as JSON in Application Support.
@Observable
final class SoundMixLibrary {
    static let shared = SoundMixLibrary()

    private(set) var saved: [SoundMix] = []

    @ObservationIgnored private let fileURL: URL

    private init() {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("mixes.json")
        if let data = try? Data(contentsOf: fileURL),
           let mixes = try? JSONDecoder().decode([SoundMix].self, from: data) {
            saved = mixes
        }
    }

    @discardableResult
    func save(name: String, layers: [SoundLayer]) -> SoundMix {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let mix = SoundMix(id: UUID().uuidString,
                           name: trimmed.isEmpty ? "My Mix \(saved.count + 1)" : trimmed,
                           layers: layers)
        saved.insert(mix, at: 0)
        persist()
        return mix
    }

    func rename(_ mix: SoundMix, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = saved.firstIndex(where: { $0.id == mix.id }) else { return }
        saved[index].name = trimmed
        persist()
    }

    func delete(_ mix: SoundMix) {
        saved.removeAll { $0.id == mix.id }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
