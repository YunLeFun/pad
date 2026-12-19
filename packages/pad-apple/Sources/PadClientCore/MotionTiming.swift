import Foundation

/// Recent UDP echo times, excluding handshake and ambiguous retransmissions.
public struct MotionTimingReport: Sendable {
    public let count: Int
    public let median: Double
    public let p95: Double
    public let jitter: Double?
}

struct MotionTiming {
    private struct Stamp {
        let epoch: UInt64
        let sequence: UInt64
        let instant: ContinuousClock.Instant
    }
    private var pending = [Stamp?](repeating: nil, count: 64)
    private var values = [Double](repeating: 0, count: 120)
    private var index = 0
    private var count = 0

    mutating func sent(epoch: UInt64, sequence: UInt64, at instant: ContinuousClock.Instant) {
        guard sequence > 0 else { return }
        pending[Int(sequence % 64)] = Stamp(epoch: epoch, sequence: sequence, instant: instant)
    }

    mutating func discard(epoch: UInt64, sequence: UInt64) {
        let slot = Int(sequence % 64)
        if pending[slot]?.sequence == sequence, pending[slot]?.epoch == epoch { pending[slot] = nil }
    }

    mutating func received(epoch: UInt64, sequence: UInt64, at instant: ContinuousClock.Instant) {
        let slot = Int(sequence % 64)
        guard let stamp = pending[slot], stamp.epoch == epoch, stamp.sequence == sequence else { return }
        pending[slot] = nil
        let duration = (instant - stamp.instant).components
        values[index] = Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15
        index = (index + 1) % values.count
        count = min(values.count, count + 1)
    }

    /// Only sort when the diagnostics screen requests a snapshot.
    func report() -> MotionTimingReport? {
        guard count > 0 else { return nil }
        let ordered = count == values.count ? Array(values[index...] + values[..<index]) : Array(values.prefix(count))
        let sorted = ordered.sorted()
        let differences = zip(ordered, ordered.dropFirst()).map { abs($0 - $1) }.sorted()
        func median(_ list: [Double]) -> Double {
            (list[(list.count - 1) / 2] + list[list.count / 2]) / 2
        }
        return MotionTimingReport(count: count, median: median(sorted),
                                  p95: sorted[(95 * count - 1) / 100],
                                  jitter: differences.isEmpty ? nil : median(differences))
    }
}
