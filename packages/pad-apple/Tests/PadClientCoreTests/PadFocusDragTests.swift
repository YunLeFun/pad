import PadClientCore
import Testing

@Test func focusDragCarriesDistanceAcrossSamples() {
    var drag = PadFocusDrag()
    #expect(drag.update(dx: 17, dy: 2).isEmpty)
    #expect(drag.update(dx: 21, dy: 2) == [.right])
    #expect(drag.update(dx: 53, dy: 3).isEmpty)
    #expect(drag.update(dx: 90, dy: 4) == [.right, .right])
    #expect(drag.update(dx: 90, dy: 4).isEmpty)
}

@Test func focusDragReversesWithoutPayingOffResidualTravel() {
    var drag = PadFocusDrag()
    #expect(drag.update(dx: -50, dy: 0) == [.left])
    #expect(drag.update(dx: -32, dy: 0) == [.right])
}

@Test func focusDragDropsDiagonalDriftAndAllowsTurns() {
    var drag = PadFocusDrag()
    #expect(drag.update(dx: 16, dy: -22) == [.up])
    #expect(drag.update(dx: 19, dy: -22).isEmpty)
    #expect(drag.update(dx: 34, dy: -22) == [.right])
    #expect(drag.update(dx: 34, dy: 32) == [.down, .down])
}

@Test func focusDragTurnsBeforeCompletingARepeat() {
    var drag = PadFocusDrag()
    #expect(drag.update(dx: 52, dy: 0) == [.right])
    #expect(drag.update(dx: 52, dy: 18) == [.down])
}
