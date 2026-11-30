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
    enum Branch: Hashable {
        case first, second
    }

    struct Divider {
        let path: [Branch]
        let horizontal: Bool
        let frame: CGRect
    }

    enum Drop: Equatable {
        case dock(DockedLayout)
        case float(DockedLayout?)
    }

    case window(UUID)
    case split(horizontal: Bool, ratio: CGFloat = 0.5, DockedLayout, DockedLayout)

    func inserting(_ id: UUID, beside anchor: UUID, at edge: DockEdge) -> Self {
        inserting(.window(id), beside: anchor, at: edge)
    }

    func enclosingSplit(for id: UUID) -> Self? {
        guard case let .split(_, _, first, second) = self else { return nil }
        if first == .window(id) || second == .window(id) { return self }
        return first.enclosingSplit(for: id) ?? second.enclosingSplit(for: id)
    }

    private func inserting(_ inserted: Self, beside anchor: UUID, at edge: DockEdge) -> Self {
        switch self {
        case let .window(current) where current == anchor:
            inserting(inserted, at: edge)
        case .window:
            self
        case let .split(horizontal, ratio, first, second):
            .split(horizontal: horizontal, ratio: ratio, first.inserting(inserted, beside: anchor, at: edge),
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
        case let .split(horizontal, ratio, first, second):
            let remainingFirst = first.removing(id)
            let remainingSecond = second.removing(id)
            guard let remainingFirst, let remainingSecond else { return remainingFirst ?? remainingSecond }
            return .split(horizontal: horizontal, ratio: ratio, remainingFirst, remainingSecond)
        }
    }

    func placements(in bounds: CGRect) -> [(id: UUID, frame: CGRect)] {
        switch self {
        case let .window(id):
            return [(id, bounds)]
        case let .split(horizontal, ratio, first, second):
            let (firstBounds, secondBounds) = Self.splitBounds(bounds, horizontal: horizontal, ratio: ratio)
            return first.placements(in: firstBounds) + second.placements(in: secondBounds)
        }
    }

    func dividers(in bounds: CGRect, path: [Branch] = []) -> [Divider] {
        guard case let .split(horizontal, ratio, first, second) = self else { return [] }
        let (firstBounds, secondBounds) = Self.splitBounds(bounds, horizontal: horizontal, ratio: ratio)
        let frame: CGRect
        if horizontal {
            frame = CGRect(x: secondBounds.minX, y: bounds.minY, width: 0, height: bounds.height)
        } else {
            frame = CGRect(x: bounds.minX, y: secondBounds.minY, width: bounds.width, height: 0)
        }
        return [Divider(path: path, horizontal: horizontal, frame: frame)]
            + first.dividers(in: firstBounds, path: path + [.first])
            + second.dividers(in: secondBounds, path: path + [.second])
    }

    func resizingDivider(at path: ArraySlice<Branch>, to point: CGPoint, within bounds: CGRect) -> Self {
        guard case let .split(horizontal, ratio, first, second) = self else { return self }
        if let branch = path.first {
            let (firstBounds, secondBounds) = Self.splitBounds(bounds, horizontal: horizontal, ratio: ratio)
            switch branch {
            case .first:
                return .split(horizontal: horizontal, ratio: ratio,
                              first.resizingDivider(at: path.dropFirst(), to: point, within: firstBounds), second)
            case .second:
                return .split(horizontal: horizontal, ratio: ratio,
                              first, second.resizingDivider(at: path.dropFirst(), to: point, within: secondBounds))
            }
        }

        let length = horizontal ? bounds.width : bounds.height
        let lower = first.minimumSpan(horizontal: horizontal)
        let upper = length - second.minimumSpan(horizontal: horizontal)
        guard lower <= upper else { return self }
        let location = horizontal ? point.x - bounds.minX : point.y - bounds.minY
        let firstBounds = Self.splitBounds(bounds, horizontal: horizontal, ratio: ratio).0
        let current = horizontal ? firstBounds.width : firstBounds.height
        let distance = min(upper, max(lower, location.rounded()))
        guard distance != current else { return self }
        return .split(horizontal: horizontal, ratio: distance / length, first, second)
    }

    private func minimumSpan(horizontal: Bool) -> CGFloat {
        switch self {
        case .window:
            return horizontal ? 80 : 60
        case let .split(axis, ratio, first, second):
            let firstSpan = first.minimumSpan(horizontal: horizontal)
            let secondSpan = second.minimumSpan(horizontal: horizontal)
            if axis == horizontal {
                return max((firstSpan / ratio).rounded(.up), (secondSpan / (1 - ratio)).rounded(.up))
            }
            return max(firstSpan, secondSpan)
        }
    }

    private static func splitBounds(_ bounds: CGRect, horizontal: Bool, ratio: CGFloat) -> (CGRect, CGRect) {
        let edge: CGRectEdge = horizontal ? .minXEdge : .minYEdge
        let length = horizontal ? bounds.width : bounds.height
        return bounds.divided(atDistance: (length * ratio + 1e-8).rounded(.down), from: edge)
    }
}
