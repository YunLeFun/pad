#if os(macOS)
import CoreMedia
import Foundation
import PadLiveViewTransport
import PadProtocol
@preconcurrency import ScreenCaptureKit
import VideoToolbox

final class PixelBufferBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
    let width: Int
    let height: Int
    let timestampUs: UInt64

    init(buffer: CVPixelBuffer, width: Int, height: Int, timestampUs: UInt64) {
        self.buffer = buffer
        self.width = width
        self.height = height
        self.timestampUs = timestampUs
    }
}

final class LiveViewStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onSample: @Sendable (CMSampleBuffer) -> Void
    private let onStopError: @Sendable (Error) -> Void

    init(
        onSample: @escaping @Sendable (CMSampleBuffer) -> Void,
        onStopError: @escaping @Sendable (Error) -> Void
    ) {
        self.onSample = onSample
        self.onStopError = onStopError
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        onSample(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStopError(error)
    }
}

/// Hardware H.264 encoder with single-slot pending frame coalescing, strictly monotonic PTS,
/// generation-guarded callbacks, atomic packet sequence assignment, and SPS/PPS + IDR output pairing.
final class LiveViewH264Encoder: @unchecked Sendable {
    private let encodeQueue: DispatchQueue
    private let stateLock = NSLock()
    private var onEncodedUnit: (@Sendable (_ config: LiveViewPacket?, _ video: LiveViewPacket) -> Void)?
    private var onError: (@Sendable (String) -> Void)?

    // Single-slot bounded queue so slow encoding never accumulates CVPixelBuffers.
    private struct PendingRequest {
        let box: PixelBufferBox
        let bitrate: Int
        let maxFPS: Int
    }

    private var pendingRequest: PendingRequest?
    private var encodeDrainScheduled = false
    private var invalidated = false
    private var sequence: UInt64 = 0
    private var encoderGeneration: UInt64 = 0

    // Accessed strictly on `encodeQueue`.
    private var compressionSession: VTCompressionSession?
    private var currentWidth: Int = 0
    private var currentHeight: Int = 0
    private var currentBitrate: Int = 0
    private var currentFPS: Int = 0
    private var forceNextKeyframe = true
    private var lastFrameBox: PixelBufferBox?
    private var timestampTracker = LiveViewH264TimestampTracker()
    private var consecutiveEncodeFailures = 0

    init(encodeQueue: DispatchQueue) {
        self.encodeQueue = encodeQueue
    }

    func setCallbacks(
        onEncodedUnit: @escaping @Sendable (_ config: LiveViewPacket?, _ video: LiveViewPacket) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) {
        stateLock.withLock {
            self.onEncodedUnit = onEncodedUnit
            self.onError = onError
        }
    }

    func configure(width: Int, height: Int, bitrate: Int, maxFPS: Int) {
        encodeQueue.async {
            guard !self.isInvalidated else { return }
            self.configureOnQueue(width: width, height: height, bitrate: bitrate, maxFPS: maxFPS)
        }
    }

    func submit(pixelBuffer: CVPixelBuffer, timestampUs: UInt64, width: Int, height: Int, bitrate: Int, maxFPS: Int) {
        let box = PixelBufferBox(buffer: pixelBuffer, width: width, height: height, timestampUs: timestampUs)
        let shouldSchedule = stateLock.withLock { () -> Bool in
            guard !invalidated else { return false }
            pendingRequest = PendingRequest(box: box, bitrate: bitrate, maxFPS: maxFPS)
            if encodeDrainScheduled {
                return false
            }
            encodeDrainScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        encodeQueue.async {
            self.drainPendingOnQueue()
        }
    }

    func requestKeyframe(bitrate: Int, maxFPS: Int) {
        encodeQueue.async {
            guard !self.isInvalidated else { return }
            self.forceNextKeyframe = true
            if let last = self.lastFrameBox {
                self.encodeOnQueue(box: last, bitrate: bitrate, maxFPS: maxFPS, forceKeyframe: true)
            }
        }
    }

    func clearCachedFrames() {
        stateLock.withLock {
            pendingRequest = nil
        }
        encodeQueue.async {
            self.lastFrameBox = nil
            self.forceNextKeyframe = true
            self.timestampTracker.reset()
        }
    }

    func invalidate() {
        let alreadyInvalidated = stateLock.withLock { () -> Bool in
            if invalidated { return true }
            invalidated = true
            encoderGeneration &+= 1
            pendingRequest = nil
            onEncodedUnit = nil
            onError = nil
            return false
        }
        guard !alreadyInvalidated else { return }
        // Strong capture ensures VTCompressionSessionInvalidate always runs even if session drops references.
        encodeQueue.async {
            if let session = self.compressionSession {
                VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
                VTCompressionSessionInvalidate(session)
                self.compressionSession = nil
            }
            self.lastFrameBox = nil
            self.currentWidth = 0
            self.currentHeight = 0
            self.timestampTracker.reset()
        }
    }

    private var isInvalidated: Bool {
        stateLock.withLock { invalidated }
    }

    private func drainPendingOnQueue() {
        while true {
            let next = stateLock.withLock { () -> PendingRequest? in
                if invalidated {
                    pendingRequest = nil
                    encodeDrainScheduled = false
                    return nil
                }
                guard let req = pendingRequest else {
                    encodeDrainScheduled = false
                    return nil
                }
                pendingRequest = nil
                return req
            }
            guard let next else { return }
            lastFrameBox = next.box
            encodeOnQueue(box: next.box, bitrate: next.bitrate, maxFPS: next.maxFPS, forceKeyframe: forceNextKeyframe)
        }
    }

    private func emitError(_ message: String) {
        let handler = stateLock.withLock { onError }
        handler?(message)
    }

    private func configureOnQueue(width: Int, height: Int, bitrate: Int, maxFPS: Int) {
        let evenW = max(2, width & ~1)
        let evenH = max(2, height & ~1)
        if let session = compressionSession, currentWidth == evenW, currentHeight == evenH {
            if currentBitrate != bitrate {
                currentBitrate = bitrate
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
                let bytesPerSec = max(125_000, bitrate / 8 * 3 / 2)
                VTSessionSetProperty(
                    session,
                    key: kVTCompressionPropertyKey_DataRateLimits,
                    value: [bytesPerSec, 1] as CFArray
                )
            }
            if currentFPS != maxFPS {
                currentFPS = maxFPS
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: maxFPS as CFNumber)
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: (maxFPS * 4) as CFNumber)
            }
            return
        }

