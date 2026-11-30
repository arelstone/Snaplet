import AppKit
import ApplicationServices
import Carbon.HIToolbox
import OSLog

struct WindowDrag {
    enum Update: Equatable {
        case began, moved, ended, cancelled
    }

    let initialFrame: CGRect
    let initialPointer: CGPoint
    private var lastOrigin: CGPoint?
    private var floatingSize: CGSize?

    init(frame: CGRect, pointer: CGPoint) {
        initialFrame = frame
        initialPointer = pointer
    }

    func shouldSample(at pointer: CGPoint) -> Bool {
        lastOrigin != nil || hypot(pointer.x - initialPointer.x, pointer.y - initialPointer.y) >= 6
    }

    mutating func acceptFloatingSize(_ size: CGSize) {
        floatingSize = size
    }

    func isTracking(_ frame: CGRect?) -> Bool {
        guard let frame else { return false }
        return frame.size == initialFrame.size || frame.size == floatingSize
    }

    mutating func update(frame: CGRect?, pointer: CGPoint, released: Bool = false) -> Update? {
        guard let frame else {
            return lastOrigin == nil ? nil : .cancelled
        }
        guard isTracking(frame) else {
            // macOS can resize a window at mouse-up when native edge tiling is enabled.
            if released { return nil }
            return lastOrigin == nil ? nil : .cancelled
        }
        if let lastOrigin {
            if frame.size == initialFrame.size, frame.origin == initialFrame.origin,
               hypot(pointer.x - initialPointer.x, pointer.y - initialPointer.y) > 12 {
                return .cancelled
            }
            guard lastOrigin != frame.origin else { return nil }
            self.lastOrigin = frame.origin
            return .moved
        }

        let dx = pointer.x - initialPointer.x
        let dy = pointer.y - initialPointer.y
        let windowDX = frame.minX - initialFrame.minX
        let windowDY = frame.minY - initialFrame.minY
        // A native move keeps the frame in step with the pointer. Content drags and
        // independent frame placements do not. Allow a few points for AX event timing.
        guard shouldSample(at: pointer), hypot(windowDX, windowDY) >= 4,
              hypot(dx - windowDX, dy - windowDY) <= 6 else { return nil }
        lastOrigin = frame.origin
        return .began
    }

    func finish() -> Update? {
        lastOrigin == nil ? nil : .ended
    }
}

@MainActor
final class WindowDragMonitor {
    private let logger = Logger(subsystem: "local.snaplet.app", category: "WindowDrag")
    private var monitor: Any?
    private var samplingTimer: Timer?
    private var pending: (window: AXUIElement, drag: WindowDrag, didTryFloatingSize: Bool)?
    private var isCancelled = false
    private weak var controls: WindowControls?
    private let preview = DockPreview()

    func start(controls: WindowControls) {
        guard monitor == nil else { return }
        self.controls = controls
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
            [weak self] event in
            MainActor.assumeIsolated { self?.observe(event) }
        }
        if monitor == nil {
            logger.error("Could not start the window drag monitor")
        } else {
            logger.debug("Window drag monitor started")
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        clearPending()
    }

