import CoreGraphics
import Foundation
import Testing
import PadClientCore
import PadProtocol

@Test(arguments: [60, 120, 240])
func constantSpeedMotion(rate: Int) {
    var motion = PointerMotion(start: .zero, timestamp: 0)
    var total = 0.0
    for i in 1...rate {
        let t = Double(i) / Double(rate)
        motion.append(CGPoint(x: 1080 * t, y: 0), timestamp: t)
        if case let .pointerDelta(dx, _) = motion.takeDelta() { total += dx }
    }
    #expect(abs(total - 2187) < 0.00001)
    #expect(motion.takeDelta() == nil)
}

@Test func retainsFineMotion() {
    var motion = PointerMotion(start: .zero, timestamp: 0)
    motion.append(CGPoint(x: 0.05, y: 0), timestamp: 0.01)
    #expect(motion.takeDelta() == nil)
    motion.append(CGPoint(x: 0.1, y: 0), timestamp: 0.02)
    #expect(motion.takeDelta() != nil)
}
