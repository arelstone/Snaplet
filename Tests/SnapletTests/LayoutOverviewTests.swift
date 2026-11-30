import AppKit
import Carbon.HIToolbox
import Testing
@testable import Snaplet

struct LayoutOverviewTests {
    @Test func overviewMapPreservesNestedTilePositionsAndAspectRatio() {
        let bounds = CGRect(x: 100, y: 40, width: 1000, height: 500)
        let left = UUID()
        let upper = UUID()
        let lower = UUID()
        let layout = DockedLayout.window(left)
            .inserting(upper, at: .right)
            .inserting(lower, beside: upper, at: .bottom)
        let overview = LayoutOverview(bounds: bounds, tiles: [])
        let size = CGSize(width: 600, height: 600)

        #expect(layout.placements(in: bounds).map { overview.mapFrame($0.frame, in: size) } == [
            CGRect(x: 0, y: 150, width: 300, height: 300),
            CGRect(x: 300, y: 150, width: 300, height: 150),
            CGRect(x: 300, y: 300, width: 300, height: 150)
        ])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPLET_RUN_PANEL_SMOKE_TEST"] == "1"))
    @MainActor
    func overviewShortcutOpensAndClosesThePanelOnThePrimaryDisplay() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let screen = try #require(NSScreen.screens.first)
        let bounds = WindowGeometry.flip(screen.visibleFrame, primaryScreenHeight: screen.frame.height)
        let tile = LayoutOverview.Tile(id: UUID(), frame: bounds, appName: "Finder", title: nil, icon: nil)
        let overview = LayoutOverview(bounds: bounds, tiles: [tile])
        let panel = LayoutOverviewPanel()
        let shortcut = OverviewShortcut {
            if panel.isVisible {
                panel.close()
            } else {
                panel.show(overview, on: screen)
            }
        }
        defer {
            shortcut.stop()
            panel.close()
        }

        try #require(shortcut.start())
        var hotKeyEvent: EventRef?
        try #require(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                                 GetCurrentEventTime(), EventAttributes(kEventAttributeNone), &hotKeyEvent) == noErr)
        let event = try #require(hotKeyEvent)
        defer { ReleaseEvent(event) }
        var id = EventHotKeyID(signature: 0x534E4150, id: 1)
        try #require(SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id) == noErr)

        #expect(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr)
        #expect(panel.isVisible)
        let window = try #require(app.windows.first { $0.title == "Layout Overview" && $0.isVisible })
        #expect(screen.visibleFrame.contains(window.frame))
        #expect(window.styleMask.contains(.nonactivatingPanel))

        #expect(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr)
        #expect(!panel.isVisible)

        #expect(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr)
        #expect(panel.isVisible)
        window.cancelOperation(nil)
        #expect(!panel.isVisible)
    }
}
