import AppKit
import ApplicationServices
import Observation
import OSLog

@MainActor
@Observable
final class WindowControls {
    private struct DockedWindow {
        let id = UUID()
        let element: AXUIElement
        let floatingFrame: CGRect
    }

    private struct DropPlan {
        let drop: DockedLayout.Drop
        let bounds: CGRect
        var newAnchor: DockedWindow?
    }

    private struct FocusSnapshot {
        struct Window {
            let docked: DockedWindow
            let frame: CGRect
            let wasMinimized: Bool
        }

        let id = UUID()
        let windows: [Window]
        let activeApp: NSRunningApplication?
    }

    private(set) var hasAccessibility = AXIsProcessTrusted()
    private(set) var targetName = "Select a window in another app"
    private(set) var hasTarget = false
    private(set) var status = ""
    private var target: AXUIElement?
    private var lastApplication: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?
    private var history: [(window: AXUIElement, frame: CGRect)] = []
    private var dockedLayout: DockedLayout?
    private var dockedWindows: [DockedWindow] = []
    private var focusSnapshot: FocusSnapshot?
    private var visibleDropTargets: [WindowController.VisibleWindow] = []
    private var resolvedDropTarget: (index: Int, window: DockedWindow?)?
    private let dragLogger = Logger(subsystem: "local.snaplet.app", category: "WindowDrag")
    private let focusLogger = Logger(subsystem: "local.snaplet.app", category: "WorkspaceFocus")
    @ObservationIgnored private var workspaceRestoration: Task<Bool, Never>?

    var hasDockedWindows: Bool { !dockedWindows.isEmpty }
    var isWorkspaceFocused: Bool { focusSnapshot != nil }
    var targetIsDocked: Bool {
        guard let target else { return false }
        return dockedWindows.contains { CFEqual($0.element, target) }
    }

