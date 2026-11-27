import SwiftUI

enum RelaxKind: String, Codable, CaseIterable, Identifiable {
    case story = "Bedtime Stories"
    case meditation = "Sleep Meditations"
    case breathing = "Breathing"
    var id: String { rawValue }
}

enum RelaxCategory: String, CaseIterable, Identifiable {
    case nature = "Nature"
    case fantasy = "Fantasy"
    case journey = "Journeys"
    case cozy = "Cozy"
    case bodyScan = "Body Scan"
    case mindCalm = "Quiet Mind"
    var id: String { rawValue }
}

/// A narrated piece of content (story or guided meditation). Fully original text, bundled in code.
struct RelaxItem: Identifiable, Hashable {
    let id: String
    let title: String
    let blurb: String
    let kind: RelaxKind
    let category: RelaxCategory
    let symbol: String          // SF Symbol name
    let hue: Double             // 0...1, used to tint the artwork
    let paragraphs: [String]

    /// Silence inserted after each paragraph (seconds).
    var pauseAfterParagraph: TimeInterval { kind == .meditation ? 4.0 : 1.6 }

    var wordCount: Int {
        paragraphs.reduce(0) { $0 + $1.split(whereSeparator: \.isWhitespace).count }
    }

    /// Narration length in minutes from the bundled audio for the selected voice.
    var minutes: Int { RelaxNarrator.shared.audioMinutes(for: self) }

    /// Word-count estimate used only if the bundled audio manifest is missing this item.
    var estimatedMinutes: Int {
        let speakingSeconds = Double(wordCount) / 2.0 // ~120 wpm at slow rate
        let pauses = Double(paragraphs.count) * pauseAfterParagraph
        return max(1, Int(((speakingSeconds + pauses) / 60).rounded()))
    }

    var colors: [Color] {
        [Color(hue: hue, saturation: 0.55, brightness: 0.55),
         Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.28)]
    }

    static func == (l: RelaxItem, r: RelaxItem) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Library of all narrated content.
enum RelaxLibrary {
    static let stories: [RelaxItem] = RelaxStoriesA.all + RelaxStoriesB.all
    static let meditations: [RelaxItem] = RelaxMeditations.all
    static let all: [RelaxItem] = stories + meditations
    static func item(id: String) -> RelaxItem? { all.first { $0.id == id } }
    static var featured: RelaxItem { all[Calendar.current.component(.day, from: .now) % all.count] }
}
