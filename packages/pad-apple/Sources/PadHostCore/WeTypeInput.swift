#if os(macOS)
import AppKit
import CoreAudio

enum WeTypeInput {
    /// Query process metadata only. Device-wide activity would include calls and meetings.
    static func isActive(on device: AudioDeviceID? = nil) -> Bool? {
        guard #available(macOS 14.2, *) else { return nil }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.tencent.inputmethod.wetype")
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
