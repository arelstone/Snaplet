import Foundation
import Testing
@testable import Snaplet

struct WindowDragTests {
    private let frame = CGRect(x: 100, y: 100, width: 500, height: 400)
    private let pointer = CGPoint(x: 240, y: 118)

    @Test func dragBeginsMovesAndEndsAsTheWindowFollowsThePointer() {
        var drag = WindowDrag(frame: frame, pointer: pointer)
        #expect(drag.update(frame: frame.offsetBy(dx: 3, dy: 2), pointer: CGPoint(x: 243, y: 120)) == nil)
        #expect(drag.update(frame: frame.offsetBy(dx: 12, dy: -4), pointer: CGPoint(x: 252, y: 114)) == .began)
        #expect(drag.update(frame: frame.offsetBy(dx: 20, dy: -8), pointer: CGPoint(x: 260, y: 110)) == .moved)
        #expect(drag.update(frame: frame.offsetBy(dx: 20, dy: -8), pointer: CGPoint(x: 260, y: 110)) == nil)
        #expect(drag.finish() == .ended)
    }

    @Test func clicksContentDragsAndUnrelatedPlacementsAreIgnored() {
        var drag = WindowDrag(frame: frame, pointer: pointer)
        #expect(drag.update(frame: frame, pointer: pointer) == nil)
        #expect(drag.update(frame: frame, pointer: CGPoint(x: 260, y: 118)) == nil)
        #expect(drag.update(frame: frame.offsetBy(dx: 100, dy: 100), pointer: CGPoint(x: 260, y: 118)) == nil)
        #expect(drag.finish() == nil)
    }

    @Test func resizingIsIgnoredAndLosingTheWindowCancelsAnActiveDrag() {
        var drag = WindowDrag(frame: frame, pointer: pointer)
        #expect(drag.update(frame: frame.insetBy(dx: -10, dy: 0), pointer: CGPoint(x: 230, y: 118)) == nil)
        #expect(drag.update(frame: frame.offsetBy(dx: 10, dy: 0), pointer: CGPoint(x: 250, y: 118)) == .began)
        #expect(drag.update(frame: nil, pointer: CGPoint(x: 250, y: 118)) == .cancelled)
    }

    @Test func nativeCancellationRestoresTheOriginWhileThePointerIsStillAway() {
        var drag = WindowDrag(frame: frame, pointer: pointer)
        #expect(drag.update(frame: frame.offsetBy(dx: 40, dy: 0),
                            pointer: CGPoint(x: 280, y: 118)) == .began)
        #expect(drag.update(frame: frame, pointer: CGPoint(x: 280, y: 118)) == .cancelled)
    }

    @Test func nativeTilingOnReleaseDoesNotCancelAnActiveDrag() {
        let drop = CGPoint(x: 280, y: 118)
        let resized = frame.offsetBy(dx: 40, dy: 0).insetBy(dx: -10, dy: 0)
        var drag = WindowDrag(frame: frame, pointer: pointer)
        #expect(drag.update(frame: resized, pointer: drop, released: true) == nil)
        #expect(drag.finish() == nil)
        #expect(drag.update(frame: frame.offsetBy(dx: 40, dy: 0), pointer: drop) == .began)
        #expect(drag.update(frame: resized, pointer: drop, released: true) == nil)
        #expect(drag.finish() == .ended)
    }

    @Test func restoringTheFloatingSizeKeepsTheDragActive() {
        var drag = WindowDrag(frame: frame, pointer: pointer)
        let moved = CGPoint(x: 280, y: 118)
        #expect(drag.update(frame: frame.offsetBy(dx: 40, dy: 0), pointer: moved) == .began)
        let floated = CGRect(x: 130, y: 100, width: 380, height: 260)
        drag.acceptFloatingSize(floated.size)
        #expect(drag.update(frame: floated, pointer: moved) == .moved)
        #expect(drag.update(frame: floated.offsetBy(dx: 20, dy: 0),
                            pointer: CGPoint(x: 300, y: 118), released: true) == .moved)
        #expect(drag.finish() == .ended)
    }
}
