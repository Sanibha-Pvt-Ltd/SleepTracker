import AVFoundation
import Foundation
import MetricKit
import UIKit

/// Append-only diagnostics for one tracking session, written as JSON lines to
/// Application Support/Drowse/Sleep/Diagnostics/<session-id>.jsonl. Every line is flushed to disk immediately, so the
/// file survives a termination and shows the last known state (memory, thermal state, audio engine, app state) and
/// every audio-session event before it. Numbers and event names only: no audio, no personal data.
nonisolated final class SleepDiagnostics: @unchecked Sendable {
    static var directory: URL {
        let dir = SleepStore.directory.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(for sessionID: UUID) -> URL { directory.appendingPathComponent("\(sessionID.uuidString).jsonl") }

    private let queue = DispatchQueue(label: "app.drowse.sleep.diagnostics", qos: .utility)
    private let handle: FileHandle?

    init(sessionID: UUID) {
        let url = Self.url(for: sessionID)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil,
                                           attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    deinit {
        // pending writes hold the handle; finish them before closing (short-lived loggers are common)
        queue.sync {}
        try? handle?.close()
    }

    /// Appends one event. `fields` values must be numbers, booleans or short strings.
    func log(_ event: String, _ fields: [String: Any] = [:]) {
        var line = fields
        line["t"] = Self.timestamp.string(from: Date())
        line["event"] = event
        guard JSONSerialization.isValidJSONObject(line),
              var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        queue.async { [handle] in
            guard let handle else { return }
            do {
                try handle.write(contentsOf: data)
                try handle.synchronize()
            } catch {}
        }
    }

    /// Waits until everything logged so far is on disk (used before a deliberate stop).
    func flush() { queue.sync {} }

    private static let timestamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    // MARK: Snapshot helpers

    /// Physical memory footprint of this process in MB (what iOS uses for memory limits), or nil if unavailable.
    static func footprintMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        return (Double(info.phys_footprint) / 1_048_576 * 10).rounded() / 10
    }

    static func thermal(_ s: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> String {
        switch s {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    static func build() -> [String: Any] {
        let info = Bundle.main.infoDictionary ?? [:]
        var out: [String: Any] = [
            "version": info["CFBundleShortVersionString"] as? String ?? "?",
            "build": info["CFBundleVersion"] as? String ?? "?",
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "stageRules": SleepStageRuleConfig().version,
        ]
        if let exe = Bundle.main.executableURL,
           let date = (try? FileManager.default.attributesOfItem(atPath: exe.path))?[.modificationDate] as? Date {
            out["binaryDate"] = timestamp.string(from: date)
        }
        #if DEBUG
        out["configuration"] = "debug"
        #else
        out["configuration"] = "release"
        #endif
        return out
    }

    /// Reads the last `count` lines of a session's diagnostics file (for recovery notes and the debug report).
    static func tail(sessionID: UUID, count: Int) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: url(for: sessionID)) else { return [] }
        return data.split(separator: 0x0A).suffix(count).compactMap {
            try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]
        }
    }
}

// MARK: - MetricKit

/// Saves every MetricKit payload iOS delivers (about once a day). Diagnostic payloads contain crash, hang and
/// resource-exception reports; metric payloads contain `applicationExitMetrics`, the counts of foreground/background
/// exits by reason (memory limit, memory pressure, watchdog, CPU limit, suspended with locked file, abnormal, normal…).
/// This is the only in-app source for why iOS ended the app when no crash report exists. Files go to
/// Diagnostics/MetricKit/.
final class SleepMetricKitRecorder: NSObject, MXMetricManagerSubscriber {
    static let shared = SleepMetricKitRecorder()

    func start() { MXMetricManager.shared.add(self) }

    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads { Self.save(p.jsonRepresentation(), kind: "metrics", end: p.timeStampEnd) }
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads { Self.save(p.jsonRepresentation(), kind: "diagnostics", end: p.timeStampEnd) }
    }

    nonisolated private static func save(_ json: Data, kind: String, end: Date) {
        let dir = SleepDiagnostics.directory.appendingPathComponent("MetricKit", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        let name = "\(kind)-\(f.string(from: end).replacingOccurrences(of: ":", with: "")).json"
        try? json.write(to: dir.appendingPathComponent(name), options: .atomic)
    }
}