        stateLock.withLock {
            encoderGeneration &+= 1
        }
        if let old = compressionSession {
            VTCompressionSessionInvalidate(old)
            compressionSession = nil
            timestampTracker.reset()
        }

        let encoderSpec: CFDictionary = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: kCFBooleanTrue!,
        ] as CFDictionary

        var sessionOut: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(evenW),
            height: Int32(evenH),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: encoderSpec,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &sessionOut
        )
        guard status == noErr, let session = sessionOut else {
            emitError("创建硬件视频编码器失败 (\(status))")
            return
        }

        let propertyChecks: [(CFString, CFTypeRef)] = [
            (kVTCompressionPropertyKey_RealTime, kCFBooleanTrue!),
            (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel),
            (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse!),
            (kVTCompressionPropertyKey_AverageBitRate, bitrate as CFNumber),
            (kVTCompressionPropertyKey_ExpectedFrameRate, maxFPS as CFNumber),
            (kVTCompressionPropertyKey_MaxKeyFrameInterval, (maxFPS * 4) as CFNumber),
            (kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 4.0 as CFNumber),
        ]
        for (key, value) in propertyChecks {
            let propStatus = VTSessionSetProperty(session, key: key, value: value)
            if propStatus != noErr,
               key == kVTCompressionPropertyKey_RealTime || key == kVTCompressionPropertyKey_AllowFrameReordering {
                VTCompressionSessionInvalidate(session)
                emitError("配置硬件视频编码器失败 (\(propStatus))")
                return
            }
        }
        let bytesPerSec = max(125_000, bitrate / 8 * 3 / 2)
        VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_DataRateLimits,
            value: [bytesPerSec, 1] as CFArray
        )

        let prepareStatus = VTCompressionSessionPrepareToEncodeFrames(session)
        guard prepareStatus == noErr else {
            VTCompressionSessionInvalidate(session)
            emitError("准备硬件视频编码器失败 (\(prepareStatus))")
            return
        }

        compressionSession = session
        currentWidth = evenW
        currentHeight = evenH
        currentBitrate = bitrate
        currentFPS = maxFPS
        consecutiveEncodeFailures = 0
        forceNextKeyframe = true
        timestampTracker.reset()
    }

    private func encodeOnQueue(box: PixelBufferBox, bitrate: Int, maxFPS: Int, forceKeyframe: Bool) {
        configureOnQueue(width: box.width, height: box.height, bitrate: bitrate, maxFPS: maxFPS)
        guard let session = compressionSession else { return }

        let generation = stateLock.withLock { encoderGeneration }
        let monotonicPTSUs = timestampTracker.nextPTS(requestedUs: box.timestampUs)
        let pts = CMTime(value: Int64(bitPattern: monotonicPTSUs & 0x7FFF_FFFF_FFFF_FFFF), timescale: 1_000_000)
        var frameProperties: CFDictionary?
        if forceKeyframe {
            frameProperties = [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue!] as CFDictionary
            forceNextKeyframe = false
        }

        let widthU16 = UInt16(clamping: currentWidth)
        let heightU16 = UInt16(clamping: currentHeight)

        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: box.buffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: frameProperties,
            infoFlagsOut: nil
        ) { [weak self] callbackStatus, _, sampleBuffer in
            guard let self else { return }
            let isCurrent = self.stateLock.withLock { !self.invalidated && self.encoderGeneration == generation }
            guard isCurrent else { return }
            guard callbackStatus == noErr, let sampleBuffer else {
                self.encodeQueue.async {
                    self.recordEncodeFailure(status: callbackStatus)
                }
                return
            }
            self.handleEncodedSample(
                sampleBuffer,
                width: widthU16,
                height: heightU16,
                timestampUs: monotonicPTSUs,
                generation: generation
            )
        }
        if status != noErr {
            recordEncodeFailure(status: status)
        }
    }

    private func recordEncodeFailure(status: OSStatus) {
        consecutiveEncodeFailures += 1
        forceNextKeyframe = true
        if consecutiveEncodeFailures >= 3 {
            emitError("硬件视频编码持续失败 (\(status))")
        }
    }

    private func handleEncodedSample(
        _ sampleBuffer: CMSampleBuffer,
        width: UInt16,
        height: UInt16,
        timestampUs: UInt64,
        generation: UInt64
    ) {
        encodeQueue.async {
            self.consecutiveEncodeFailures = 0
        }
        let isKeyframe: Bool = {
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
                  let first = attachments.first else {
                return true
            }
            let notSync = (first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
            return !notSync
        }()

        let paramSets: LiveViewH264ParameterSets? = {
            guard isKeyframe,
                  let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) else {
                return nil
            }
            return Self.extractParameterSets(from: formatDescription)
        }()

        guard let avccData = Self.extractAVCCData(from: sampleBuffer), !avccData.isEmpty else {
            return
        }

        let emission: (config: LiveViewPacket?, video: LiveViewPacket, handler: (@Sendable (LiveViewPacket?, LiveViewPacket) -> Void))? = stateLock.withLock {
            guard !invalidated, encoderGeneration == generation, let handler = onEncodedUnit else {
                return nil
            }
            var configPacket: LiveViewPacket?
            if let paramSets {
                sequence &+= 1
                configPacket = LiveViewPacket(
                    kind: .h264Config,
                    isKeyframe: true,
                    width: width,
                    height: height,
                    sequence: sequence,
                    timestampUs: timestampUs,
                    payload: paramSets.encode()
                )
            }
            sequence &+= 1
            let videoPacket = LiveViewPacket(
                kind: .h264VideoFrame,
                isKeyframe: isKeyframe,
                width: width,
                height: height,
                sequence: sequence,
                timestampUs: timestampUs,
                payload: avccData
            )
            return (configPacket, videoPacket, handler)
        }
        guard let emission else { return }
        emission.handler(emission.config, emission.video)
    }

    static func classifyParameterSets(_ sets: [Data]) -> LiveViewH264ParameterSets? {
        var sps: [Data] = []
        var pps: [Data] = []
        for nal in sets {
            guard let first = nal.first else { continue }
            switch first & 0x1F {
            case 7:
                sps.append(nal)
            case 8:
                pps.append(nal)
            default:
                continue
            }
        }
        guard !sps.isEmpty, !pps.isEmpty else { return nil }
        return LiveViewH264ParameterSets(sps: sps, pps: pps)
    }

    private static func extractParameterSets(from format: CMFormatDescription) -> LiveViewH264ParameterSets? {
        var count = 0
        var nalHeaderLength: Int32 = 0
        let countStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format,
            parameterSetIndex: 0,
            parameterSetPointerOut: nil,
            parameterSetSizeOut: nil,
            parameterSetCountOut: &count,
            nalUnitHeaderLengthOut: &nalHeaderLength
        )
        guard countStatus == noErr, count >= 2 else { return nil }

        var sets: [Data] = []
        sets.reserveCapacity(count)
        for index in 0..<count {
            var ptr: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format,
                parameterSetIndex: index,
                parameterSetPointerOut: &ptr,
                parameterSetSizeOut: &size,
                parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: nil
            )
            guard status == noErr, let ptr, size > 0 else { return nil }
            sets.append(Data(bytes: ptr, count: size))
        }
        return classifyParameterSets(sets)
    }

    private static func extractAVCCData(from sampleBuffer: CMSampleBuffer) -> Data? {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let totalLength = CMBlockBufferGetDataLength(blockBuffer)
        guard totalLength > 0, totalLength <= PadLiveViewLimits.maxPacketBytes - 64 else { return nil }
        var data = Data(count: totalLength)
        let status = data.withUnsafeMutableBytes { rawBuffer -> OSStatus in
            guard let base = rawBuffer.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: totalLength, destination: base)
        }
        return status == kCMBlockBufferNoErr ? data : nil
    }
}
#endif
