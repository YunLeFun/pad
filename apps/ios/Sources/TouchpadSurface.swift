import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

enum PadTouchpadMode: String, CaseIterable {
    case pointer, caret, focus

    // An isolated I-beam avoids the letter prefix of the system text cursor symbol.
    @MainActor static let insertionCursor: UIImage = {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18)).image { _ in
            let stroke = UIBezierPath()
            stroke.lineWidth = 1.8
            stroke.lineCapStyle = .round
            stroke.lineJoinStyle = .round
            stroke.move(to: CGPoint(x: 9, y: 3))
            stroke.addLine(to: CGPoint(x: 9, y: 15))
            for y: CGFloat in [2, 16] {
                let center = CGPoint(x: 9, y: y == 2 ? 3 : 15)
                stroke.move(to: CGPoint(x: 6, y: y))
                stroke.addLine(to: center)
                stroke.addLine(to: CGPoint(x: 12, y: y))
            }
            for side: CGFloat in [-1, 1] {
                stroke.move(to: CGPoint(x: 9 + side * 5, y: 6.5))
                stroke.addLine(to: CGPoint(x: 9 + side * 7.5, y: 9))
                stroke.addLine(to: CGPoint(x: 9 + side * 5, y: 11.5))
            }
            stroke.stroke()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }()
}

/// Lets explicit disconnects release held input while the old transport is still open.
@MainActor
final class TouchpadHandle {
    weak var view: TouchpadUIView?

    func reset() {
        view?.resetTransientState()
    }
}

struct TouchpadSurface: UIViewRepresentable {
    let mode: PadTouchpadMode
    let isCaretSelecting: Bool
    let naturalScroll: Bool
    var sessionID: UUID?
    var handle: TouchpadHandle?
    let codingGestures: Bool
    var showsHint: Bool = true
    var scrollInset: CGFloat = 0
    let onShortcut: (String) -> Void
    let dismissKeyboard: () -> Void
    let onCommand: (PadCommand) -> Void

    func makeUIView(context: Context) -> TouchpadUIView {
        let view = TouchpadUIView()
        handle?.view = view
        view.accessibilityIdentifier = "yunpad.touchpad"
        return view
    }

    func updateUIView(_ view: TouchpadUIView, context: Context) {
        if view.mode != mode || view.sessionID != sessionID || view.naturalScroll != naturalScroll
            || view.codingGestures != codingGestures {
            // Release through the previous session's callback before rebinding.
            view.resetTransientState()
        }
        view.sessionID = sessionID
        view.mode = mode
        view.isCaretSelecting = isCaretSelecting
        view.naturalScroll = naturalScroll
        view.codingGestures = codingGestures
        view.showsHint = showsHint
        view.scrollInset = scrollInset
        view.onShortcut = onShortcut
        view.dismissKeyboard = dismissKeyboard
        view.onCommand = onCommand
    }

    static func dismantleUIView(_ view: TouchpadUIView, coordinator: ()) {
        view.resetTransientState()
        view.onCommand = nil
        view.onShortcut = nil
        view.dismissKeyboard = nil
    }
}

@MainActor
private final class ScrollTarget {
    weak var view: TouchpadUIView?

    @objc func tick(_ link: CADisplayLink) {
        guard let view else { link.invalidate(); return }
        view.advanceScroll(link)
    }
}

@MainActor
final class TouchpadUIView: UIView {
    var onCommand: ((PadCommand) -> Void)?
    var sessionID: UUID?
    var naturalScroll = true
    var isCaretSelecting = false
    var mode = PadTouchpadMode.pointer {
        didSet { if oldValue != mode { updateHint() } }
    }

