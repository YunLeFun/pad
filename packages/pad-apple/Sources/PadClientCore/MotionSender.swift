import Foundation
import Network
import PadMotionTransport
import PadProtocol

@MainActor
final class MotionSender {
    private let connection: NWConnection
    private let wire: MotionWire
    private let reliable: @MainActor (PadCommand) -> Void
    private var sample = PadMotionSnapshot(epoch: 0)
    private var waitingSince: ContinuousClock.Instant?
    private var lastSend = ContinuousClock.now
    private(set) var timing = MotionTiming()
    private var repaired = false
    private var lastEcho: (UInt64, UInt64) = (0, 0)
    private var timer: Task<Void, Never>?
    private(set) var active = false
    private var stopped = false

    init(host: NWEndpoint.Host, port: NWEndpoint.Port, key: Data, queue: DispatchQueue,
         includePeerToPeer: Bool = false,
         reliable: @escaping @MainActor (PadCommand) -> Void) {
        self.reliable = reliable
        wire = MotionWire(key: key)
        connection = NWConnection(host: host, port: port, using: MotionWire.parameters(includePeerToPeer: includePeerToPeer))
        connection.start(queue: queue)
        receive()
        transmit()
    }

    deinit {
        timer?.cancel()
        connection.cancel()
    }

    func stop() {
        stopped = true
        active = false
        timer?.cancel()
        connection.cancel()
    }

    func send(_ command: PadCommand) -> Bool {
        guard active, sample.append(command) else { return false }
        transmit()
        return true
    }

    /// Place the exact pre-click position and the next interval in the same TCP write.
    func ordered(_ command: PadCommand, encode: (PadCommand) throws -> Data) throws -> Data {
        guard active else { return try encode(command) }
        // Validate command payload size before mutating epoch or advancing the channel nonce.
        _ = try PadFrameCodec.encodePayload(command)
        var result = Data()
        if sample.sequence > 0 {
            result.append(try encode(.motionSync(sample)))
        }
        result.append(try encode(command))
        // TCP covers every outstanding delta in this epoch, even if the host
        // rejects an overtaken datagram and never echoes it.
        waitingSince = nil
        sample = PadMotionSnapshot(epoch: sample.epoch + 1)
        result.append(try encode(.motionStart(epoch: sample.epoch)))
        return result
    }

    private func transmit() {
        repaired = false
        lastSend = .now
        timing.sent(epoch: sample.epoch, sequence: sample.sequence, at: lastSend)
        if waitingSince == nil { waitingSince = lastSend }
        connection.send(content: wire.encode(sample), completion: .idempotent)
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                guard let self, self.checkProgress() else { return }
            }
        }
    }

    private func checkProgress() -> Bool {
        guard let waitingSince else {
            timer = nil
            return false
        }
        let now = ContinuousClock.now
        let expired = now - waitingSince >= .milliseconds(160)
        if active, sample.sequence > 0, expired || now - lastSend >= .milliseconds(35) {
            timing.discard(epoch: sample.epoch, sequence: sample.sequence)
            if !repaired {
                reliable(.motionSync(sample))
                repaired = true
            }
            // An isolated lost tail must not disable an otherwise healthy path.
            if !expired { connection.send(content: wire.encode(sample), completion: .idempotent) }
            lastSend = now
        }
        if expired {
            stop()
            return false
        }
        if !active { transmit() }
        return true
    }

    private func receive() {
        connection.receiveMessage { [weak self, wire] data, _, _, error in
            let echo = data.flatMap(wire.decode)
            Task { @MainActor in
                guard let self, !self.stopped, error == nil else { return }
                if let echo { self.acknowledge(echo) }
                self.receive()
            }
        }
    }

    #if DEBUG && os(iOS)
    private var probeOrigin = 0.0
    private var probeTimes: [UInt64: Int] = [:]
    private var probeRows: [[Double]] = []
    private var probeEpoch: UInt64?

    // Opt-in only. Use the negotiated path without generating any cursor events.
    private func benchmarkIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--motion-benchmark") else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, active else { return }
            probeEpoch = sample.epoch
            let start = ContinuousClock.now
            probeOrigin = ProcessInfo.processInfo.systemUptime
            for i in 0..<1200 {
                try? await Task.sleep(until: start + .nanoseconds(Int64(i) * 8_333_333), clock: .continuous)
                guard active, probeEpoch == sample.epoch else { break }
                let time = (ProcessInfo.processInfo.systemUptime - probeOrigin) * 1000
                if let last = probeRows.last, time - last[0] < 4 { continue }
                probeTimes[sample.sequence + 1] = probeRows.count
                probeRows.append([time, -1, Double(sample.sequence + 1), Double(sample.epoch)])
                _ = send(.pointerDelta(dx: 0, dy: 0))
            }
            try? await Task.sleep(for: .milliseconds(300))
            probeEpoch = nil
            let url = URL.documentsDirectory.appending(path: "motion-rtt.json")
            try? JSONEncoder().encode(probeRows).write(to: url, options: .atomic)
            probeRows.removeAll()
            probeTimes.removeAll()
        }
    }
    #endif

    private func acknowledge(_ echo: PadMotionSnapshot) {
        #if DEBUG && os(iOS)
        if probeEpoch == echo.epoch, let index = probeTimes.removeValue(forKey: echo.sequence) {
            let now = (ProcessInfo.processInfo.systemUptime - probeOrigin) * 1000
            probeRows[index][1] = now - probeRows[index][0]
        }
        #endif
        if !active {
            guard echo == sample else { return }
            waitingSince = nil
            sample = PadMotionSnapshot(epoch: 1)
            reliable(.motionStart(epoch: 1))
            active = true
            #if DEBUG && os(iOS)
            benchmarkIfRequested()
            #endif
            return
        }
        timing.received(epoch: echo.epoch, sequence: echo.sequence, at: .now)
        let position = (echo.epoch, echo.sequence)
        guard echo.epoch == sample.epoch, position > lastEcho else { return }
        lastEcho = position
        waitingSince = echo == sample || sample.sequence == 0 ? nil : .now
    }
}
