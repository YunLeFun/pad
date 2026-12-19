import AVFAudio
import Foundation
import MediaPlayer
import Observation
import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

/// Monitors physical iOS volume button presses via `AVAudioSession.outputVolume` KVO
/// while temporarily suppressing the system HUD with an offscreen `MPVolumeView`.
/// The `MPVolumeView` is mounted only during active monitoring so normal iOS volume HUD
/// behavior is preserved when disabled, backgrounded, disconnected, or typing.
@MainActor
@Observable
final class HardwareVolumeController {
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var desiredActive = false
    @ObservationIgnored private var activeSessionID: UUID?
    @ObservationIgnored private var onMediaKey: (@MainActor (UUID, PadMediaKey) -> Void)?
    @ObservationIgnored private var isInterrupted = false
    @ObservationIgnored private var audioSessionActivated = false
    @ObservationIgnored private var tracker = PadHardwareVolumeTracker()
    @ObservationIgnored private weak var hostContainerView: UIView?
    @ObservationIgnored private var volumeView: MPVolumeView?
    @ObservationIgnored private var volumeObservation: NSKeyValueObservation?
    @ObservationIgnored private var notificationObservers: [NSObjectProtocol] = []

    func attach(containerView: UIView) {
        guard hostContainerView !== containerView else { return }
        hostContainerView = containerView
        if desiredActive && !isInterrupted {
            if !tracker.isActive {
                startMonitoring()
            } else if let volumeView, volumeView.superview !== containerView {
                containerView.addSubview(volumeView)
            }
        }
    }

    func update(
        active: Bool,
        sessionID: UUID?,
        onMediaKey: @escaping @MainActor (UUID, PadMediaKey) -> Void
    ) {
        desiredActive = active && sessionID != nil
        activeSessionID = active ? sessionID : nil
        self.onMediaKey = active ? onMediaKey : nil

        if desiredActive && !isInterrupted {
            if !tracker.isActive {
                startMonitoring()
            }
        } else {
            stopMonitoring()
        }
    }

    func stop() {
        desiredActive = false
        activeSessionID = nil
        onMediaKey = nil
        isInterrupted = false
        stopMonitoring()
    }

    private func startMonitoring() {
        guard let container = hostContainerView, desiredActive, !isInterrupted else { return }

        generation &+= 1
        let currentGeneration = generation

        let session = AVAudioSession.sharedInstance()
        do {
            if session.category != .playAndRecord {
                try session.setCategory(.ambient, options: [.mixWithOthers])
            }
            try session.setActive(true)
            audioSessionActivated = true
        } catch {
            audioSessionActivated = false
            return
        }

        // Remove any lingering volume view from a previous cycle before attaching a fresh one.
        volumeView?.removeFromSuperview()
        let view = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.showsVolumeSlider = true
        container.addSubview(view)
        volumeView = view

        let now = ProcessInfo.processInfo.systemUptime
        let initialReset = tracker.activate(initialVolume: session.outputVolume, now: now)

        volumeObservation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let newVolume = change.newValue else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration else { return }
                self.handleObservedVolume(newVolume)
            }
        }

        installAudioNotifications(generation: currentGeneration)

        if let initialReset {
            applyVolume(initialReset, to: view, generation: currentGeneration)
        }
    }

    private func stopMonitoring() {
        generation &+= 1
        let cleanupGeneration = generation

        volumeObservation?.invalidate()
        volumeObservation = nil

        let center = NotificationCenter.default
        for observer in notificationObservers {
            center.removeObserver(observer)
        }
        notificationObservers.removeAll()

        let restoreVolume = tracker.deactivate()
        let retiringVolumeView = volumeView
        volumeView = nil

        if let retiringVolumeView {
            if let restoreVolume, let slider = Self.volumeSlider(in: retiringVolumeView) {
                slider.setValue(restoreVolume, animated: false)
                // Keep MPVolumeView mounted briefly so the silent volume restoration suppresses the HUD.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(50))
                    guard let self, self.volumeView !== retiringVolumeView else { return }
                    _ = cleanupGeneration
                    retiringVolumeView.removeFromSuperview()
                }
            } else {
                retiringVolumeView.removeFromSuperview()
            }
        }

        if audioSessionActivated {
            audioSessionActivated = false
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord {
                try? session.setActive(false, options: [.notifyOthersOnDeactivation])
            }
        }
    }

    private func installAudioNotifications(generation currentGeneration: UInt64) {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        let routeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration, self.tracker.isActive else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if let reset = self.tracker.handleRouteChange(newVolume: AVAudioSession.sharedInstance().outputVolume, now: now),
                   let view = self.volumeView {
                    self.applyVolume(reset, to: view, generation: currentGeneration)
                }
            }
        }

        let interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let typeValue,
                      let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
                switch type {
                case .began:
                    guard self.generation == currentGeneration else { return }
                    self.isInterrupted = true
                    self.stopMonitoring()
                case .ended:
                    self.isInterrupted = false
                    if self.desiredActive && !self.tracker.isActive {
                        self.startMonitoring()
                    }
                @unknown default:
                    break
                }
            }
        }

        let resetObserver = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stopMonitoring()
                if self.desiredActive && !self.isInterrupted {
                    self.startMonitoring()
                }
            }
        }

        notificationObservers = [routeObserver, interruptionObserver, resetObserver]
    }

    private func handleObservedVolume(_ volume: Float) {
        let now = ProcessInfo.processInfo.systemUptime
        let result = tracker.handleObservedVolume(volume, now: now)
        if let resetVolume = result.resetVolume, let view = volumeView {
            applyVolume(resetVolume, to: view, generation: generation)
        }
        if let key = result.mediaKey, let sessionID = activeSessionID {
            onMediaKey?(sessionID, key)
        }
    }

    private func applyVolume(_ value: Float, to view: MPVolumeView, generation currentGeneration: UInt64) {
        if let slider = Self.volumeSlider(in: view) {
            slider.setValue(value, animated: false)
            return
        }
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.generation == currentGeneration else { return }
            Self.volumeSlider(in: view)?.setValue(value, animated: false)
        }
    }

    private static func volumeSlider(in view: MPVolumeView) -> UISlider? {
        view.subviews.compactMap { $0 as? UISlider }.first
    }
}

/// Zero-overhead hidden UIKit anchor hosting the offscreen `MPVolumeView` only while active.
struct HardwareVolumeBridgeView: UIViewRepresentable {
    let controller: HardwareVolumeController

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        controller.attach(containerView: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        controller.attach(containerView: uiView)
    }
}
