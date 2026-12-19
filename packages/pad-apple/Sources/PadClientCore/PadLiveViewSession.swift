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

/// Thread-safe callback bridge pushing decoded `CMSampleBuffer` frames directly to
/// `AVSampleBufferDisplayLayer` without triggering SwiftUI view diffing per frame.
public final class PadLiveViewVideoSink: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (CMSampleBuffer) -> Void)?

    public init() {}

    public func setHandler(_ handler: (@Sendable (CMSampleBuffer) -> Void)?) {
        lock.withLock {
            self.handler = handler
        }
    }

    public func deliver(_ sampleBuffer: CMSampleBuffer) {
        let current = lock.withLock { handler }
        current?(sampleBuffer)
    }
}
