import Foundation

/// Grouping used by the category chips and section headers.
nonisolated enum SoundCategory: String, CaseIterable, Identifiable, Codable {
    case noise = "Noise"
    case nature = "Nature"
    case ambient = "Ambient"
    case music = "Music"
    case sleep = "Sleep"
    case meditation = "Meditation"

    var id: String { rawValue }
}

/// Every procedurally synthesized sound. The raw value is the stable persisted identifier.
nonisolated enum SoundKind: String, CaseIterable, Identifiable, Codable {
    case white, pink, brown
    case rain, heavyRain, ocean, wind, crickets, thunder, stream, forest
    case fan, hum, train, fireplace, drone, chimes
    case calmPads, singingBowls, softPiano, musicBox, deepSpace
    case deepRelaxation, etherealRelaxation, peaceOfMind, quietPiano
    case sleepPad, deltaDrift
    case medBowl, medStrikes, medGong, medHimalayan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .white: "White Noise"
        case .pink: "Pink Noise"
        case .brown: "Brown Noise"
        case .rain: "Gentle Rain"
        case .heavyRain: "Heavy Rain"
        case .ocean: "Ocean Waves"
        case .wind: "Night Wind"
        case .crickets: "Forest Crickets"
        case .thunder: "Distant Thunder"
        case .stream: "Babbling Stream"
        case .forest: "Forest Ambience"
        case .fan: "Box Fan"
        case .hum: "Room Hum"
        case .train: "Night Train"
        case .fireplace: "Fireplace"
        case .drone: "Theta Drone"
        case .chimes: "Soft Chimes"
        case .calmPads: "Calm Pads"
        case .singingBowls: "Singing Bowls"
        case .softPiano: "Soft Piano"
        case .musicBox: "Music Box"
        case .deepSpace: "Deep Space"
        case .deepRelaxation: "Deep Relaxation"
        case .etherealRelaxation: "Ethereal Relaxation"
        case .sleepPad: "Sleep Pad"
        case .deltaDrift: "Delta Drift"
        case .medBowl: "Singing Bowl"
        case .medStrikes: "Bowl Strikes"
        case .medGong: "Gong Bath"
        case .medHimalayan: "Himalayan Atmosphere"
        case .peaceOfMind: "Peace of Mind"
        case .quietPiano: "Quiet Piano"
        }
    }

    var category: SoundCategory {
        switch self {
        case .white, .pink, .brown: .noise
        case .rain, .heavyRain, .ocean, .wind, .crickets, .thunder, .stream, .forest: .nature
        case .fan, .hum, .train, .fireplace, .drone, .chimes: .ambient
        case .calmPads, .singingBowls, .softPiano, .musicBox, .deepSpace,
             .peaceOfMind, .quietPiano: .music
        case .deepRelaxation, .etherealRelaxation, .sleepPad, .deltaDrift: .sleep
        case .medBowl, .medStrikes, .medGong, .medHimalayan: .meditation
        }
    }

    /// SF Symbol shown on tiles and in the mixer.
    var symbol: String {
        switch self {
        case .white: "waveform"
        case .pink: "waveform.path"
        case .brown: "waveform.path.ecg"
        case .rain: "cloud.rain.fill"
        case .heavyRain: "cloud.heavyrain.fill"
        case .ocean: "water.waves"
        case .wind: "wind"
        case .crickets: "moon.stars.fill"
        case .thunder: "cloud.bolt.fill"
        case .stream: "drop.fill"
        case .forest: "tree.fill"
        case .fan: "fan.fill"
        case .hum: "speaker.wave.2.fill"
        case .train: "tram.fill"
        case .fireplace: "flame.fill"
        case .drone: "headphones"
        case .chimes: "bell.fill"
        case .calmPads: "music.quarternote.3"
        case .singingBowls: "circle.circle.fill"
        case .softPiano: "pianokeys"
        case .musicBox: "music.note"
        case .deepSpace: "moon.stars"
        case .deepRelaxation, .etherealRelaxation: "sparkles"
        case .sleepPad: "bed.double.fill"
        case .deltaDrift: "moon.zzz.fill"
        case .medBowl: "circle.circle.fill"
        case .medStrikes: "bell.fill"
        case .medGong: "dot.radiowaves.left.and.right"
        case .medHimalayan: "mountain.2.fill"
        case .peaceOfMind: "heart.fill"
        case .quietPiano: "pianokeys.inverse"
        }
    }

    /// One-line description (used for accessibility hints).
    var blurb: String {
        switch self {
        case .white: "Even, bright static that masks everything"
        case .pink: "Softer, balanced hiss like steady rainfall"
        case .brown: "Deep, warm rumble"
        case .rain: "Light rain on leaves with soft drops"
        case .heavyRain: "Dense downpour with a roof rumble"
        case .ocean: "Slow waves rolling onto the shore"
        case .wind: "Gusts drifting through the trees"
        case .crickets: "Crickets chirping on a warm night"
        case .thunder: "Low storm rumbles far away"
        case .stream: "Water running over stones, recorded outdoors"
        case .forest: "Quiet woodland air with distant birds, recorded outdoors"
        case .fan: "Smooth airflow with a gentle whir"
        case .hum: "Low electrical room tone"
        case .train: "Steady rails with rhythmic clacks"
        case .fireplace: "Warm embers and crackling logs"
        case .drone: "4 Hz binaural pad, best with headphones"
        case .chimes: "Pentatonic bells with a soft echo"
        case .calmPads: "Slow, warm chords that drift and melt into each other"
        case .singingBowls: "Resonant bowl strikes with long, shimmering tails"
        case .softPiano: "Sparse, gentle piano notes in a quiet key"
        case .musicBox: "A slow lullaby on a tiny music box"
        case .deepSpace: "Vast, low harmonies with a faint shimmer"
        case .deepRelaxation: "Soft, slow ambient pads for deep rest, by Kevin MacLeod"
        case .etherealRelaxation: "Floating, airy ambient soundscape, by Kevin MacLeod"
        case .sleepPad: "Very slow, low, warm chords with no melody, made for falling asleep"
        case .deltaDrift: "Deep, quiet drones that barely change, made for falling asleep"
        case .medBowl: "A real singing bowl, recorded, with its long steady tone"
        case .medStrikes: "Real bowl strikes in a quiet room, spaced for slow breathing"
        case .medGong: "Real gong strikes with long, slowly fading tails"
        case .medHimalayan: "Calm, spacious recorded atmosphere by Kevin MacLeod"
        case .peaceOfMind: "Long, soft ambient soundscape by Kevin MacLeod"
        case .quietPiano: "Slow, low piano for winding down, by Kevin MacLeod"
        }
    }
}

/// One sound in the active mix with its own volume (0...1).
nonisolated struct SoundLayer: Codable, Identifiable, Hashable {
    var soundID: String
    var volume: Float

    var id: String { soundID }
    var kind: SoundKind? { SoundKind(rawValue: soundID) }
}
