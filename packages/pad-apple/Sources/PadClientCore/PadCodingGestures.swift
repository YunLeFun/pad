/// Optional pointer-mode shortcuts. Hold actions commit on lift to allow cancellation.
public struct PadCodingGestures: Sendable {
    private var lastThreeFingerTap: Double?

    public init() {}

    public mutating func finish(
        count: Int, duration: Double, time: Double, travel: Double, tipOffset: Double? = nil
    ) -> String? {
        let previous = lastThreeFingerTap
        lastThreeFingerTap = nil
        guard travel < 5, duration >= 0, duration < 1.5 else { return nil }
        switch count {
        case 2:
            guard let tipOffset, abs(tipOffset) >= 12, duration < 0.28 else { return nil }
            return tipOffset > 0 ? "tab" : "shift-tab"
        case 3:
            if duration >= 0.36 { return "return" }
            if let previous, time > previous, time - previous <= 0.45 { return "undo-voice" }
            lastThreeFingerTap = time
            return nil
        case 4:
            return duration >= 0.36 ? "escape" : "voice-f6"
        case 5:
            return duration < 0.3 ? "backspace" : nil
        default:
            return nil
        }
    }
}
