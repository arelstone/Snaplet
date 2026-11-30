import AppKit
import OSLog
import SwiftUI

enum WorkspaceFocusTarget: Equatable {
    case window(UUID)
    case split(UUID)
    case desktop
    case layout
}

struct LayoutOverview {
    struct Tile: Identifiable {
        let id: UUID
        let frame: CGRect
        let appName: String
        let title: String?
        let icon: NSImage?
    }

    let bounds: CGRect
    let tiles: [Tile]
    var isFocused = false

    func mapFrame(_ frame: CGRect, in space: CGSize) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(space.width / bounds.width, space.height / bounds.height)
        let offsetX = (space.width - bounds.width * scale) / 2
        let offsetY = (space.height - bounds.height * scale) / 2
        return CGRect(x: offsetX + (frame.minX - bounds.minX) * scale,
                      y: offsetY + (frame.minY - bounds.minY) * scale,
                      width: frame.width * scale, height: frame.height * scale)
    }
}

@MainActor
final class LayoutOverviewPanel {
    private let logger = Logger(subsystem: "local.snaplet.app", category: "LayoutOverview")
    private var panel: NSPanel?
    var isVisible: Bool { panel?.isVisible == true }

    func show(_ overview: LayoutOverview, on screen: NSScreen,
              focus: @escaping @MainActor (WorkspaceFocusTarget) async -> String? = { _ in nil }) {
        let visible = screen.visibleFrame
        let size = CGSize(width: min(1000, visible.width * 0.86), height: min(700, visible.height * 0.83))
        let rect = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                          width: size.width, height: size.height)
        let panel = self.panel ?? OverviewWindow(
            contentRect: rect, styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered, defer: true
        )
        self.panel = panel
        panel.title = "Layout Overview"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .modalPanel
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: OverviewMap(overview: overview, focus: focus))
        panel.setFrame(panel.frameRect(forContentRect: rect), display: true)
        panel.makeKeyAndOrderFront(nil)
        logger.notice("Layout overview opened")
    }

    func close() {
        if isVisible { panel?.performClose(nil) }
    }
}

private final class OverviewWindow: NSPanel {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}

private struct OverviewMap: View {
    let overview: LayoutOverview
    let focus: @MainActor (WorkspaceFocusTarget) async -> String?
    @State private var selection: UUID?
    @State private var error: String?
    @State private var isTransitioning = false

    var body: some View {
        VStack(spacing: 12) {
            map
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let error {
                Text(error).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                if overview.isFocused {
                    Button("Return to Layout") { perform(.layout) }
                }
                Button("Show Desktop") { perform(.desktop) }
                Spacer()
                Button("Focus Split") {
                    if let selection { perform(.split(selection)) }
                }
                .disabled(selection == nil || overview.tiles.count < 2)
                Button("Focus Window") {
                    if let selection { perform(.window(selection)) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selection == nil)
            }
            .disabled(isTransitioning)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func perform(_ target: WorkspaceFocusTarget) {
        isTransitioning = true
        error = nil
        Task { @MainActor in
            error = await focus(target)
            isTransitioning = false
        }
    }

    private var map: some View {
        Group {
            if overview.tiles.isEmpty {
                ContentUnavailableView("No docked windows", systemImage: "rectangle.3.group",
                                       description: Text("Dock a window to add it to this overview."))
            } else {
                GeometryReader { proxy in
                    ZStack {
                        let map = overview.mapFrame(overview.bounds, in: proxy.size)
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color(nsColor: .underPageBackgroundColor))
                            .frame(width: map.width, height: map.height)
                            .position(x: map.midX, y: map.midY)
                            .accessibilityHidden(true)
                        ForEach(overview.tiles) { tile in
                            let frame = overview.mapFrame(tile.frame, in: proxy.size)
                            let inset = min(3, min(frame.width, frame.height) / 4)
                            let tileFrame = frame.insetBy(dx: inset, dy: inset)
                            tileButton(tile, size: tileFrame.size)
                                .position(x: tileFrame.midX, y: tileFrame.midY)
                        }
                    }
                }
            }
        }
    }

    private func tileButton(_ tile: LayoutOverview.Tile, size: CGSize) -> some View {
        let selected = selection == tile.id
        let iconSize = min(34, min(size.width, size.height) * 0.6)
        return Button {
            selection = tile.id
            error = nil
        } label: {
            VStack(spacing: 5) {
                Group {
                    if let icon = tile.icon {
                        Image(nsImage: icon).resizable().scaledToFit()
                    } else {
                        Image(systemName: "macwindow").resizable().scaledToFit()
                    }
                }
                .frame(width: iconSize, height: iconSize)
                .accessibilityHidden(true)
                if size.width >= 82, size.height >= 66 {
                    Text(tile.title ?? tile.appName)
                        .font(.caption)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
            }
            .frame(width: size.width, height: size.height)
            .background(selected ? Color.accentColor.opacity(0.18) : Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor),
                                  lineWidth: selected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tile.title.map { "\(tile.appName), \($0)" } ?? tile.appName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
