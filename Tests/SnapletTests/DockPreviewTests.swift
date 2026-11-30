import AppKit
import Testing
@testable import Snaplet

struct DockPreviewTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPLET_RUN_PANEL_SMOKE_TEST"] == "1"))
    @MainActor
    func displayAndTilePreviewsUpdateAndClearWithoutTakingFocus() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let screen = try #require(NSScreen.screens.first)
        let display = WindowGeometry.flip(screen.frame, primaryScreenHeight: screen.frame.height)
        let bounds = WindowGeometry.flip(screen.visibleFrame, primaryScreenHeight: screen.frame.height)
        let dragged = UUID()
        let first = UUID()
        let layout = DockedLayout.window(first).inserting(UUID(), beside: first, at: .right)
        let preview = DockPreview()
        defer { preview.show(nil) }

        func show(at point: CGPoint) -> CGRect? {
            let next = DockedLayout.layoutForDrop(dragged, at: point, display: display, within: bounds, from: layout)
            let frame = next?.placements(in: bounds).first { $0.id == dragged }?.frame
            preview.show(frame)
            return frame
        }

        func panelFrame(for tile: CGRect) -> CGRect {
            WindowGeometry.flip(tile, primaryScreenHeight: screen.frame.height).insetBy(dx: 5, dy: 5)
        }

        let screenEdge = CGPoint(x: display.minX + 8, y: display.midY)
        let edgeFrame = try #require(show(at: screenEdge))
        let panel = try #require(app.windows.first { $0 is NSPanel && $0.ignoresMouseEvents })
        #expect(panel.isVisible)
        #expect(!panel.isKeyWindow)
        #expect(panel.frame == panelFrame(for: edgeFrame))

        let tileEdge = CGPoint(x: bounds.midX + 8, y: bounds.midY)
        let tileFrame = try #require(show(at: tileEdge))
        #expect(tileFrame != edgeFrame)
        #expect(panel.isVisible)
        #expect(panel.frame == panelFrame(for: tileFrame))

        let interior = CGPoint(x: bounds.minX + bounds.width / 4, y: bounds.midY)
        #expect(show(at: interior) == nil)
        #expect(!panel.isVisible)

        #expect(show(at: screenEdge) != nil)
        #expect(panel.isVisible)
        preview.show(nil)
        #expect(!panel.isVisible)
        #expect(!panel.isKeyWindow)
    }
}
