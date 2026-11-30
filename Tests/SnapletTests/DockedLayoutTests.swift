import Foundation
import Testing
@testable import Snaplet

struct DockedLayoutTests {
    @Test(arguments: DockEdge.allCases)
    func insertAtEachEdge(_ edge: DockEdge) {
        let anchor = UUID()
        let inserted = UUID()
        let bounds = CGRect(x: 10, y: 20, width: 100, height: 80)
        let layout = DockedLayout.window(anchor).inserting(inserted, beside: anchor, at: edge)
        let insertedFrame = layout.placements(in: bounds).first { $0.id == inserted }?.frame
        let expected: CGRect
        switch edge {
        case .left: expected = CGRect(x: 10, y: 20, width: 50, height: 80)
        case .right: expected = CGRect(x: 60, y: 20, width: 50, height: 80)
        case .top: expected = CGRect(x: 10, y: 20, width: 100, height: 40)
        case .bottom: expected = CGRect(x: 10, y: 60, width: 100, height: 40)
        }
        #expect(insertedFrame == expected)
    }

    @Test func nestedPlacementsCoverTheDisplayWithoutOverlap() {
        let first = UUID()
        let second = UUID()
        let third = UUID()
        let fourth = UUID()
        let bounds = CGRect(x: 10, y: 20, width: 101, height: 81)
        let layout = DockedLayout.window(first)
            .inserting(second, beside: first, at: .right)
            .inserting(third, beside: second, at: .bottom)
            .inserting(fourth, beside: first, at: .top)
        let placements = layout.placements(in: bounds)
        #expect(placements.map(\.id) == [fourth, first, second, third])
        #expect(placements.map(\.frame) == [
            CGRect(x: 10, y: 20, width: 50, height: 40),
            CGRect(x: 10, y: 60, width: 50, height: 41),
            CGRect(x: 60, y: 20, width: 51, height: 40),
            CGRect(x: 60, y: 60, width: 51, height: 41)
        ])
    }

    @Test func removingWindowsCollapsesOnlyTheirSplit() {
        let first = UUID()
        let second = UUID()
        let third = UUID()
        let layout = DockedLayout.window(first)
            .inserting(second, beside: first, at: .right)
            .inserting(third, beside: second, at: .bottom)
        let remaining = layout.removing(second)
        #expect(remaining == .split(horizontal: true, .window(first), .window(third)))
        #expect(remaining?.removing(first) == .window(third))
        #expect(remaining?.removing(first)?.removing(third) == nil)
    }
}
