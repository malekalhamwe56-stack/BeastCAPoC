import Foundation

/// Frame timing collected from Metal callbacks, which arrive on background threads.
final class FrameStats: @unchecked Sendable {
    struct Snapshot {
        var presented = 0
        var fps = 0.0
        var gpuAverageMs = 0.0
        var gpuMaxMs = 0.0
        var latencyAverageMs = 0.0
        var missed = 0
        var dropped = 0
        var lastError: String?

        var summary: String {
            """
            Presented frames: \(presented)
            Presented rate: \(String(format: "%.1f", fps)) fps
            GPU time avg/max: \(String(format: "%.2f / %.2f", gpuAverageMs, gpuMaxMs)) ms
            Encode to on-screen: \(String(format: "%.1f", latencyAverageMs)) ms (iOS side only)
            Missed refreshes: \(missed), dropped drawables: \(dropped)
            GPU error: \(lastError ?? "none")
            """
        }
    }

    private let lock = NSLock()
    private var expectedInterval = 1.0 / 60.0
    private var intervals: [Double] = []
    private var gpuTimes: [Double] = []
    private var latencies: [Double] = []
    private var lastPresented = 0.0
    private var totals = Snapshot()
    private let window = 120

    func reset(refreshRate: Int) {
        lock.lock()
        defer { lock.unlock() }
        expectedInterval = 1.0 / Double(max(refreshRate, 1))
        intervals = []
        gpuTimes = []
        latencies = []
        lastPresented = 0
        totals = Snapshot()
    }

    func recordPresent(time: Double, encodeStart: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard time > 0 else {
            totals.dropped += 1
            return
        }
        totals.presented += 1
        append(time - encodeStart, to: &latencies)
        if lastPresented > 0 {
            let interval = time - lastPresented
            // Gaps over half a second are pauses (backgrounding), not missed frames.
            if interval < 0.5 {
                append(interval, to: &intervals)
                if interval > expectedInterval * 1.5 {
                    totals.missed += Int((interval / expectedInterval).rounded()) - 1
                }
            }
        }
        lastPresented = time
    }

    func recordGPU(seconds: Double, error: String?) {
        lock.lock()
        defer { lock.unlock() }
        if let error { totals.lastError = error }
        if seconds > 0 { append(seconds, to: &gpuTimes) }
    }

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        var result = totals
        let meanInterval = average(intervals)
        result.fps = meanInterval > 0 ? 1.0 / meanInterval : 0
        result.gpuAverageMs = average(gpuTimes) * 1000
        result.gpuMaxMs = (gpuTimes.max() ?? 0) * 1000
        result.latencyAverageMs = average(latencies) * 1000
        return result
    }

    private func append(_ value: Double, to samples: inout [Double]) {
        samples.append(value)
        if samples.count > window { samples.removeFirst() }
    }

    private func average(_ samples: [Double]) -> Double {
        samples.isEmpty ? 0 : samples.reduce(0, +) / Double(samples.count)
    }
}
