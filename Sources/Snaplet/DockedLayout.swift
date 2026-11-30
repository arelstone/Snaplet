import Foundation

enum DockEdge: String, CaseIterable, Identifiable {
    case left = "Left"
    case right = "Right"
    case top = "Top"
    case bottom = "Bottom"

    var id: Self { self }

}

indirect enum DockedLayout: Equatable {
    case window(UUID)
    case split(horizontal: Bool, DockedLayout, DockedLayout)

    func inserting(_ id: UUID, beside anchor: UUID, at edge: DockEdge) -> Self {
        switch self {
        case let .window(current) where current == anchor:
            switch edge {
            case .left: .split(horizontal: true, .window(id), self)
            case .right: .split(horizontal: true, self, .window(id))
            case .top: .split(horizontal: false, .window(id), self)
            case .bottom: .split(horizontal: false, self, .window(id))
            }
        case .window:
            self
        case let .split(horizontal, first, second):
            .split(horizontal: horizontal, first.inserting(id, beside: anchor, at: edge),
                   second.inserting(id, beside: anchor, at: edge))
        }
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