    init() {
        rememberActiveApplication()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rememberActiveApplication() }
        }
    }

    func refreshPermission() {
        hasAccessibility = AXIsProcessTrusted()
        if !hasAccessibility {
            target = nil
            hasTarget = false
        }
    }

    func selectFrontmostWindow() {
        refreshPermission()
        rememberActiveApplication()
        guard hasAccessibility, let app = lastApplication, !app.isTerminated else {
            target = nil
            hasTarget = false
            return
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.2)
        guard let window = Self.element(root, attribute: kAXFocusedWindowAttribute)
                ?? Self.element(root, attribute: kAXMainWindowAttribute) else {
            target = nil
            hasTarget = false
            targetName = "No available window"
            return
        }
        select(window: window, appName: app.localizedName ?? "Window")
    }

    private func select(window: AXUIElement, appName: String) {
        target = window
        hasTarget = true
        targetName = appName
        status = ""
        AXUIElementSetMessagingTimeout(window, 0.2)
    }

    func perform(_ action: WindowAction) {
        refreshPermission()
        guard hasAccessibility else {
            status = "Enable Accessibility access in System Settings."
            return
        }
        guard returnToLayout() else { return }
        guard let window = target, let current = Self.frame(of: window) else {
            hasTarget = false
            status = "The selected window is no longer available."
            return
        }
        guard !targetIsDocked else {
            status = "Float this window to use individual placement actions."
            return
        }
        if action == .fullScreen {
            guard let button = Self.element(window, attribute: kAXFullScreenButtonAttribute),
                  AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                status = "This window does not support full screen."
                return
            }
            status = "Toggled full screen."
            return
        }

        let next: CGRect
        if action == .revert {
            guard let saved = history.first(where: { CFEqual($0.window, window) }) else {
                status = "No previous position for this window."
                return
            }
            next = saved.frame
        } else {
            let screens = NSScreen.screens
            guard let primary = screens.first else { return }
            let bounds = screens.map { WindowGeometry.flip($0.visibleFrame, primaryScreenHeight: primary.frame.height) }
            guard let index = bounds.indices.max(by: {
                Self.intersectionArea(current, bounds[$0]) < Self.intersectionArea(current, bounds[$1])
            }) else { return }
            if action == .previousDisplay || action == .nextDisplay {
                guard bounds.count > 1 else {
                    status = "Connect another display to move this window."
                    return
                }
                let offset = action == .nextDisplay ? 1 : bounds.count - 1
                next = WindowGeometry.transferred(current, from: bounds[index], to: bounds[(index + offset) % bounds.count])
            } else {
                guard let placed = WindowGeometry.placed(action, current: current, bounds: bounds[index]) else { return }
                next = placed
            }
        }
        // Remember even partial changes, so an app's size constraints can be undone.
        history.removeAll { CFEqual($0.window, window) }
        history.append((window: window, frame: current))
        if history.count > 30 { history.removeFirst() }
        Self.setFrame(next, on: window)
        guard let actual = Self.frame(of: window) else {
            status = "Could not read the resulting window position."
            return
        }
        status = Self.matches(actual, next) ? action.title : "This app limited the requested window size or position."
    }

    func dock(_ edge: DockEdge) {
        refreshPermission()
        guard hasAccessibility, returnToLayout(), let target, !targetIsDocked else { return }
        guard let current = Self.frame(of: target),
              Self.attribute(target, kAXSubroleAttribute) as? String == (kAXStandardWindowSubrole as String),
              Self.attribute(target, "AXFullScreen") as? Bool != true,
              Self.attribute(target, kAXMinimizedAttribute) as? Bool != true else {
            status = "Select a standard, visible window to dock."
            return
        }
        let screens = NSScreen.screens
        guard let primary = screens.first else { return }
        let bounds = WindowGeometry.flip(primary.visibleFrame, primaryScreenHeight: primary.frame.height)
        let primaryOverlap = Self.intersectionArea(current, bounds)
        guard primaryOverlap > 0, screens.dropFirst().allSatisfy({ screen in
            let other = WindowGeometry.flip(screen.visibleFrame, primaryScreenHeight: primary.frame.height)
            return primaryOverlap >= Self.intersectionArea(current, other)
        }) else {
            status = "Move the window to the main display to dock it."
            return
        }

        removeClosedDockedWindows()
        let window = DockedWindow(element: target, floatingFrame: current)
        let nextLayout: DockedLayout
        if let dockedLayout, let anchor = dockedWindows.last {
            nextLayout = dockedLayout.inserting(window.id, beside: anchor.id, at: edge)
        } else {
            nextLayout = .window(window.id)
        }
        let nextWindows = dockedWindows + [window]
        guard applyPlacements(placements(for: nextLayout, windows: nextWindows, within: bounds)) else { return }
        dockedLayout = nextLayout
        dockedWindows = nextWindows
        status = "Window docked."
    }

    func dropPreview(for element: AXUIElement, at point: CGPoint) -> CGRect? {
        guard !isWorkspaceFocused else { return nil }
        let id = dockedWindows.first { CFEqual($0.element, element) }?.id ?? UUID()
        guard let plan = dropPlan(for: id, excluding: element, at: point),
              case let .dock(layout) = plan.drop else { return nil }
        return layout.placements(in: plan.bounds).first { $0.id == id }?.frame
    }

    func prepareWindowDrag(of element: AXUIElement, frame: CGRect, initialFrame: CGRect) {
        removeClosedDockedWindows()
        resolvedDropTarget = nil
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        visibleDropTargets = WindowController.visibleWindows().filter { window in
            window.owner != pid || (!Self.matches(window.frame, frame) && !Self.matches(window.frame, initialFrame))
        }
    }

    func clearWindowDragTargets() {
        visibleDropTargets = []
        resolvedDropTarget = nil
    }

    func useFloatingDragSize(for element: AXUIElement, drag: WindowDrag, at point: CGPoint) -> CGSize? {
        guard let managed = dockedWindows.first(where: { CFEqual($0.element, element) }),
              let current = Self.frame(of: element),
              current.size != managed.floatingFrame.size else { return nil }

        var requestedSize = managed.floatingFrame.size
        guard let size = AXValueCreate(.cgSize, &requestedSize),
              AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, size) == .success,
              let resized = Self.frame(of: element), resized.size != current.size else { return nil }

        let target = WindowGeometry.floatingDragFrame(size: resized.size, at: point,
                                                       from: drag.initialFrame, grabPoint: drag.initialPointer)
        var origin = target.origin
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        }
        dragLogger.debug("Restored floating size during drag")
        return resized.size
    }

    func finishDrag(of element: AXUIElement, from initialFrame: CGRect, at point: CGPoint) {
        guard !isWorkspaceFocused, AXIsProcessTrusted(), let current = Self.frame(of: element) else { return }
        removeClosedDockedWindows()
        let existing = dockedWindows.first { CFEqual($0.element, element) }
        let dragged = existing ?? DockedWindow(element: element, floatingFrame: initialFrame)
        guard let plan = dropPlan(for: dragged.id, excluding: element, at: point, verifyAnchor: true) else { return }

        var nextWindows = dockedWindows.filter { $0.id != dragged.id }
        let nextLayout: DockedLayout?
        var additionalPlacement: [(window: AXUIElement, frame: CGRect)] = []
        let message: String
        switch plan.drop {
        case let .dock(layout):
            nextLayout = layout
            if let anchor = plan.newAnchor { nextWindows.append(anchor) }
            nextWindows.append(dragged)
            message = plan.newAnchor == nil ? "Window docked." : "Both windows docked."
        case let .float(layout):
            nextLayout = layout
            var floatingFrame = CGRect(origin: current.origin, size: dragged.floatingFrame.size)
            if let primary = NSScreen.screens.first, let destination = NSScreen.screens.first(where: {
                WindowGeometry.flip($0.frame, primaryScreenHeight: primary.frame.height).contains(point)
            }) {
                let bounds = WindowGeometry.flip(destination.visibleFrame, primaryScreenHeight: primary.frame.height)
                floatingFrame = WindowGeometry.transferred(floatingFrame, from: bounds, to: bounds)
            }
            additionalPlacement.append((element, floatingFrame))
            message = "Window floated."
        }

        let frames = placements(for: nextLayout, windows: nextWindows, within: plan.bounds) + additionalPlacement
        guard applyPlacements(frames) else {
            if existing != nil { restoreDockedDrag(of: element, to: initialFrame) }
            return
        }
        dockedLayout = nextLayout
        dockedWindows = nextWindows
        status = message
        dragLogger.notice("Drop applied and window frames verified: \(message, privacy: .public)")
    }

    func restoreDockedDrag(of element: AXUIElement, to frame: CGRect) {
        guard dockedWindows.contains(where: { CFEqual($0.element, element) }),
              let current = Self.frame(of: element), !Self.matches(current, frame) else { return }
        Self.setFrame(frame, on: element)
        if !Self.hasFrame(frame, on: element) {
            status = "Could not restore the dragged window to its tile."
        }
    }

    private func dropPlan(for id: UUID, excluding dragged: AXUIElement,
                          at point: CGPoint, verifyAnchor: Bool = false) -> DropPlan? {
        guard let screen = NSScreen.screens.first else { return nil }
        let display = WindowGeometry.flip(screen.frame, primaryScreenHeight: screen.frame.height)
        let bounds = WindowGeometry.flip(screen.visibleFrame, primaryScreenHeight: screen.frame.height)
        let drop = DockedLayout.drop(id, at: point, display: display, within: bounds, from: dockedLayout)
        if display.contains(point), DockEdge.nearest(to: point, in: display, within: 8) == nil,
           let (anchor, edge) = floatingDropTarget(at: point, excluding: dragged, verify: verifyAnchor) {
            let center = CGPoint(x: anchor.floatingFrame.midX, y: anchor.floatingFrame.midY)
            let layout = DockedLayout.dockingPair(id, with: anchor.id, at: edge, near: center,
                                                  within: bounds, from: dockedLayout)
            return DropPlan(drop: .dock(layout), bounds: bounds, newAnchor: anchor)
        }
        return drop.map { DropPlan(drop: $0, bounds: bounds) }
    }

    private func floatingDropTarget(at point: CGPoint, excluding dragged: AXUIElement,
                                    verify: Bool) -> (DockedWindow, DockEdge)? {
        guard let index = visibleDropTargets.firstIndex(where: { window in
            window.frame.contains(point) || DockEdge.floatingTarget(at: point, in: window.frame) != nil
        }) else { return nil }
        let metadata = visibleDropTargets[index]
        guard let edge = DockEdge.floatingTarget(at: point, in: metadata.frame) else { return nil }
        if resolvedDropTarget?.index != index {
            let candidates = WindowController.accessibilityWindows(for: metadata.owner).compactMap { element -> DockedWindow? in
                AXUIElementSetMessagingTimeout(element, 0.1)
                guard !CFEqual(element, dragged), let frame = Self.frame(of: element), Self.matches(frame, metadata.frame),
                      Self.attribute(element, kAXSubroleAttribute) as? String == (kAXStandardWindowSubrole as String),
                      Self.attribute(element, "AXFullScreen") as? Bool != true,
                      Self.attribute(element, kAXMinimizedAttribute) as? Bool != true,
                      !dockedWindows.contains(where: { CFEqual($0.element, element) }) else { return nil }
                return DockedWindow(element: element, floatingFrame: frame)
            }
            resolvedDropTarget = (index, candidates.count == 1 ? candidates.first : nil)
        }
        guard let target = resolvedDropTarget?.window,
              !verify || Self.hasFrame(target.floatingFrame, on: target.element) else { return nil }
        return (target, edge)
    }

    var activeDividers: [DockedLayout.Divider] {
        guard !isWorkspaceFocused, hasAccessibility, let dockedLayout, let primary = NSScreen.screens.first,
              let frontmost = lastApplication, dockedWindows.contains(where: { window in
                  var pid: pid_t = 0
                  return AXUIElementGetPid(window.element, &pid) == .success && pid == frontmost.processIdentifier
              }) else { return [] }
        let bounds = WindowGeometry.flip(primary.visibleFrame, primaryScreenHeight: primary.frame.height)
        return dockedLayout.dividers(in: bounds)
    }

    func layoutOverview(in bounds: CGRect) -> LayoutOverview {
        let elements = Dictionary(uniqueKeysWithValues: dockedWindows.map { ($0.id, $0.element) })
        let tiles = (dockedLayout?.placements(in: bounds) ?? []).compactMap { placement -> LayoutOverview.Tile? in
            guard let element = elements[placement.id], Self.frame(of: element) != nil else { return nil }
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success else { return nil }
            let app = NSRunningApplication(processIdentifier: pid)
            let title = (Self.attribute(element, kAXTitleAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 }
            return LayoutOverview.Tile(id: placement.id, frame: placement.frame, appName: app?.localizedName ?? "Window",
                                       title: title, icon: app?.icon)
        }
        return LayoutOverview(bounds: bounds, tiles: tiles, isFocused: isWorkspaceFocused)
    }

    func focusWorkspace(_ target: WorkspaceFocusTarget, in bounds: CGRect) -> Bool {
        guard returnToLayout() else { return false }
        if target == .layout || (target == .desktop && !hasDockedWindows) { return true }
        refreshPermission()
        guard hasAccessibility else {
            status = "Enable Accessibility access to focus windows."
            return false
        }
        removeClosedDockedWindows()
        guard let dockedLayout else { return target == .desktop }
        let focusedLayout: DockedLayout?
        switch target {
        case let .window(id):
            guard dockedWindows.contains(where: { $0.id == id }) else {
                status = "That window is no longer docked."
                return false
            }
            focusedLayout = .window(id)
        case let .split(id):
            guard let split = dockedLayout.enclosingSplit(for: id) else {
                status = "That window has no enclosing split."
                return false
            }
            focusedLayout = split
        case .desktop:
            focusedLayout = nil
        case .layout:
            return true
        }

        var snapshot: [FocusSnapshot.Window] = []
        for window in dockedWindows {
            guard let frame = Self.frame(of: window.element),
                  let minimized = Self.attribute(window.element, kAXMinimizedAttribute) as? Bool else {
                status = "Could not read the current state of a docked window."
                return false
            }
            snapshot.append(FocusSnapshot.Window(docked: window, frame: frame, wasMinimized: minimized))
        }
        let focusedIDs = Set((focusedLayout?.placements(in: bounds) ?? []).map(\.id))
        let bindings = placements(for: focusedLayout, windows: dockedWindows, within: bounds)
        guard bindings.count == focusedIDs.count else {
            status = "Some windows in that split are no longer docked."
            return false
        }
        focusSnapshot = FocusSnapshot(windows: snapshot, activeApp: lastApplication)
        for window in snapshot {
            guard Self.setMinimized(!focusedIDs.contains(window.docked.id), on: window.docked.element) else {
                return rollbackFocus("A docked window could not change its visibility.")
            }
        }
        guard applyPlacements(bindings) else { return rollbackFocus(status) }

        if let first = bindings.first {
            var pid: pid_t = 0
            if AXUIElementGetPid(first.window, &pid) == .success {
                NSRunningApplication(processIdentifier: pid)?.activate(options: [])
            }
        }
        for window in bindings.reversed() {
            AXUIElementPerformAction(window.window, kAXRaiseAction as CFString)
        }
        focusLogger.notice("Workspace focus applied")
        return true
    }

    func restoreWorkspace() async -> Bool {
        if let workspaceRestoration { return await workspaceRestoration.value }
        guard let snapshot = focusSnapshot else { return true }
        let restoration = Task { @MainActor in
            for _ in 0..<8 {
                guard focusSnapshot?.id == snapshot.id else { return focusSnapshot == nil }
                if returnToLayout() { return true }
                do {
                    try await Task.sleep(for: .milliseconds(150))
                } catch {
                    return false
                }
            }
            focusLogger.error("Workspace restore did not settle")
            return false
        }
        workspaceRestoration = restoration
        let restored = await restoration.value
        workspaceRestoration = nil
        return restored
    }

    @discardableResult
    func returnToLayout() -> Bool {
        guard let snapshot = focusSnapshot else { return true }
        var restored = true
        for original in snapshot.windows {
            let element = original.docked.element
            if Self.isClosed(element) { continue }
            guard let minimized = Self.attribute(element, kAXMinimizedAttribute) as? Bool else {
                restored = false
                continue
            }
            let step = FocusRestoreStep(wasMinimized: original.wasMinimized, isMinimized: minimized,
                                        frameMatches: Self.hasFrame(original.frame, on: element))
            switch step {
            case .reveal:
                Self.setMinimized(false, on: element)
                restored = false
            case .restoreFrame:
                Self.setFrame(original.frame, on: element)
                restored = false
            case .minimize:
                if !Self.setMinimized(true, on: element) { restored = false }
            case .complete:
                break
            }
        }
        guard restored else {
            status = "Some docked windows could not be restored. Try Return to Layout again."
            return false
        }
        focusSnapshot = nil
        status = "Layout restored."
        snapshot.activeApp?.activate(options: [])
        focusLogger.notice("Workspace focus restored")
        return true
    }

    private func rollbackFocus(_ message: String) -> Bool {
        if returnToLayout() { status = message }
        return false
    }

    @discardableResult
    private static func setMinimized(_ minimized: Bool, on element: AXUIElement) -> Bool {
        if attribute(element, kAXMinimizedAttribute) as? Bool == minimized { return true }
        let value = minimized ? kCFBooleanTrue : kCFBooleanFalse
        guard let value,
              AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, value) == .success else { return false }
        return attribute(element, kAXMinimizedAttribute) as? Bool == minimized
    }

    func resizeDivider(at path: [DockedLayout.Branch], to point: CGPoint) {
        guard !isWorkspaceFocused, AXIsProcessTrusted(), let layout = dockedLayout,
              let primary = NSScreen.screens.first else { return }
        let bounds = WindowGeometry.flip(primary.visibleFrame, primaryScreenHeight: primary.frame.height)
        let next = layout.resizingDivider(at: path[...], to: point, within: bounds)
        guard next != layout else { return }

        let oldFrames = Dictionary(uniqueKeysWithValues: layout.placements(in: bounds).map { ($0.id, $0.frame) })
        let changed = Set(next.placements(in: bounds).filter { oldFrames[$0.id] != $0.frame }.map(\.id))
        let affected = dockedWindows.filter { changed.contains($0.id) }
        guard !affected.isEmpty, applyPlacements(placements(for: next, windows: affected, within: bounds)) else { return }
        dockedLayout = next
    }

    func floatTargetWindow() {
        refreshPermission()
        guard hasAccessibility, returnToLayout(), let target else { return }
        removeClosedDockedWindows()
        guard let window = dockedWindows.first(where: { CFEqual($0.element, target) }) else { return }
        let nextWindows = dockedWindows.filter { $0.id != window.id }
        let nextLayout = dockedLayout?.removing(window.id)
        guard let primary = NSScreen.screens.first else { return }
        let bounds = WindowGeometry.flip(primary.visibleFrame, primaryScreenHeight: primary.frame.height)
        let remaining = placements(for: nextLayout, windows: nextWindows, within: bounds)
        guard applyPlacements(remaining + [(window.element, window.floatingFrame)]) else { return }
        dockedLayout = nextLayout
        dockedWindows = nextWindows
        status = "Window floated."
    }

    @discardableResult
    func floatAllWindows() -> Bool {
        guard returnToLayout() else { return false }
        guard hasDockedWindows else { return true }
        refreshPermission()
        guard hasAccessibility else {
            status = "Enable Accessibility access to float docked windows."
            return false
        }
        removeClosedDockedWindows()
        guard applyPlacements(dockedWindows.map { ($0.element, $0.floatingFrame) }) else { return false }
        dockedWindows = []
        dockedLayout = nil
        status = "All windows floated."
        return true
    }

    private func removeClosedDockedWindows() {
        let closed = dockedWindows.filter { Self.isClosed($0.element) }
        let ids = Set(closed.map(\.id))
        dockedWindows.removeAll { ids.contains($0.id) }
        for window in closed {
            dockedLayout = dockedLayout?.removing(window.id)
        }
    }

    private static func isClosed(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    private func placements(for layout: DockedLayout?, windows: [DockedWindow], within bounds: CGRect)
        -> [(window: AXUIElement, frame: CGRect)] {
        let elements = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.element) })
        return (layout?.placements(in: bounds) ?? []).compactMap { placement in
            elements[placement.id].map { ($0, placement.frame) }
        }
    }

    private func applyPlacements(_ placements: [(window: AXUIElement, frame: CGRect)]) -> Bool {
        var originals: [(window: AXUIElement, frame: CGRect)] = []
        for placement in placements {
            guard let current = Self.frame(of: placement.window) else {
                status = "A docked window is no longer available."
                return false
            }
            originals.append((placement.window, current))
        }
        for (placement, original) in zip(placements, originals) {
            if !Self.matches(original.frame, placement.frame) {
                Self.setFrame(placement.frame, on: placement.window)
            }
        }
        if placements.allSatisfy({ Self.hasFrame($0.frame, on: $0.window) }) { return true }

        for original in originals where !Self.hasFrame(original.frame, on: original.window) {
            Self.setFrame(original.frame, on: original.window)
        }
        if originals.allSatisfy({ Self.hasFrame($0.frame, on: $0.window) }) {
            status = "An app limited the requested position or size. Previous positions restored."
        } else {
            status = "An app limited the requested position or size, and some positions could not be restored."
        }
        return false
    }

    private static func hasFrame(_ expected: CGRect, on window: AXUIElement) -> Bool {
        guard let actual = frame(of: window) else { return false }
        return matches(actual, expected)
    }

    private static func matches(_ actual: CGRect, _ expected: CGRect) -> Bool {
        abs(actual.minX - expected.minX) < 3 && abs(actual.minY - expected.minY) < 3
            && abs(actual.width - expected.width) < 3 && abs(actual.height - expected.height) < 3
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func element(_ parent: AXUIElement, attribute name: String) -> AXUIElement? {
        guard let value = attribute(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        let positionValue = position as! AXValue
        let sizeValue = size as! AXValue
        guard AXValueGetType(positionValue) == .cgPoint, AXValueGetType(sizeValue) == .cgSize else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &point), AXValueGetValue(sizeValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    private func rememberActiveApplication() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.activationPolicy == .regular else { return }
        lastApplication = app
    }

    private static func intersectionArea(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let overlap = lhs.intersection(rhs)
        return overlap.isNull ? 0 : overlap.width * overlap.height
    }

    private static func setFrame(_ frame: CGRect, on window: AXUIElement) {
        var point = frame.origin
        var size = frame.size
        guard let position = AXValueCreate(.cgPoint, &point), let dimensions = AXValueCreate(.cgSize, &size) else { return }
        // Set size again after moving: some apps constrain size to their current display.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
    }
}
