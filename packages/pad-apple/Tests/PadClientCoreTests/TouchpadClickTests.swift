import Testing
import PadClientCore
import PadProtocol

@Test func stationaryChordClicksOnce() {
    for lifting in [true, false] {
        var chord = PadTouchpadClick()
        chord.begin(count: 2, travel: 1, elapsed: 0.04)
        let button = chord.resolve(travel: 2, elapsed: 0.22, lifting: lifting)
        #expect(button == .right)
        let repeated = chord.resolve(travel: 2, elapsed: 0.24, lifting: true)
        #expect(repeated == nil)
    }
}

@Test func chordExcludesScrollAndLateFinger() {
    for (travel, delay) in [(5.0, 0.01), (0, 0.18)] {
        var chord = PadTouchpadClick()
        chord.begin(count: 2, travel: 0, elapsed: delay)
        let button = chord.resolve(travel: travel, elapsed: 0.2, lifting: true)
        #expect(button == nil)
    }
    var chord = PadTouchpadClick()
    chord.begin(count: 2, travel: 0, elapsed: 0)
    chord.begin(count: 3, travel: 0, elapsed: 0.05)
    let button = chord.resolve(travel: 1, elapsed: 0.2, lifting: true)
    #expect(button == .middle)
}

@Test func codingShortcutsRespectMovementAndFingerCount() {
    var gestures = PadCodingGestures()
    func lift(_ count: Int, _ duration: Double, _ time: Double, travel: Double = 0, offset: Double? = nil) -> String? {
        gestures.finish(count: count, duration: duration, time: time, travel: travel, tipOffset: offset)
    }
    #expect(lift(2, 0.08, 1) == nil)
    #expect(lift(2, 0.08, 2, offset: 30) == "tab")
    #expect(lift(2, 0.08, 3, offset: -30) == "shift-tab")
    #expect(lift(3, 0.1, 4) == nil)
    #expect(lift(3, 0.1, 4.3) == "undo-voice")
    #expect(lift(3, 0.45, 5) == "return")
    #expect(lift(3, 0.5, 6, travel: 9) == nil)
    #expect(lift(4, 0.1, 7) == "voice-f6")
    #expect(lift(4, 0.45, 8) == "escape")
    #expect(lift(5, 0.1, 9) == "backspace")
}
