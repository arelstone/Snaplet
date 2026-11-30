import Foundation
import Testing
@testable import Snaplet

struct DockedLayoutTests {
    @Test func focusingANestedSplitProjectsOnlyItsWindowsOntoTheDisplay() throws {
        let left = UUID()
        let upper = UUID()
        let lower = UUID()
        let bounds = CGRect(x: 0, y: 25, width: 900, height: 600)
        let detail = DockedLayout.split(horizontal: false, ratio: 0.6, .window(upper), .window(lower))
        let layout = DockedLayout.split(horizontal: true, .window(left), detail)
        let group = try #require(layout.enclosingSplit(for: lower))

        #expect(group.placements(in: bounds).map(\.id) == [upper, lower])
        #expect(group.placements(in: bounds).map(\.frame) == [
            CGRect(x: 0, y: 25, width: 900, height: 360),
            CGRect(x: 0, y: 385, width: 900, height: 240)
        ])
        #expect(layout.placements(in: bounds).first?.frame == CGRect(x: 0, y: 25, width: 450, height: 600))
        #expect(layout.enclosingSplit(for: left) == layout)
        #expect(layout.enclosingSplit(for: UUID()) == nil)
    }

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

    @Test func displayEdgesDockAtTheRootAndTheInteriorStaysFloating() {
        let original = UUID()
        let dragged = UUID()
        let bounds = CGRect(x: 0, y: 25, width: 800, height: 600)
        let display = CGRect(x: 0, y: 0, width: 800, height: 700)
        let layout = DockedLayout.window(original)
        #expect(DockedLayout.layoutForDrop(dragged, at: CGPoint(x: 790, y: 300),
                                          display: display, within: bounds, from: layout)
                == .split(horizontal: true, .window(original), .window(dragged)))
        #expect(DockedLayout.layoutForDrop(dragged, at: CGPoint(x: 10, y: 300),
                                          display: display, within: bounds, from: nil) == .window(dragged))
        #expect(DockedLayout.layoutForDrop(dragged, at: CGPoint(x: 400, y: 300),
                                          display: display, within: bounds, from: layout) == nil)
        #expect(DockedLayout.layoutForDrop(dragged, at: CGPoint(x: -4, y: 300),
                                          display: display, within: bounds, from: layout) == nil)
        let bottom = DockedLayout.layoutForDrop(dragged, at: CGPoint(x: 400, y: 691),
                                               display: display, within: bounds, from: layout)
        #expect(bottom?.placements(in: bounds).first { $0.id == dragged }?.frame
                == CGRect(x: 0, y: 325, width: 800, height: 300))
    }

    @Test func anInternalEdgePreviewsATileMoveWithoutDuplicatingIt() {
        let first = UUID()
        let dragged = UUID()
        let anchor = UUID()
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 600)
        let layout = DockedLayout.window(first)
            .inserting(dragged, beside: first, at: .right)
            .inserting(anchor, beside: dragged, at: .bottom)
        let next = DockedLayout.layoutForDrop(dragged, at: CGPoint(x: 540, y: 305),
                                            display: bounds, within: bounds, from: layout)
        #expect(next == .split(horizontal: true, .window(first),
                               .split(horizontal: false, .window(dragged), .window(anchor))))
        #expect(next?.placements(in: bounds).filter { $0.id == dragged }.count == 1)
    }

    @Test func aFloatingWindowDocksOnlyAtAPreviewedEdge() {
        let existing = UUID()
        let dragged = UUID()
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 600)
        let layout = DockedLayout.window(existing)
        #expect(DockedLayout.drop(dragged, at: CGPoint(x: 890, y: 300), display: bounds,
                                  within: bounds, from: layout)
                == .dock(.split(horizontal: true, .window(existing), .window(dragged))))
        #expect(DockedLayout.drop(dragged, at: CGPoint(x: 450, y: 300), display: bounds,
                                  within: bounds, from: layout) == nil)
    }

    @Test func aManagedWindowCanMoveToAnotherEdgeOrFloat() {
        let existing = UUID()
        let dragged = UUID()
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 600)
        let layout = DockedLayout.window(existing).inserting(dragged, at: .right)
        #expect(DockedLayout.drop(dragged, at: CGPoint(x: 10, y: 300), display: bounds,
                                  within: bounds, from: layout)
                == .dock(.split(horizontal: true, .window(dragged), .window(existing))))
        #expect(DockedLayout.drop(dragged, at: CGPoint(x: 450, y: 300), display: bounds,
                                  within: bounds, from: layout) == .float(.window(existing)))
        #expect(DockedLayout.drop(dragged, at: CGPoint(x: 950, y: 300), display: bounds,
                                  within: bounds, from: .window(dragged)) == .float(nil))
    }

    @Test func movingANestedDividerLeavesTheOtherBranchInPlace() throws {
        let left = UUID()
        let upper = UUID()
        let lower = UUID()
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 600)
        let layout = DockedLayout.window(left)
            .inserting(upper, at: .right)
            .inserting(lower, beside: upper, at: .bottom)
        let divider = try #require(layout.dividers(in: bounds).first { $0.path == [.second] })
        #expect(divider.frame == CGRect(x: 450, y: 300, width: 450, height: 0))
        let next = layout.resizingDivider(at: divider.path[...], to: CGPoint(x: 500, y: 410), within: bounds)
        #expect(next.placements(in: bounds).map(\.frame) == [
            CGRect(x: 0, y: 0, width: 450, height: 600),
            CGRect(x: 450, y: 0, width: 450, height: 410),
            CGRect(x: 450, y: 410, width: 450, height: 190)
        ])
    }

    @Test func resizedBoundsRespectTheMinimumSizeOfNestedTiles() {
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 600)
        let first = UUID()
        let second = UUID()
        let last = UUID()
        let narrowBranch = DockedLayout.split(horizontal: true, ratio: 0.25, .window(first), .window(second))
        let layout = DockedLayout.split(horizontal: true, narrowBranch, .window(last))
        let next = layout.resizingDivider(at: [], to: CGPoint(x: 50, y: 0), within: bounds)
        #expect(next.placements(in: bounds).map(\.frame.width) == [80, 240, 580])
        let opposite = next.resizingDivider(at: [], to: CGPoint(x: 899, y: 0), within: bounds)
        #expect(opposite.placements(in: bounds).map(\.frame.width) == [205, 615, 80])
    }

    @Test func twoFloatingWindowsCanFormAVerticalSplit() {
        let dragged = UUID()
        let anchor = UUID()
        let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
        let bounds = CGRect(x: 0, y: 25, width: 900, height: 600)
        let point = CGPoint(x: 300, y: 190)
        #expect(DockEdge.floatingTarget(at: point, in: frame) == .top)
        #expect(DockEdge.floatingTarget(at: CGPoint(x: 300, y: 350), in: frame) == nil)
        #expect(DockEdge.floatingTarget(at: CGPoint(x: 550, y: 200), in: frame) == nil)

        let layout = DockedLayout.dockingPair(dragged, with: anchor, at: .top,
                                             near: point, within: bounds, from: nil)
        #expect(layout.placements(in: bounds).map(\.frame) == [
            CGRect(x: 0, y: 25, width: 900, height: 300),
            CGRect(x: 0, y: 325, width: 900, height: 300)
        ])
        #expect(layout.placements(in: bounds).map(\.id) == [dragged, anchor])
    }

    @Test func aFloatingPairKeepsAnUnrelatedExistingTileInPlace() {
        let first = UUID()
        let other = UUID()
        let dragged = UUID()
        let anchor = UUID()
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let current = DockedLayout.window(first).inserting(other, at: .right)
        let next = DockedLayout.dockingPair(dragged, with: anchor, at: .top,
                                           near: CGPoint(x: 900, y: 400), within: bounds, from: current)
        #expect(next.placements(in: bounds).map(\.id) == [first, dragged, anchor, other])
        #expect(next.placements(in: bounds).first?.frame == CGRect(x: 0, y: 0, width: 600, height: 800))
    }
}
