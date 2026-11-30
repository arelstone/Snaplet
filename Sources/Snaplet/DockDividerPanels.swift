import AppKit

@MainActor
final class DockDividerPanels {
    private weak var controls: WindowControls?
    private var panels: [[DockedLayout.Branch]: NSPanel] = [:]

    init(controls: WindowControls) {
        self.controls = controls
    }

    func show(_ dividers: [DockedLayout.Divider]) {
        let paths = Set(dividers.map(\.path))
        for path in panels.keys.filter({ !paths.contains($0) }) {
            panels.removeValue(forKey: path)?.orderOut(nil)
        }
        guard let primary = NSScreen.screens.first else { return }
        for divider in dividers {
            let panel = panels[divider.path] ?? makePanel(for: divider.path)
            panels[divider.path] = panel
            (panel.contentView as? DockDividerView)?.divider = divider
            let handle = WindowGeometry.flip(divider.frame, primaryScreenHeight: primary.frame.height)
            let frame = handle.insetBy(dx: divider.horizontal ? -4 : 0, dy: divider.horizontal ? 0 : -4)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    private func makePanel(for path: [DockedLayout.Branch]) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.contentView = DockDividerView { [weak controls] point in
            controls?.resizeDivider(at: path, to: point)
        }
        return panel
    }
}

@MainActor
private final class DockDividerView: NSView {
    var divider: DockedLayout.Divider? {
        didSet {
            if oldValue?.horizontal != divider?.horizontal {
                needsDisplay = true
                window?.invalidateCursorRects(for: self)
            }
        }
    }

    private let resize: (CGPoint) -> Void
    private var dragOffset: CGFloat = 0

    init(resize: @escaping (CGPoint) -> Void) {
        self.resize = resize
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let divider else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
        bounds.fill()
        let line: CGRect
        if divider.horizontal {
            line = CGRect(x: bounds.midX - 1, y: bounds.minY, width: 2, height: bounds.height)
        } else {
            line = CGRect(x: bounds.minX, y: bounds.midY - 1, width: bounds.width, height: 2)
        }
        NSColor.controlAccentColor.withAlphaComponent(0.65).setFill()
        line.fill()
    }

    override func resetCursorRects() {
        guard let divider else { return }
        addCursorRect(bounds, cursor: divider.horizontal ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {
        guard let divider, let point = event.cgEvent?.location else { return }
        dragOffset = divider.horizontal ? point.x - divider.frame.minX : point.y - divider.frame.minY
    }

    override func mouseDragged(with event: NSEvent) {
        guard let divider, var point = event.cgEvent?.location else { return }
        if divider.horizontal {
            point.x -= dragOffset
        } else {
            point.y -= dragOffset
        }
        resize(point)
    }
}
