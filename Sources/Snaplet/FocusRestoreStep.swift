enum FocusRestoreStep: Equatable {
    case reveal
    case restoreFrame
    case minimize
    case complete

    init(wasMinimized: Bool, isMinimized: Bool, frameMatches: Bool) {
        if isMinimized && (!wasMinimized || !frameMatches) {
            self = .reveal
        } else if !frameMatches {
            self = .restoreFrame
        } else if wasMinimized && !isMinimized {
            self = .minimize
        } else {
            self = .complete
        }
    }
}
