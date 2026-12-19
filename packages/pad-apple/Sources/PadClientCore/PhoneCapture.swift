#if os(iOS)
import AVFoundation

@MainActor
final class PhoneCapture {
    private var engine: AVAudioEngine?
    private var ownsSession = false

    static func permission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(deliver: @escaping @Sendable (Data?) -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
        ownsSession = true
        try session.setActive(true)
        guard let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else {
            throw CocoaError(.featureUnsupported)
        }
        try session.setPreferredInput(mic)
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000,
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: source, to: target) else {
            throw CocoaError(.featureUnsupported)
        }
        self.engine = engine
        node.installTap(onBus: 0, bufferSize: 1024, format: source,
                        block: Self.tap(converter, deliver: deliver))
        try engine.start()
    }

    // AVAudioEngine serializes callbacks for a tap. Never cross actors with an audio buffer.
    private nonisolated static func tap(_ converter: AVAudioConverter,
                                        deliver: @escaping @Sendable (Data?) -> Void) -> AVAudioNodeTapBlock {
        { input, _ in
            let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * 48000 / input.format.sampleRate)) + 64
            guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity)
            else { deliver(nil); return }
            var supplied = false
            let result = converter.convert(to: output, error: nil) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true
                status.pointee = .haveData
                return input
            }
            guard result != .error, let samples = output.int16ChannelData else { deliver(nil); return }
            if output.frameLength > 0 { deliver(Data(bytes: samples[0], count: Int(output.frameLength) * 2)) }
        }
    }

    func stop() {
        guard ownsSession else { return }
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.ambient, options: .mixWithOthers)
        ownsSession = false
    }
}
#endif
