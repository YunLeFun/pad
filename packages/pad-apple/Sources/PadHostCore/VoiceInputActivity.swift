#if os(macOS)
import AppKit
import Carbon.HIToolbox
import CoreAudio

extension MacVoiceInputMethod {
    /// Seed an unconfigured Mac from its selected keyboard, never from the order of running processes.
    @MainActor
    static var current: Self? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyBundleID) else { return nil }
        let identifier = Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
        return allCases.first { $0.bundleIdentifier == identifier }
    }

    /// Query process metadata only. Device-wide activity would include calls and meetings.
    func isActive(on device: AudioDeviceID? = nil) -> Bool? {
        guard #available(macOS 14.2, *), let bundleIdentifier else { return nil }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        guard !apps.isEmpty else { return nil }
        return apps.contains { app in
            var pid = app.processIdentifier
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
            )
            var process = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process) == noErr,
                process != kAudioObjectUnknown else { return false }

            address.mSelector = kAudioProcessPropertyIsRunningInput
            var running: UInt32 = 0
            size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &running) == noErr,
                  running != 0 else { return false }
            guard let device else { return true }
            address.mSelector = kAudioProcessPropertyDevices
            address.mScope = kAudioObjectPropertyScopeInput
            var devices = [AudioDeviceID](repeating: 0, count: 32)
            size = UInt32(devices.count * MemoryLayout<AudioDeviceID>.stride)
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &devices) == noErr else { return false }
            return size == 0 || devices.contains(device)
        }
    }
}
#endif
