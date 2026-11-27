#if DEBUG
import Foundation

/// DEBUG evaluation recording only: the raw accelerometer (about 10 Hz) of a night as CSV, next to the evaluation audio
/// (`Documents/EvaluationRecordings/<night-id>/accel.csv`, columns `unix_time,x_g,y_g,z_g`). Its purpose is to check
/// offline, on a real bed, whether breathing is visible in the phone's motion independent of fan or air-conditioner
/// noise. About 11 MB per 8 hours. Lines are appended and flushed once a minute, so a termination loses at most a minute.
nonisolated final class AccelRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.drowse.sleep.accelcsv", qos: .utility)
    private let handle: FileHandle?
    private var buffer = ""
    private var lines = 0

    init(nightID: UUID) {
        let dir = EvaluationRecorder.directory(for: nightID)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("accel.csv")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: Data("unix_time,x_g,y_g,z_g\n".utf8))
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    func add(time: TimeInterval, x: Double, y: Double, z: Double) {
        queue.async { [self] in
            buffer += String(format: "%.3f,%.5f,%.5f,%.5f\n", time, x, y, z)
            lines += 1
            if lines >= 600 { flushLocked() }
        }
    }

    func finish() { queue.sync { flushLocked(); try? handle?.close() } }

    private func flushLocked() {
        guard !buffer.isEmpty else { return }
        try? handle?.write(contentsOf: Data(buffer.utf8))
        buffer = ""; lines = 0
    }
}
#endif