    private func observe(_ event: NSEvent) {
        guard let point = event.cgEvent?.location else { return }
        switch event.type {
        case .leftMouseDown:
            if isCancelled { restoreCancelledDrag() }
            clearPending()
            guard controls?.isWorkspaceFocused != true else { return }
            guard AXIsProcessTrusted() else {
                logger.debug("Window drag detection requires Accessibility access")
                return
            }
            guard let window = window(at: point),
                  let frame = WindowControls.frame(of: window) else {
                logger.debug("Mouse-down did not identify a standard window")
                return
            }
            logger.debug("Mouse-down identified a window")
            pending = (window, WindowDrag(frame: frame, pointer: point), false)
            // The WindowServer can take over native drags and omit AppKit events.
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.samplePointer() }
            }
            samplingTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        case .leftMouseDragged, .leftMouseUp:
            update(at: point, released: event.type == .leftMouseUp)
        default:
            break
        }
    }

    private func samplePointer() {
        if !isCancelled, pending?.drag.finish() != nil,
           CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Escape)) {
            cancelDrag()
        }
        guard let primary = NSScreen.screens.first else {
            clearPending()
            return
        }
        let point = NSEvent.mouseLocation
        update(at: CGPoint(x: point.x, y: primary.frame.height - point.y),
               released: NSEvent.pressedMouseButtons & 1 == 0)
    }

    private func update(at point: CGPoint, released: Bool) {
        guard var current = pending else { return }
        if isCancelled {
            if released {
                restoreCancelledDrag()
                clearPending()
            }
            return
        }
        guard current.drag.shouldSample(at: point) else {
            if released { clearPending() }
            return
        }
        let frame = WindowControls.frame(of: current.window)
        let change = current.drag.update(frame: frame, pointer: point, released: released)
        if change == .cancelled {
            cancelDrag()
            if released {
                restoreCancelledDrag()
                clearPending()
            }
            return
        }
        if let change {
            log(change)
            if change == .began, let frame {
                controls?.prepareWindowDrag(of: current.window, frame: frame, initialFrame: current.drag.initialFrame)
            }
        }
        if released {
            preview.show(nil)
            if let end = current.drag.finish() {
                log(end)
                controls?.finishDrag(of: current.window, from: current.drag.initialFrame, at: point)
            }
            clearPending()
        } else if !current.drag.isTracking(frame) {
            clearPending()
        } else {
            if current.drag.finish() != nil {
                let target = controls?.dropPreview(for: current.window, at: point)
                if target == nil, !current.didTryFloatingSize {
                    current.didTryFloatingSize = true
                    if let actualSize = controls?.useFloatingDragSize(for: current.window, drag: current.drag, at: point) {
                        current.drag.acceptFloatingSize(actualSize)
                    }
                }
                preview.show(target)
            }
            pending = current
        }
    }

    private func clearPending() {
        pending = nil
        isCancelled = false
        samplingTimer?.invalidate()
        samplingTimer = nil
        preview.show(nil)
        controls?.clearWindowDragTargets()
    }

    private func cancelDrag() {
        isCancelled = true
        log(.cancelled)
        preview.show(nil)
    }

    private func restoreCancelledDrag() {
        guard let pending else { return }
        controls?.restoreDockedDrag(of: pending.window, to: pending.drag.initialFrame)
    }

    private func window(at point: CGPoint) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return nil }
        AXUIElementSetMessagingTimeout(hit, 0.1)
        let role = WindowControls.attribute(hit, kAXRoleAttribute) as? String
        let window: AXUIElement
        if role == (kAXWindowRole as String) {
            window = hit
        } else {
            guard let parentWindow = WindowControls.element(hit, attribute: kAXWindowAttribute) else { return nil }
            window = parentWindow
        }
        AXUIElementSetMessagingTimeout(window, 0.1)
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, pid != ProcessInfo.processInfo.processIdentifier,
              WindowControls.attribute(window, kAXSubroleAttribute) as? String == (kAXStandardWindowSubrole as String),
              WindowControls.attribute(window, "AXFullScreen") as? Bool != true else { return nil }
        return window
    }

    private func log(_ update: WindowDrag.Update) {
        switch update {
        case .began: logger.notice("Window drag began")
        case .moved: logger.debug("Window drag moved")
        case .ended: logger.notice("Window drag ended")
        case .cancelled: logger.notice("Window drag cancelled")
        }
    }
}

@MainActor
final class DockPreview {
    private var panel: NSPanel?
    private let logger = Logger(subsystem: "local.snaplet.app", category: "WindowDrag")

    func show(_ frame: CGRect?) {
        guard let frame, let primary = NSScreen.screens.first else {
            if panel?.isVisible == true {
                panel?.orderOut(nil)
                logger.debug("Dock preview hidden")
            }
            return
        }

        let visibleFrame = WindowGeometry.flip(frame, primaryScreenHeight: primary.frame.height)
            .insetBy(dx: 5, dy: 5)
        guard visibleFrame.width > 0, visibleFrame.height > 0 else {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if panel.frame != visibleFrame { panel.setFrame(visibleFrame, display: true) }
        if !panel.isVisible {
            panel.orderFrontRegardless()
            logger.debug("Dock preview shown")
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.transient, .ignoresCycle]
        let fill = NSView()
        fill.wantsLayer = true
        fill.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        fill.layer?.borderColor = NSColor.controlAccentColor.cgColor
        fill.layer?.borderWidth = 2
        fill.layer?.cornerRadius = 12
        panel.contentView = fill
        return panel
    }
}