    private let hint = UIStackView()
    private let icon = UIImageView()
    private let caption = UILabel()
    private let guide = CAShapeLayer()
    var scrollInset: CGFloat = 0 {
        didSet { if scrollInset != oldValue { setNeedsLayout() } }
    }
    private typealias Edge = PadTouchpadKinematics.ScrollEdge
    private func scrollStrip(_ edge: Edge) -> Range<CGFloat> {
        PadTouchpadKinematics.scrollStrip(width: bounds.width, trailingInset: scrollInset, edge: edge)
    }
    private var edgeTouch: (edge: Edge, startY: CGFloat)?
    private let pointerHighlight = UIView()
    private let scrollHints = Dictionary(uniqueKeysWithValues: Edge.allCases.map { edge in
        let image = UIImage(systemName: "chevron.up.chevron.down",
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        let view = UIImageView(image: image)
        view.contentMode = .center
        view.tintColor = .tertiaryLabel
        view.isAccessibilityElement = false
        return (edge, view)
    })
    private let pulse = CALayer()
    private var fingers = Set<UITouch>()
    private var peakCount = 0
    var codingGestures = false {
        didSet { if codingGestures != oldValue { updateHint() } }
    }
    var showsHint = true {
        didSet { if showsHint != oldValue { updateHint() } }
    }
    var onShortcut: ((String) -> Void)?
    var dismissKeyboard: (() -> Void)?
    private var coding = PadCodingGestures()
    private var tip: UITouch?
    private var tipOffset: Double?
    private var chordStart: TimeInterval = 0
    private var chord = PadTouchpadClick()
    private var pressTask: Task<Void, Never>?
    private var chordClicked = false
    private var startTime: TimeInterval = 0
    private var lastTime: TimeInterval = 0
    private var lastPoint = CGPoint.zero
    private var travel: CGFloat = 0
    private var previousTap: (point: CGPoint, time: TimeInterval)?
    private var dragging = false
    private var scrubber = PadCaretScrubber()
    private var updateLink: AnyObject?
    private var scrolling = false
    private var velocity = CGPoint.zero
    private var remainder = CGPoint.zero
    private var inertia: CADisplayLink?
    private var lastFrame: TimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 28
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        for region in [pointerHighlight] + Array(scrollHints.values) {
            region.isUserInteractionEnabled = false
            region.layer.cornerCurve = .continuous
            region.layer.cornerRadius = 18
            addSubview(region)
        }
        layer.addSublayer(guide)
        pulse.bounds = CGRect(x: 0, y: 0, width: 38, height: 38)
        pulse.cornerRadius = 19
        pulse.borderWidth = 1.5
        pulse.opacity = 0
        layer.addSublayer(pulse)
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance) {
            (view: TouchpadUIView, _: UITraitCollection) in view.updateColors()
        }
        icon.tintColor = .secondaryLabel
        icon.preferredSymbolConfiguration = .init(pointSize: 26, weight: .light)
        caption.font = .preferredFont(forTextStyle: .caption1)
        caption.textColor = .secondaryLabel
        caption.adjustsFontForContentSizeCategory = true
        caption.numberOfLines = 2
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.75
        caption.textAlignment = .center
        hint.axis = .vertical
        hint.alignment = .center
        hint.spacing = 9
        hint.isUserInteractionEnabled = false
        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.addArrangedSubview(icon)
        hint.addArrangedSubview(caption)
        addSubview(hint)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor),
            hint.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -28),
        ])
        updateHint()
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func updateHint() {
        let caret = mode == .caret
        let focus = mode == .focus
        guide.isHidden = !showsHint || !caret
        hint.isHidden = !showsHint || focus || bounds.height < hint.bounds.height + 116
        setNeedsLayout()
        guard !focus else { return }
        icon.image = caret ? PadTouchpadMode.insertionCursor : UIImage(systemName: "hand.point.up.left")
        let extra = codingGestures ? "编程手势已开启" : "三指轻点中键"
        caption.text = caret ? "单指滑移光标 · 双指按词跳转" : "轻点左键 · 双击按住拖拽\n双指轻点右键 · 双指滚动 · \(extra)"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hint.isHidden = !showsHint || mode == .focus || bounds.height < hint.bounds.height + 116
        let left = scrollStrip(.left), right = scrollStrip(.right)
        func regionFrame(_ range: Range<CGFloat>) -> CGRect {
            CGRect(x: range.lowerBound + 2, y: 5, width: max(0, range.upperBound - range.lowerBound - 4),
                   height: max(0, bounds.height - 10))
        }
        pointerHighlight.frame = regionFrame(left.upperBound..<right.lowerBound)
        for (edge, view) in scrollHints {
            view.isHidden = mode != .pointer || !showsHint || scrollStrip(edge).isEmpty
            view.frame = regionFrame(scrollStrip(edge))
        }
        guard mode == .caret else { return }
        let path = UIBezierPath()
        let x = bounds.midX, y = bounds.midY
        for direction: CGFloat in [-1, 1] {
            path.move(to: CGPoint(x: x + direction * 30, y: y - 10))
            path.addLine(to: CGPoint(x: x + direction * (x - 24), y: y - 10))
            if y > 112 {
                path.move(to: CGPoint(x: x, y: y + direction * 44))
                path.addLine(to: CGPoint(x: x, y: y + direction * (y - 62)))
            }
        }
        guide.path = path.cgPath
        guide.lineWidth = 1 / max(1, traitCollection.displayScale)
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateColors()
        updateRegions()
    }

    private func updateColors() {
        let color = fingers.isEmpty ? UIColor.separator.withAlphaComponent(0.16) : tintColor.withAlphaComponent(0.5)
        layer.borderColor = color.resolvedColor(with: traitCollection).cgColor
        guide.strokeColor = tintColor.withAlphaComponent(0.35).resolvedColor(with: traitCollection).cgColor
    }

    private func updateRegions() {
        let touching = mode == .pointer && sessionID != nil && !fingers.isEmpty
        pointerHighlight.backgroundColor = touching && edgeTouch == nil ? tintColor.withAlphaComponent(0.06) : .clear
        for (edge, view) in scrollHints {
            let selected = touching && edgeTouch?.edge == edge
            view.tintColor = selected ? tintColor : .tertiaryLabel
            view.backgroundColor = touching ? tintColor.withAlphaComponent(selected ? 0.19 : 0.09) : .clear
        }
    }

    private func showClick(at point: CGPoint, secondary: Bool) {
        guard sessionID != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let color = secondary ? UIColor.systemIndigo : tintColor ?? .systemBlue
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulse.position = point
        pulse.borderColor = color.cgColor
        pulse.backgroundColor = color.withAlphaComponent(0.12).cgColor
        CATransaction.commit()
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.55
        scale.toValue = secondary ? 1.9 : 1.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.95
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.duration = 0.31
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.animations = [scale, fade]
        pulse.add(group, forKey: "click")
    }

    private func updateTracking() {
        updateColors()
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.16, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.updateRegions()
            self.hint.alpha = self.fingers.isEmpty ? 1 : 0
        }
    }

    private var centroid: CGPoint {
        let sum = fingers.reduce(CGPoint.zero) { result, touch in
            let p = touch.location(in: self)
            return CGPoint(x: result.x + p.x, y: result.y + p.y)
        }
        return CGPoint(x: sum.x / CGFloat(fingers.count), y: sum.y / CGFloat(fingers.count))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard mode != .focus else { return }
        stopScroll()
        let time = event?.timestamp ?? touches.first?.timestamp ?? 0
        if fingers.isEmpty {
            startTime = time
            travel = 0
            if #available(iOS 18, *), let screen = window?.screen, screen.maximumFramesPerSecond > 60 {
                let peak = Float(screen.maximumFramesPerSecond)
                let link = UIUpdateLink(view: self)
                link.preferredFrameRateRange = .init(minimum: 60, maximum: peak, preferred: peak)
                link.isEnabled = true
                updateLink = link
            }
        }
        tip = nil
        tipOffset = nil
        if codingGestures, mode == .pointer, fingers.count == 1, touches.count == 1,
           time - startTime >= 0.2, travel < 5, let second = touches.first {
            tip = second
            tipOffset = Double(second.location(in: self).x - lastPoint.x)
        }
        chordStart = time
        fingers.formUnion(touches)
        peakCount = max(peakCount, fingers.count)
        lastPoint = centroid
        lastTime = fingers.count == 1 ? fingers.first?.timestamp ?? time : time
        scrubber.reset()
        if fingers.count > 1 {
            if dragging { travel = .infinity }
            releaseButton()
        } else if mode == .pointer, let tap = previousTap, time - tap.time <= 0.28,
                  hypot(lastPoint.x - tap.point.x, lastPoint.y - tap.point.y) <= 28 {
            dragging = true
            onCommand?(.mouseButton(button: .left, isDown: true))
            startDragLeaseHeartbeat()
            HapticEngine.shared.play(.caretTick)
        }
        // Lock the route at touch-down. Crossing the strip never changes an active drag.
        edgeTouch = nil
        if mode == .pointer, peakCount == 1, !dragging,
           let edge = Edge.allCases.first(where: { scrollStrip($0).contains(lastPoint.x) }) {
            edgeTouch = (edge, lastPoint.y)
        }
        updateTracking()
        previousTap = nil
        pressTask?.cancel()
        if mode == .pointer, fingers.count >= 2 {
            chord.begin(count: fingers.count, travel: travel, elapsed: time - startTime)
            if fingers.count == 2 {
                pressTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(PadTouchpadClick.holdMilliseconds)) }
                    catch { return }
                    guard let self, self.fingers.count == 2 else { return }
                    self.resolveChord(lifting: false, time: CACurrentMediaTime())
                }
            }
        }
    }

    private func resolveChord(lifting: Bool, time: TimeInterval) {
        guard mode == .pointer, !scrolling, peakCount >= 2, fingers.count == peakCount,
              let button = chord.resolve(travel: travel, elapsed: time - startTime, lifting: lifting) else { return }
        chordClicked = true
        onCommand?(.mouseClick(button: button))
        showClick(at: centroid, secondary: true)
        HapticEngine.shared.play(.rightClick)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard mode != .focus else { return }
        guard !chordClicked, fingers.count == peakCount, !fingers.isDisjoint(with: touches) else { return }
        if fingers.count == 1, edgeTouch == nil, let finger = fingers.first {
            var total = CGPoint.zero
            for sample in event?.coalescedTouches(for: finger) ?? [finger] {
                let point = sample.location(in: self)
                let dx = point.x - lastPoint.x, dy = point.y - lastPoint.y
                let dt = sample.timestamp - lastTime
                lastPoint = point
                lastTime = sample.timestamp
                travel += hypot(dx, dy)
                if mode == .caret {
                    scrub(dx, dy, words: false)
                } else if let delta = PadTouchpadKinematics.pointerDelta(
                    rawDX: dx, rawDY: dy, dt: dt > 0 ? dt : 1.0 / 120.0, baseSensitivity: 1.45
                ) {
                    total.x += delta.dx
                    total.y += delta.dy
                }
            }
            if total != .zero { onCommand?(.pointerDelta(dx: total.x, dy: total.y)) }
        } else {
            let point = centroid
            let time = event?.timestamp ?? CACurrentMediaTime()
            let dx = point.x - lastPoint.x, dy = point.y - lastPoint.y
            let dt = time - lastTime
            lastPoint = point
            lastTime = time
            travel += hypot(dx, dy)
            if let edgeTouch {
                guard scrolling || abs(point.y - edgeTouch.startY) >= 5 else { return }
            } else if fingers.count != 2 {
                return
            }
            if mode == .caret {
                scrub(dx, dy, words: true)
            } else if travel >= 5 {
                if !scrolling {
                    scrolling = true
                    if edgeTouch != nil, sessionID != nil { HapticEngine.shared.play(.caretTick) }
                    onCommand?(.scrollDelta(dx: 0, dy: 0, phase: .began))
                }
                let horizontal = edgeTouch == nil ? dx : 0
                let scale = naturalScroll ? 1.4 : -1.4
                scroll(horizontal * scale, dy * scale)
                let duration = max(dt, 1.0 / 240)
                velocity.x = 0.7 * velocity.x + 0.3 * horizontal * scale / duration
                velocity.y = 0.7 * velocity.y + 0.3 * dy * scale / duration
            }
        }
    }

    private func scrub(_ dx: CGFloat, _ dy: CGFloat, words: Bool) {
        for command in scrubber.feed(dx: dx, dy: dy, isSelecting: isCaretSelecting, wordJump: words) {
            onCommand?(command)
            HapticEngine.shared.play(.caretTick)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger = touches.first(where: { fingers.contains($0) }) else { return }
        let time = event?.timestamp ?? finger.timestamp
        if peakCount == 1 {
            let end = finger.location(in: self)
            travel += hypot(end.x - lastPoint.x, end.y - lastPoint.y)
        }
        pressTask?.cancel()
        if codingGestures, mode == .pointer, fingers.count == peakCount {
            let offset = tip.flatMap { touches.contains($0) && touches.count == 1 ? tipOffset : nil }
            if let id = coding.finish(count: peakCount, duration: time - chordStart, time: time,
                                      travel: travel, tipOffset: offset) {
                chordClicked = true
                onShortcut?(id)
            }
        }
        if !codingGestures || peakCount == 2 { resolveChord(lifting: true, time: time) }
        let wasDragging = dragging
        releaseButton()
        fingers.subtract(touches)
        if scrolling, inertia == nil {
            if time - lastTime < 0.08, hypot(velocity.x, velocity.y) > 60 {
                startInertia()
            } else {
                stopScroll()
            }
        }
        guard fingers.isEmpty else { return }
        if peakCount == 1, !wasDragging, travel < 5, time - startTime < 0.25 {
            // A competing SwiftUI tap gesture can cancel UIKit touches before lift.
            if mode == .pointer {
                previousTap = (finger.location(in: self), time)
                onCommand?(.mouseClick(button: .left))
                showClick(at: finger.location(in: self), secondary: false)
                HapticEngine.shared.play(.click)
            }
            dismissKeyboard?()
        }
        endTracking()
    }

    private var dragLeaseTimer: Timer?

    private func startDragLeaseHeartbeat() {
        dragLeaseTimer?.invalidate()
        dragLeaseTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.dragging else { return }
                self.onCommand?(.mouseButton(button: .left, isDown: true))
            }
        }
    }

    private func releaseButton() {
        dragLeaseTimer?.invalidate()
        dragLeaseTimer = nil
        guard dragging else { return }
        dragging = false
        onCommand?(.mouseButton(button: .left, isDown: false))
    }

    private func endTracking() {
        fingers.removeAll()
        peakCount = 0
        edgeTouch = nil
        pressTask?.cancel()
        pressTask = nil
        tip = nil
        tipOffset = nil
        chord = PadTouchpadClick()
        chordClicked = false
        scrubber.reset()
        if #available(iOS 18, *) { (updateLink as? UIUpdateLink)?.isEnabled = false }
        updateLink = nil
        updateTracking()
    }

    func resetTransientState() {
        releaseButton()
        stopScroll()
        previousTap = nil
        coding = PadCodingGestures()
        endTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        resetTransientState()
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        if newSuperview == nil { resetTransientState() }
        super.willMove(toSuperview: newSuperview)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { resetTransientState() }
    }

    // Carry fractional pixels across samples because the host rounds each event.
    private func scroll(_ dx: CGFloat, _ dy: CGFloat) {
        remainder.x += dx
        remainder.y += dy
        let x = remainder.x.rounded(), y = remainder.y.rounded()
        remainder.x -= x
        remainder.y -= y
        if x != 0 || y != 0 { onCommand?(.scrollDelta(dx: x, dy: y, phase: .changed)) }
    }

    private func startInertia() {
        let target = ScrollTarget()
        target.view = self
        let link = CADisplayLink(target: target, selector: #selector(ScrollTarget.tick(_:)))
        lastFrame = CACurrentMediaTime()
        inertia = link
        link.add(to: .main, forMode: .common)
    }

    fileprivate func advanceScroll(_ link: CADisplayLink) {
        guard link === inertia else { return }
        let dt = min(max(link.targetTimestamp - lastFrame, 0), 0.05)
        lastFrame = link.targetTimestamp
        let decay = pow(0.92, dt * 60)
        scroll(velocity.x * dt, velocity.y * dt)
        velocity.x *= decay
        velocity.y *= decay
        if hypot(velocity.x, velocity.y) < 10 { stopScroll() }
    }

    private func stopScroll() {
        inertia?.invalidate()
        inertia = nil
        velocity = .zero
        remainder = .zero
        if scrolling {
            scrolling = false
            onCommand?(.scrollDelta(dx: 0, dy: 0, phase: .ended))
        }
    }
}
