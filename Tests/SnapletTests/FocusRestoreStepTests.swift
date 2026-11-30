import Testing
@testable import Snaplet

struct FocusRestoreStepTests {
    @Test func aRestoredVisibleWindowIsRevealedBeforeItsFrameIsApplied() {
        #expect(FocusRestoreStep(wasMinimized: false, isMinimized: true, frameMatches: false) == .reveal)
        #expect(FocusRestoreStep(wasMinimized: false, isMinimized: true, frameMatches: true) == .reveal)
        #expect(FocusRestoreStep(wasMinimized: false, isMinimized: false, frameMatches: false) == .restoreFrame)
        #expect(FocusRestoreStep(wasMinimized: false, isMinimized: false, frameMatches: true) == .complete)
    }

    @Test func aPreviouslyMinimizedWindowGetsItsFrameBackBeforeItIsMinimizedAgain() {
        #expect(FocusRestoreStep(wasMinimized: true, isMinimized: true, frameMatches: false) == .reveal)
        #expect(FocusRestoreStep(wasMinimized: true, isMinimized: false, frameMatches: false) == .restoreFrame)
        #expect(FocusRestoreStep(wasMinimized: true, isMinimized: false, frameMatches: true) == .minimize)
        #expect(FocusRestoreStep(wasMinimized: true, isMinimized: true, frameMatches: true) == .complete)
    }
}
