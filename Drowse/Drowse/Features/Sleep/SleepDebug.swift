#if DEBUG
import Foundation

/// DEBUG-only launch arguments for UI verification (compiled out of release builds):
///   `-fakeSession 1`  seeds a week of synthetic nights (in memory only) and opens last night's report.
///   `-fakeSession 3`  seeds the same nights but stays on the Sleep tab root.
///   `-fakeSession 2`  starts a bedtime-only session and opens the Sleep-mode screen.
///   `-fakeSession 4`  starts a real microphone session and opens the Sleep-mode screen.
///   `-debugAutoStopSeconds N` (with 4) stops and saves after N s and writes the observation report to
///   Documents/DebugReports/<night id>.txt.  `-debugMinimumMinutes N` lets such short sessions be saved.
enum SleepDebug {
    static var fakeSession: Int { UserDefaults.standard.integer(forKey: "fakeSession") }
    static var autoStopSeconds: Int { UserDefaults.standard.integer(forKey: "debugAutoStopSeconds") }

    static func writeReport(_ night: SleepNight) {
        let dir = URL.documentsDirectory.appendingPathComponent("DebugReports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? SleepObservationReport.text(for: night).write(to: dir.appendingPathComponent("\(night.id.uuidString).txt"),
                                                           atomically: true, encoding: .utf8)
    }

    /// Deterministic generator so screenshots are reproducible.
    private struct LCG {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(1 << 31)
        }
    }

    static func seedNights() -> [SleepNight] {
        var cal = Calendar.current
        cal.timeZone = .current
        let today = cal.startOfDay(for: Date())
        return (0..<7).map { daysAgo in
            makeNight(daysAgo: daysAgo, today: today, snoreHeavy: daysAgo % 3 == 0)
        }
    }

    private static func makeNight(daysAgo: Int, today: Date, snoreHeavy: Bool) -> SleepNight {
        var rng = LCG(state: UInt64(1000 + daysAgo * 77))
        let cal = Calendar.current
        let wake = cal.date(byAdding: .minute, value: 6 * 60 + 40 + Int(rng.next() * 40), to: cal.date(byAdding: .day, value: -daysAgo, to: today)!)!
        let total = 400 + Int(rng.next() * 80)
        let start = wake.addingTimeInterval(-Double(total) * 60)
        let latency = 8 + Int(rng.next() * 22)

        // Two snoring blocks in the middle of the night.
        let blocks: [(Int, Int)] = snoreHeavy ? [(130, 190), (290, 335)] : [(160, 175)]

        var bins: [SleepMinute] = []
        for m in 0..<total {
            let cycle = Double((m - latency) % 90) / 90                  // 0...1 through each 90-minute cycle
            let deepish = m > latency && (cycle < 0.45 && m < 300)       // deep early in the night
            let awakeSpell = m < latency || (m % 137 > 133 && m > 100) || m > total - 8
            var s = SleepMinute()
            let noise = rng.next()
            s.level = Float(0.28 + noise * 0.05)
            if awakeSpell {
                s.movement = 2 + Int(rng.next() * 2)
                s.level += 0.18
                s.speech = m > total - 8 ? 0.3 : 0
            } else if deepish {
                s.movement = rng.next() < 0.03 ? 1 : 0
            } else {
                s.movement = rng.next() < 0.3 ? 1 : 0
                s.level += Float(rng.next() * 0.04)
            }
            if blocks.contains(where: { m >= $0.0 && m < $0.1 }) {
                s.snore = Float(0.25 + rng.next() * 0.6)
                s.level += 0.12 * s.snore
                s.movement = 0
            }
            if rng.next() < 0.004 { s.disturbances = 1 }
            s.peak = min(1, s.level + Float(rng.next() * 0.15))
            // Synthetic breath measurements (screenshots/UI checks only): very regular in the "deepish" part of each
            // cycle, variable late in later cycles, moderately regular otherwise, and undetectable for a few minutes.
            s.audioSeconds = 60; s.clippedFraction = 0
            let lateCycle = m > 200 && cycle > 0.75
            if awakeSpell || rng.next() < 0.06 {
                s.breathEventStatus = BreathEventDetector.Status.lowContrast.rawValue
                s.breathingStatus = BreathingDetector.Status.notPeriodic.rawValue
            } else {
                let cv: Float = deepish ? 0.03 + Float(rng.next()) * 0.03 : (lateCycle ? 0.24 + Float(rng.next()) * 0.1 : 0.10 + Float(rng.next()) * 0.06)
                s.breathEventStatus = BreathEventDetector.Status.detected.rawValue
                s.breathIntervalMean = 4 + Float(rng.next()) * 0.6
                s.breathCount = Int(60 / s.breathIntervalMean!)
                s.breathIntervalCV = cv; s.breathCoverage = 0.9; s.breathContrast = 9
                s.breathingStatus = (deepish ? BreathingDetector.Status.detected : .notPeriodic).rawValue
                if deepish { s.breathingPeriodicity = 0.8; s.breathingRate = 60 / s.breathIntervalMean! }
                if !deepish && !lateCycle { s.movement = 0 }
            }
            bins.append(s)
        }

        let id = UUID(uuidString: String(format: "D0D0D0D0-0000-4000-8000-%012ld", daysAgo)) ?? UUID()
        var clips: [SleepClip] = []
        if daysAgo == 0 {
            let dir = SleepStore.clipsDirectory(for: id)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (i, minute) in [140, 165, 300, 322].enumerated() {
                let name = "snore-\(i + 1).wav"
                writeWav(to: dir.appendingPathComponent(name), seconds: 6)
                clips.append(SleepClip(date: start.addingTimeInterval(Double(minute) * 60), duration: 6, file: name, confidence: 0.7 + Float(i) * 0.05))
            }
        }
        var night = SleepAnalyzer.makeNight(id: id, start: start, end: wake, bins: bins, clips: clips, hasAudio: true)
        night.savedToHealth = daysAgo == 0
        return night
    }

    /// A rhythmic low-frequency rumble so playback of the fake clips is audible.
    private static func writeWav(to url: URL, seconds: Int) {
        let rate = 16_000
        let count = rate * seconds
        var pcm = Data(capacity: count * 2)
        for i in 0..<count {
            let t = Double(i) / Double(rate)
            let breath = max(0, sin(2 * .pi * t / 3.0))                // one snore every 3 s
            let tone = sin(2 * .pi * 95 * t) + 0.5 * sin(2 * .pi * 190 * t + 1)
            let v = Int16(max(-1, min(1, 0.4 * breath * breath * tone)) * 30_000)
            withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var header = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        header.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm.count)); header.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        header.append("data".data(using: .ascii)!); u32(UInt32(pcm.count))
        try? (header + pcm).write(to: url)
    }
}
#endif
