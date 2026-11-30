import AppKit
import ApplicationServices
import OSLog

struct WindowDrag {
    enum Update: Equatable {
        case began, moved, ended, cancelled
    }

    let initialFrame: CGRect
    let initialPointer: CGPoint
    private var lastOrigin: CGPoint?

    init(frame: CGRect, pointer: CGPoint) {
        initialFrame = frame
        initialPointer = pointer
    }

    func shouldSample(at pointer: CGPoint) -> Bool {
        lastOrigin != nil || hypot(pointer.x - initialPointer.x, pointer.y - initialPointer.y) >= 6
    }

    mutating func update(frame: CGRect?, pointer: CGPoint) -> Update? {
        guard let frame, frame.size == initialFrame.size else {
            return lastOrigin == nil ? nil : .cancelled
        }
        if let lastOrigin {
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
    private var pending: (window: AXUIElement, drag: WindowDrag)?

    func start() {
        guard monitor == nil else { return }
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
            clearPending()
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
            pending = (window, WindowDrag(frame: frame, pointer: point))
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
        guard current.drag.shouldSample(at: point) else {
            if released { clearPending() }
            return
        }
        let frame = WindowControls.frame(of: current.window)
        if let update = current.drag.update(frame: frame, pointer: point) { log(update) }
        if frame?.size != current.drag.initialFrame.size {
            clearPending()
        } else if released {
            if let end = current.drag.finish() { log(end) }
            clearPending()
        } else {
            pending = current
        }
    }

    private func clearPending() {
        pending = nil
        samplingTimer?.invalidate()
        samplingTimer = nil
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
