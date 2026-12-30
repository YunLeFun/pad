#if os(macOS)
import AVFoundation
import CoreAudio
import Foundation
import PadMotionTransport
import os

/// The HAL callback only reads preallocated storage and emits silence on contention.
final class MicrophoneBuffer: Sendable {
    private struct Ring {
        var samples = [Float](repeating: 0, count: 12000)
        var read = 0
        var count = 0
    }
    private let ring = OSAllocatedUnfairLock(initialState: Ring())

    func append(_ pcm: Data) {
        ring.withLock { state in
            pcm.withUnsafeBytes { bytes in
                for offset in stride(from: 0, to: bytes.count, by: 2) {
                    let sample = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                    let capacity = state.samples.count
                    state.samples[(state.read + state.count) % capacity] = Float(sample) / 32768
                    if state.count == capacity { state.read = (state.read + 1) % capacity }
                    else { state.count += 1 }
                }
            }
        }
    }

    func render(_ output: UnsafeMutableBufferPointer<Float>, channels: Int = 2) {
        output.initialize(repeating: 0)
        _ = ring.withLockIfAvailableUnchecked { state in
            for i in 0..<min(state.count, output.count / channels) {
                let sample = state.samples[state.read]
                for channel in 0..<channels { output[channels * i + channel] = sample }
                state.read = (state.read + 1) % state.samples.count
                state.count -= 1
            }
        }
    }
}

@MainActor
final class PhoneMicrophone {
    let id: UUID
    let wire = MicrophoneWire()
    private var channel: MicrophoneWire.Channel
    let route: any MicrophoneRoute
    let shortcut: MacVoiceShortcut
    private(set) var triggeredAt: ContinuousClock.Instant?
    var triggered: Bool { triggeredAt != nil }

    func markTriggered() { triggeredAt = .now }

    func readerTimedOut(at now: ContinuousClock.Instant) -> Bool {
        guard let triggeredAt else { return false }
        return triggeredAt.duration(to: now) >= .seconds(3) && !route.hasReader
    }

    var lastPacket = ContinuousClock.now
    init(id: UUID, peer: Data, route: any MicrophoneRoute, shortcut: MacVoiceShortcut) throws {
        self.shortcut = shortcut
        self.id = id
        self.route = route
        channel = try wire.channel(peer: peer, id: id)
    }

    func receive(_ packet: Data) -> Bool {
        guard let pcm = try? channel.open(packet) else { return false }
        guard route.write(pcm, first: !triggered) else { return false }
        lastPacket = .now
        return true
    }

}

@MainActor
protocol MicrophoneRoute: AnyObject {
    var hasReader: Bool { get }
    func prepare() -> String?
    func write(_ pcm: Data, first: Bool) -> Bool
    func close()
}

/// A public tap-only aggregate is selectable by individual apps, but cannot
/// become the system default input. Never add a hardware microphone to it.
@MainActor
final class NativeTapRoute: MicrophoneRoute {
    static let name = "云板 iPhone 麦克风"
    private let buffer = MicrophoneBuffer()
    private let engine = AVAudioEngine()
    private var lastCheck: ContinuousClock.Instant?
    private let method: MacVoiceInputMethod
    private var inputMethodActive = false
    private var tap: AudioObjectID = 0
    private(set) var device: AudioDeviceID = 0
    private let uid: String

    init(method: MacVoiceInputMethod, uid: String = "fun.yunle.pad.microphone") {
        self.method = method
        self.uid = uid
    }

    func prepare() -> String? {
        guard #available(macOS 14.2, *) else { return "iPhone 麦克风需要 macOS 14.2 或更高版本。" }
        if device != 0 { return engine.isRunning ? nil : "音频输出已改变，请重新准备麦克风。" }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
              engine.outputNode.outputFormat(forBus: 0).sampleRate > 0 else {
            return "Mac 当前没有可用的音频输出设备。"
        }
        let source = AVAudioSourceNode(format: format) { @Sendable [buffer] _, _, frames, output in
            let audio = output.pointee.mBuffers
            guard let data = audio.mData, audio.mDataByteSize >= frames * 4 else { return kAudio_ParamError }
            buffer.render(UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                                      count: Int(frames)), channels: 1)
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        // Start with silence so Core Audio registers this process before tap creation.
        do { try engine.start() } catch { return "无法启动 Mac 音频引擎。" }

        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var pid = getpid()
        var process: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process) == noErr, process != 0 else {
            return "无法定位云板音频进程。"
        }
        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.name = Self.name
        description.isPrivate = false
        description.muteBehavior = .muted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr, tap != 0 else {
            return "无法创建云板音频 Tap。"
        }
        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: Self.name,
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceIsPrivateKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        guard AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &device) == noErr,
              device != 0 else { return "无法创建云板麦克风，请检查是否有其他云板实例正在使用。" }
        return nil
    }

    private var deviceInUse: Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var value: UInt32 = 0
        var size: UInt32 = 4
        return device != 0 && AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    var hasReader: Bool {
        guard deviceInUse else { return false }
        // Some versions report no process device IDs even during active input.
        // Require both a live reader and the selected input method, never device activity alone.
        let now = ContinuousClock.now
        if lastCheck.map({ $0.duration(to: now) >= .milliseconds(100) }) ?? true {
            inputMethodActive = method.isActive(on: device) == true
            lastCheck = now
        }
        return inputMethodActive
    }

    func write(_ pcm: Data, first: Bool) -> Bool {
        guard engine.isRunning, tap != 0, device != 0 else { return false }
        // Do not start a session with a pre-existing reader of the setup device.
        if first { return !deviceInUse }
        if hasReader { buffer.append(pcm) }
        return true
    }

    func close() {
        engine.stop()
        if device != 0 {
            AudioHardwareDestroyAggregateDevice(device)
            device = 0
        }
        if #available(macOS 14.2, *), tap != 0 {
            AudioHardwareDestroyProcessTap(tap)
            tap = 0
        }
    }
}
#endif
