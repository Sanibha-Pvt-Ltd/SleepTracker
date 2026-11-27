import CoreMotion
import Foundation

/// Samples the accelerometer at 10 Hz during a night and summarises it per minute as the share of samples in which
/// the phone's acceleration changed noticeably (a "jerk" above `threshold`).
///
/// It only helps when the phone is on the mattress, where turning over shakes it. On a bedside table it reads close
/// to zero, which leaves the sound-based estimate unchanged. Raw readings are never kept, only one number per
/// minute, and iOS shows no permission prompt for the raw accelerometer.
nonisolated final class SleepMotionRecorder: @unchecked Sendable {
    /// Change in acceleration, in g, between two samples that counts as motion. Sensor noise is far below this.
    static let threshold = 0.02

    private let manager = CMMotionManager()
    private let queue = DispatchQueue(label: "drowse.sleep.motion")
    private let operationQueue = OperationQueue()
    private let start: Date

    // Confined to `queue`.
    private var last: (x: Double, y: Double, z: Double)?
    private var active: [Int] = []
    private var total: [Int] = []
    /// Optional receiver of every raw sample (unix time, x, y, z in g), called on `queue`. Set before `begin()`.
    /// Used only by the DEBUG evaluation recording.
    var rawSample: ((TimeInterval, Double, Double, Double) -> Void)?

    // Breathing from motion (confined to `queue`): continuous band-pass per axis, one analysis per finished minute.
    private var filters = [BreathBandFilter](repeating: BreathBandFilter(), count: 3)
    private var axesBuffer: [[Double]] = [[], [], []]
    private var bufferMinute = -1
    private var lastSampleAt: TimeInterval = 0
    private var breathResults: [Int: MotionBreathingDetector.Result] = [:]

    init(start: Date) {
        self.start = start
        operationQueue.maxConcurrentOperationCount = 1
        operationQueue.underlyingQueue = queue
    }

    var isAvailable: Bool { manager.isAccelerometerAvailable }

    func begin() {
        guard manager.isAccelerometerAvailable else { return }
        manager.accelerometerUpdateInterval = 0.1
        manager.startAccelerometerUpdates(to: operationQueue) { [weak self] data, _ in
            guard let self, let a = data?.acceleration else { return }
            let now = Date()
            let minute = max(0, Int(now.timeIntervalSince(self.start) / 60))
            while self.total.count <= minute { self.total.append(0); self.active.append(0) }
            self.total[minute] += 1
            if let l = self.last {
                let jerk = ((a.x - l.x) * (a.x - l.x) + (a.y - l.y) * (a.y - l.y) + (a.z - l.z) * (a.z - l.z)).squareRoot()
                if jerk > Self.threshold { self.active[minute] += 1 }
            }
            self.last = (a.x, a.y, a.z)
            self.rawSample?(now.timeIntervalSince1970, a.x, a.y, a.z)
            self.addBreathSample(minute: minute, at: now.timeIntervalSince1970, a.x, a.y, a.z)
        }
    }

    func end() {
        manager.stopAccelerometerUpdates()
        queue.sync { finishBufferedMinute() }
    }

    // MARK: Breathing from motion

    private func addBreathSample(minute: Int, at t: TimeInterval, _ x: Double, _ y: Double, _ z: Double) {
        if lastSampleAt > 0, t - lastSampleAt > 2 {
            // a gap (app suspended): the filters' memory is no longer valid
            filters = [BreathBandFilter](repeating: BreathBandFilter(), count: 3)
        }
        lastSampleAt = t
        if minute != bufferMinute { finishBufferedMinute(); bufferMinute = minute }
        axesBuffer[0].append(filters[0].step(x))
        axesBuffer[1].append(filters[1].step(y))
        axesBuffer[2].append(filters[2].step(z))
    }

    private func finishBufferedMinute() {
        guard bufferMinute >= 0, !axesBuffer[0].isEmpty else { return }
        breathResults[bufferMinute] = MotionBreathingDetector.analyze(axes: axesBuffer)
        axesBuffer = [[], [], []]
    }

    /// The breathing measurement of a finished minute, or nil if the minute has no accelerometer samples.
    func breath(minute: Int) -> MotionBreathingDetector.Result? {
        queue.sync { breathResults[minute] }
    }

    /// Accelerometer samples taken in a minute (about 600 at 10 Hz), or nil if none.
    func samples(minute: Int) -> Int? {
        queue.sync { minute >= 0 && minute < total.count && total[minute] > 0 ? total[minute] : nil }
    }

    /// Share (0...1) of samples with motion in a finished minute, or nil if that minute has no samples.
    func fraction(minute: Int) -> Float? {
        queue.sync {
            guard minute >= 0, minute < total.count, total[minute] > 0 else { return nil }
            return Float(active[minute]) / Float(total[minute])
        }
    }
}
