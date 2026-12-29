import Foundation
import Network
import PadMotionTransport
import PadProtocol

/// One ephemeral port and key per approved TCP session.
@MainActor
final class MotionListener {
    private let listener: NWListener
    private let queue: DispatchQueue
    private let wire: MotionWire
    private var peers: [ObjectIdentifier: NWConnection] = [:]
    private var peer: NWConnection?
    private let apply: @MainActor (PadMotionSnapshot) -> Bool

    init(queue: DispatchQueue,
         includePeerToPeer: Bool = false,
         offer: @escaping @MainActor (UInt16, Data) -> Void,
         apply: @escaping @MainActor (PadMotionSnapshot) -> Bool) throws {
        let key = MotionWire.newKey()
        wire = MotionWire(key: key)
        self.apply = apply
        self.queue = queue
        listener = try NWListener(using: MotionWire.parameters(includePeerToPeer: includePeerToPeer))
        listener.stateUpdateHandler = { [weak self] state in
            guard case .ready = state else { return }
            Task { @MainActor in
                guard let port = self?.listener.port else { return }
                offer(port.rawValue, key)
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.peer == nil, self.peers.count < 4 else {
                    connection.cancel()
                    return
                }
                self.peers[ObjectIdentifier(connection)] = connection
                connection.start(queue: self.queue)
                self.receive(connection)
                try? await Task.sleep(for: .seconds(2))
                if self.peer !== connection { self.drop(connection) }
            }
        }
        listener.start(queue: queue)
    }

    deinit {
        listener.cancel()
        for connection in peers.values { connection.cancel() }
    }

    func stop() {
        listener.cancel()
        for connection in peers.values { connection.cancel() }
        peers.removeAll()
        peer = nil
    }

    private func drop(_ connection: NWConnection) {
        peers.removeValue(forKey: ObjectIdentifier(connection))
        if peer === connection { peer = nil }
        connection.cancel()
    }

    #if DEBUG
    private var arrivals: [[Double]] = []
    private let recordTiming = ProcessInfo.processInfo.arguments.contains("--motion-benchmark")

    private func record(_ sample: PadMotionSnapshot) {
        guard recordTiming, sample.epoch > 0, arrivals.count < 1500 else { return }
        if arrivals.isEmpty {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(11))
                guard let self else { return }
                let url = URL.cachesDirectory.appending(path: "yunpad-motion-arrivals.json")
                try? JSONEncoder().encode(arrivals).write(to: url, options: .atomic)
            }
        }
        arrivals.append([Double(sample.sequence), ProcessInfo.processInfo.systemUptime * 1000, Double(sample.epoch)])
    }
    #endif

    private func receive(_ connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection, wire] data, _, _, error in
            let sample = data.flatMap(wire.decode)
            Task { @MainActor in
                guard let self, let connection, self.peers[ObjectIdentifier(connection)] != nil else { return }
                guard error == nil, let sample, let data, self.peer == nil || self.peer === connection else {
                    self.drop(connection)
                    return
                }
                self.peer = connection
                #if DEBUG
                self.record(sample)
                #endif
                if self.apply(sample) {
                    connection.send(content: data, completion: .idempotent)
                }
                self.receive(connection)
            }
        }
    }
}
