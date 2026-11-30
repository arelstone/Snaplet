import Foundation

enum DockEdge: String, CaseIterable, Identifiable {
    case left = "Left"
    case right = "Right"
    case top = "Top"
    case bottom = "Bottom"

    var id: Self { self }

    static func nearest(to point: CGPoint, in frame: CGRect, within distance: CGFloat) -> Self? {
        let distances: [(edge: Self, distance: CGFloat)] = [
            (.left, abs(point.x - frame.minX)),
            (.right, abs(point.x - frame.maxX)),
            (.top, abs(point.y - frame.minY)),
            (.bottom, abs(point.y - frame.maxY))
        ]
        return distances.filter { $0.distance <= distance }.min { $0.distance < $1.distance }?.edge
    }

    static func floatingTarget(at point: CGPoint, in frame: CGRect) -> Self? {
        let distance = min(26, min(frame.width, frame.height) / 4)
        guard frame.insetBy(dx: -distance, dy: -distance).contains(point) else { return nil }
        return nearest(to: point, in: frame, within: distance)
    }
}

indirect enum DockedLayout: Equatable {
    enum Drop: Equatable {
        case dock(DockedLayout)
        case float(DockedLayout?)
    }

    case window(UUID)
    case split(horizontal: Bool, DockedLayout, DockedLayout)

    func inserting(_ id: UUID, beside anchor: UUID, at edge: DockEdge) -> Self {
        inserting(.window(id), beside: anchor, at: edge)
    }

    private func inserting(_ inserted: Self, beside anchor: UUID, at edge: DockEdge) -> Self {
        switch self {
        case let .window(current) where current == anchor:
            inserting(inserted, at: edge)
        case .window:
            self
        case let .split(horizontal, first, second):
            .split(horizontal: horizontal, first.inserting(inserted, beside: anchor, at: edge),
                   second.inserting(inserted, beside: anchor, at: edge))
        }
    }

    func inserting(_ id: UUID, at edge: DockEdge) -> Self {
        inserting(.window(id), at: edge)
    }

    private func inserting(_ inserted: Self, at edge: DockEdge) -> Self {
        switch edge {
        case .left: .split(horizontal: true, inserted, self)
        case .right: .split(horizontal: true, self, inserted)
        case .top: .split(horizontal: false, inserted, self)
        case .bottom: .split(horizontal: false, self, inserted)
        }
    }

    static func dockingPair(_ dragged: UUID, with anchor: UUID, at edge: DockEdge,
                            near point: CGPoint, within bounds: CGRect, from layout: Self?) -> Self {
        let pair = Self.window(anchor).inserting(dragged, at: edge)
        guard let remaining = layout?.removing(dragged) else { return pair }
        if let tile = remaining.placements(in: bounds).first(where: { $0.frame.contains(point) }) {
            return remaining.inserting(pair, beside: tile.id, at: edge)
        }
        return remaining.inserting(pair, at: edge)
    }

    static func layoutForDrop(_ id: UUID, at point: CGPoint, display: CGRect,
                              within bounds: CGRect, from layout: Self?) -> Self? {
        guard display.contains(point) else { return nil }
        if let edge = DockEdge.nearest(to: point, in: display, within: 26)
            ?? DockEdge.nearest(to: point, in: bounds, within: 26) {
            let remaining = layout?.removing(id)
            return remaining?.inserting(id, at: edge) ?? .window(id)
        }
        guard let layout, let target = layout.placements(in: bounds).first(where: {
            $0.id != id && $0.frame.contains(point)
        }) else { return nil }
        let distance = min(26, min(target.frame.width, target.frame.height) / 4)
        guard let edge = DockEdge.nearest(to: point, in: target.frame, within: distance) else { return nil }
        return layout.removing(id)?.inserting(id, beside: target.id, at: edge)
    }

    static func drop(_ id: UUID, at point: CGPoint, display: CGRect,
                     within bounds: CGRect, from layout: Self?) -> Drop? {
        if let target = layoutForDrop(id, at: point, display: display, within: bounds, from: layout) {
            return .dock(target)
        }
        let remaining = layout?.removing(id)
        return remaining == layout ? nil : .float(remaining)
    }

    func removing(_ id: UUID) -> Self? {
        switch self {
        case let .window(current) where current == id:
            return nil
        case .window:
            return self
        case let .split(horizontal, first, second):
            let remainingFirst = first.removing(id)
            let remainingSecond = second.removing(id)
            guard let remainingFirst, let remainingSecond else { return remainingFirst ?? remainingSecond }
            return .split(horizontal: horizontal, remainingFirst, remainingSecond)
        }
    }

    func placements(in bounds: CGRect) -> [(id: UUID, frame: CGRect)] {
        switch self {
        case let .window(id):
            return [(id, bounds)]
        case let .split(horizontal, first, second):
            let edge: CGRectEdge = horizontal ? .minXEdge : .minYEdge
            let length = horizontal ? bounds.width : bounds.height
            let (firstBounds, secondBounds) = bounds.divided(atDistance: (length / 2).rounded(.down), from: edge)
            return first.placements(in: firstBounds) + second.placements(in: secondBounds)
        }
    }
}
