import CoreMedia
import Foundation
import PadProtocol

/// Client-side state machine for the on-demand live view sub-mode.
public enum PadLiveViewClientState: Equatable, Sendable {
    case idle
    case connecting
    case streaming(PadLiveViewMetadata)
    case paused(PadLiveViewMetadata)
    case permissionDenied(String)
    case error(String)
}

/// Low-frequency diagnostic stats published at ~1 Hz while live view is active.
public struct PadLiveViewStats: Equatable, Sendable {
    public var fps: Double
    public var bitrateKbps: Double
    public var pixelWidth: Int
    public var pixelHeight: Int

    public init(fps: Double = 0, bitrateKbps: Double = 0, pixelWidth: Int = 0, pixelHeight: Int = 0) {
        self.fps = fps
        self.bitrateKbps = bitrateKbps
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// Media event delivered directly to the hardware video renderer outside SwiftUI diffing.
public enum PadLiveViewVideoEvent: @unchecked Sendable {
    case sample(CMSampleBuffer, isKeyframe: Bool)
    case reset(removingDisplayedImage: Bool)
}

/// Thread-safe, generation-guarded callback bridge pushing decoded `CMSampleBuffer` frames
/// and explicit reset signals to `AVSampleBufferDisplayLayer`.
public final class PadLiveViewVideoSink: @unchecked Sendable {
    private let lock = NSLock()
    private var activeGeneration: UInt64 = 0
    private var handler: (@Sendable (PadLiveViewVideoEvent) -> Void)?

    public init() {}

    public func setHandler(_ handler: (@Sendable (PadLiveViewVideoEvent) -> Void)?) {
        lock.withLock {
            self.handler = handler
        }
    }

    /// Starts a new stream generation, invalidating late callbacks from previous receivers
    /// and instructing the renderer to flush any displayed frame.
    @discardableResult
    public func beginStream() -> UInt64 {
        let (gen, currentHandler) = lock.withLock { () -> (UInt64, (@Sendable (PadLiveViewVideoEvent) -> Void)?) in
            activeGeneration &+= 1
            return (activeGeneration, handler)
        }
        currentHandler?(.reset(removingDisplayedImage: true))
        return gen
    }

    /// Delivers a decoded sample only if `generation` matches the currently active stream.
    public func deliver(_ sampleBuffer: CMSampleBuffer, isKeyframe: Bool, generation: UInt64) {
        let currentHandler = lock.withLock { () -> (@Sendable (PadLiveViewVideoEvent) -> Void)? in
            guard generation == activeGeneration else { return nil }
            return handler
        }
        currentHandler?(.sample(sampleBuffer, isKeyframe: isKeyframe))
    }

    /// Flushes the renderer without invalidating the active receiver generation, allowing
    /// a temporarily paused/minimized stream to resume on the same receiver.
    public func flush(removingDisplayedImage: Bool) {
        let currentHandler = lock.withLock { handler }
        currentHandler?(.reset(removingDisplayedImage: removingDisplayedImage))
    }

    /// Invalidates the current receiver generation and flushes the renderer.
    public func reset(removingDisplayedImage: Bool) {
        let currentHandler = lock.withLock { () -> (@Sendable (PadLiveViewVideoEvent) -> Void)? in
            if removingDisplayedImage {
                activeGeneration &+= 1
            }
            return handler
        }
        currentHandler?(.reset(removingDisplayedImage: removingDisplayedImage))
    }
}
