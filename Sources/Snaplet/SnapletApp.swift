import AppKit
import Observation
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PresetStore()
    let controls = WindowControls()
    private let windowDragMonitor = WindowDragMonitor()
    private lazy var dividerPanels = DockDividerPanels(controls: controls)
    private let overviewPanel = LayoutOverviewPanel()
    private lazy var overviewShortcut = OverviewShortcut { [weak self] in self?.toggleOverview() }
    private var manager: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        windowDragMonitor.start(controls: controls)
        observeDividers()
        overviewShortcut.start()
        if !controls.hasAccessibility { showManager() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowDragMonitor.stop()
        overviewShortcut.stop()
        overviewPanel.close()
        dividerPanels.show([])
        controls.floatAllWindows()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard controls.isWorkspaceFocused else { return .terminateNow }
        Task { @MainActor in
            _ = await controls.restoreWorkspace()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        dividerPanels.show(controls.activeDividers)
    }

    private func observeDividers() {
        withObservationTracking {
            dividerPanels.show(controls.activeDividers)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeDividers() }
        }
    }

    func toggleOverview() {
        if overviewPanel.isVisible {
            overviewPanel.close()
        } else if let screen = NSScreen.screens.first {
            let bounds = WindowGeometry.flip(screen.visibleFrame, primaryScreenHeight: screen.frame.height)
            overviewPanel.show(controls.layoutOverview(in: bounds), on: screen) { [weak self] target in
                guard let self else { return nil }
                guard await controls.restoreWorkspace() else { return controls.status }
                if controls.focusWorkspace(target, in: bounds) {
                    overviewPanel.close()
                    return nil
                }
                let error = controls.status
                guard await controls.restoreWorkspace() else { return controls.status }
                return error
            }
        }
    }

    func showManager() {
        if manager == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 580, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Snaplet"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ContentView(store: store, controls: controls))
            window.center()
            manager = window
        }
        manager?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showManager()
        return true
    }
}

@main
struct SnapletApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Snaplet", systemImage: "rectangle.3.group") {
            MenuPalette(store: delegate.store, controls: delegate.controls,
                        showOverview: delegate.toggleOverview, showManager: delegate.showManager)
        }
        .menuBarExtraStyle(.window)

    }
}
