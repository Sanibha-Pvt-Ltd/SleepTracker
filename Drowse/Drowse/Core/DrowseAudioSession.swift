import AVFoundation

/// Configures and activates the shared audio session on a background queue. `setActive(true)` can block for
/// a noticeable time, so it must not run on the main thread (iOS logs an unresponsiveness warning).
nonisolated enum DrowseAudioSession {
    private static let queue = DispatchQueue(label: "drowse.audio-session", qos: .userInitiated)

    /// Same configuration for every feature: mixes with other audio, speaker by default, never `.measurement`.
    /// `completion` always runs on the main thread, whether or not activation succeeded; a real failure shows up
    /// when the caller starts its player or engine.
    static func activate(completion: @escaping @MainActor @Sendable () -> Void) {
        queue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playAndRecord, mode: .default,
                                     options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try? session.setActive(true)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion() } }
        }
    }
}
