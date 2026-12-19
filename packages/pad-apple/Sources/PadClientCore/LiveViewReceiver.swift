import CoreMedia
import Foundation
import Network
import PadLiveViewTransport
import PadProtocol

/// Dedicated encrypted TCP receiver that turns H.264 packets into display-ready `CMSampleBuffer`s.
final class LiveViewReceiver: @unchecked Sendable {
    let streamID: String
    private let connection: NWConnection
    private let wire: LiveViewWire
    private let queue = DispatchQueue(label: "fun.yunle.pad.liveview.client", qos: .userInteractive)
    private let sink: PadLiveViewVideoSink
    private let onRequestKeyframe: @Sendable () -> Void
    private let onStats: @Sendable (PadLiveViewStats) -> Void
    private let onDisconnect: @Sendable (String?) -> Void

    private let stateLock = NSLock()
    private var _stopped = false
    private var streamBuffer: LiveViewStreamBuffer
    private var formatDescription: CMVideoFormatDescription?
    private var lastKeyframeRequestTime: TimeInterval = 0
    private var windowStartTime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var windowFrames: Int = 0
    private var windowBytes: Int = 0
    private var currentWidth: Int = 0
    private var currentHeight: Int = 0

    init(
        streamID: String,
        host: NWEndpoint.Host,
        port: NWEndpoint.Port,
        key: Data,
        sink: PadLiveViewVideoSink,
        onRequestKeyframe: @escaping @Sendable () -> Void,
        onStats: @escaping @Sendable (PadLiveViewStats) -> Void,
        onDisconnect: @escaping @Sendable (String?) -> Void
    ) {
        self.streamID = streamID
        let wire = LiveViewWire(key: key)
        self.wire = wire
        self.streamBuffer = LiveViewStreamBuffer(wire: wire)
        self.sink = sink
        self.onRequestKeyframe = onRequestKeyframe
        self.onStats = onStats
        self.onDisconnect = onDisconnect
        self.connection = NWConnection(to: .hostPort(host: host, port: port), using: LiveViewWire.parameters())
    }

    deinit {
        stop()
    }

    func start() {
        let streamID = self.streamID
        let wire = self.wire
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            let stopped = self.stateLock.withLock { self._stopped }
            guard !stopped else { return }
            switch state {
            case .ready:
                let handshake = wire.makeAuthHandshake(streamID: streamID)
                self.connection.send(content: handshake, completion: .contentProcessed { [weak self] error in
                    if let error {
                        self?.handleFailure("画面通道握手失败：\(error.localizedDescription)")
                        return
                    }
                    self?.receiveNext()
                })
            case let .failed(error):
                self.handleFailure("画面连接中断：\(error.localizedDescription)")
            case .cancelled:
                break
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func stop() {
        let shouldCancel = stateLock.withLock { () -> Bool in
            if _stopped { return false }
            _stopped = true
            return true
        }
        guard shouldCancel else { return }
        connection.cancel()
    }

    private func handleFailure(_ message: String?) {
        let shouldReport = stateLock.withLock { () -> Bool in
            if _stopped { return false }
            _stopped = true
            return true
        }
        guard shouldReport else { return }
        connection.cancel()
        onDisconnect(message)
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let stopped = self.stateLock.withLock { self._stopped }
            guard !stopped else { return }

            if let data, !data.isEmpty {
                do {
                    let packets = try self.streamBuffer.append(data)
                    for packet in packets {
                        self.handlePacket(packet)
                    }
                } catch {
                    self.handleFailure("画面数据校验失败")
                    return
                }
            }

            if let error {
                self.handleFailure("画面连接中断：\(error.localizedDescription)")
                return
            }
            if isComplete {
                self.handleFailure(nil)
                return
            }
            self.receiveNext()
        }
    }

    private func handlePacket(_ packet: LiveViewPacket) {
        switch packet.kind {
        case .h264Config:
            if let paramSets = LiveViewH264ParameterSets.decode(packet.payload),
               let format = Self.createFormatDescription(from: paramSets) {
                formatDescription = format
                currentWidth = Int(packet.width)
                currentHeight = Int(packet.height)
            }
        case .h264VideoFrame:
            guard let formatDescription else {
                requestKeyframeDebounced()
                return
            }
            currentWidth = Int(packet.width)
            currentHeight = Int(packet.height)
            guard let sampleBuffer = Self.makeSampleBuffer(
                avccPayload: packet.payload,
                formatDescription: formatDescription,
                timestampUs: packet.timestampUs,
                isKeyframe: packet.isKeyframe
            ) else {
                requestKeyframeDebounced()
                return
            }
            sink.deliver(sampleBuffer)
            recordFrameStats(byteCount: packet.payload.count)
        }
    }

    private func requestKeyframeDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastKeyframeRequestTime >= 0.5 else { return }
        lastKeyframeRequestTime = now
        onRequestKeyframe()
    }

    private func recordFrameStats(byteCount: Int) {
        windowFrames += 1
        windowBytes += byteCount
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - windowStartTime
        guard elapsed >= 1.0 else { return }
        let fps = Double(windowFrames) / elapsed
        let kbps = (Double(windowBytes) * 8.0 / 1000.0) / elapsed
        let stats = PadLiveViewStats(
            fps: fps,
            bitrateKbps: kbps,
            pixelWidth: currentWidth,
            pixelHeight: currentHeight
        )
        windowStartTime = now
        windowFrames = 0
        windowBytes = 0
        onStats(stats)
    }

    private static func createFormatDescription(from paramSets: LiveViewH264ParameterSets) -> CMVideoFormatDescription? {
        let allSets = paramSets.sps + paramSets.pps
        guard !allSets.isEmpty else { return nil }

        var formatOut: CMVideoFormatDescription?
        let sizes = allSets.map(\.count)

        func callRecursive(
            index: Int,
            pointers: inout [UnsafePointer<UInt8>]
        ) -> OSStatus {
            if index == allSets.count {
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: pointers.count,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &formatOut
                )
            }
            return allSets[index].withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                    return kCMFormatDescriptionError_InvalidParameter
                }
                pointers.append(base)
                return callRecursive(index: index + 1, pointers: &pointers)
            }
        }

        var pointers: [UnsafePointer<UInt8>] = []
        pointers.reserveCapacity(allSets.count)
        let status = callRecursive(index: 0, pointers: &pointers)
        return status == noErr ? formatOut : nil
    }

    private static func makeSampleBuffer(
        avccPayload: Data,
        formatDescription: CMVideoFormatDescription,
        timestampUs: UInt64,
        isKeyframe: Bool
    ) -> CMSampleBuffer? {
        guard !avccPayload.isEmpty else { return nil }
        var blockBuffer: CMBlockBuffer?
        let allocStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: avccPayload.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: avccPayload.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard allocStatus == kCMBlockBufferNoErr, let blockBuffer else { return nil }

        let copyStatus = avccPayload.withUnsafeBytes { rawBuffer -> OSStatus in
            guard let base = rawBuffer.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: avccPayload.count
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        let pts = CMTime(value: Int64(timestampUs), timescale: 1_000_000)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sampleSize = avccPayload.count
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                Unmanaged.passUnretained(isKeyframe ? kCFBooleanFalse : kCFBooleanTrue).toOpaque()
            )
        }

        return sampleBuffer
    }
}
