import Foundation

/// Timestamped sample stored in a `RingBuffer`.
struct HistoryPoint {
    let timestamp: Date
    let value: Double
}

/// Fixed-capacity circular buffer for metric history.
///
/// Never grows — once `capacity` is reached, the oldest point is
/// overwritten in place (no array shifting, no reallocation). This is the
/// core guarantee the checklist asks for: graph history cannot leak memory
/// no matter how long the app runs.
///
/// Downsampling: callers append at collector cadence (e.g. every 5-10s).
/// A `capacity` of 360 at a 10s cadence covers exactly one hour at full
/// resolution. Older-than-that data isn't kept at all rather than kept and
/// thinned — for a menu bar tool "last hour, full detail" is more useful
/// than "last week, blurry," and it keeps the implementation trivially
/// bounded. If longer history is ever wanted, layer a second, coarser
/// RingBuffer fed every Nth sample rather than complicating this one.
final class RingBuffer {
    private var storage: [HistoryPoint]
    private var writeIndex = 0
    private var filledCount = 0
    let capacity: Int

    init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        self.storage = Array(repeating: HistoryPoint(timestamp: .distantPast, value: 0), count: capacity)
    }

    func append(_ value: Double, at timestamp: Date = Date()) {
        storage[writeIndex] = HistoryPoint(timestamp: timestamp, value: value)
        writeIndex = (writeIndex + 1) % capacity
        if filledCount < capacity {
            filledCount += 1
        }
    }

    /// Points in chronological order (oldest first) — ready to feed
    /// straight into a SwiftUI Chart/Path without the caller needing to
    /// know anything about the underlying wraparound indexing.
    var points: [HistoryPoint] {
        guard filledCount > 0 else { return [] }
        if filledCount < capacity {
            return Array(storage[0..<filledCount])
        }
        return Array(storage[writeIndex...]) + Array(storage[..<writeIndex])
    }

    var isEmpty: Bool { filledCount == 0 }
    var latest: HistoryPoint? { points.last }
}

/// Owns one RingBuffer per graphed metric so MonitorEngine has a single
/// object to hand off to the dashboard later, instead of the dashboard
/// needing to know about eight separate buffers.
final class HistoryStore {
    // One hour at 10s cadence for the metrics that tick every 10s;
    // proportionally sized for the faster/slower ones so every buffer
    // covers roughly the same time window.
    let memory = RingBuffer(capacity: 360)
    let swap = RingBuffer(capacity: 180)
    let cpu = RingBuffer(capacity: 720)
    let loadAverage = RingBuffer(capacity: 720)
    let thermal = RingBuffer(capacity: 360)
    let gpu = RingBuffer(capacity: 240)
    let ollamaMemory = RingBuffer(capacity: 180)

    func record(_ snapshot: SystemSnapshot) {
        let t = snapshot.timestamp
        memory.append(snapshot.memory.availablePercent, at: t)
        swap.append(snapshot.swap.usedGB, at: t)
        cpu.append(snapshot.cpu.usedPercent, at: t)
        loadAverage.append(snapshot.loadAverage.oneMinute, at: t)
        thermal.append(Double(snapshot.thermal.speedLimit), at: t)
        if let busy = snapshot.gpu.busyPercent {
            gpu.append(busy, at: t)
        }
    }
}
