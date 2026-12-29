// Pangrupa — tests for the sheet's hold on the keyboard.
//
// `SheetFocusState` is the rule behind `SheetFocus`: a sheet opening parks the
// window's focus (`set_focus(nil)`), the sheet closing hands it back, and a
// shell that keeps committing with the same answer moves nothing. Those three
// sentences are what the live probes observe on the window (a click on an empty
// area of the sheet followed by typing leaves the composer alone; Cancel puts
// the caret back in the composer); this suite pins them so a change to the
// rule cannot silently make the sheet stop holding the keyboard.

import XCTest

@testable import PangrupaUI

final class SheetFocusTests: XCTestCase {
    func testASheetOpeningParksAndClosingRestores() {
        var state = SheetFocusState()
        XCTAssertFalse(state.holdsKeyboard)

        XCTAssertEqual(state.sync(sheetOpen: true), .park)
        XCTAssertTrue(state.holdsKeyboard)

        XCTAssertEqual(state.sync(sheetOpen: false), .restore)
        XCTAssertFalse(state.holdsKeyboard)
    }

    func testRepeatedCommitsWithTheSameAnswerMoveNothing() {
        var state = SheetFocusState()
        // A launch with no sheet: every commit says so and nothing happens.
        for _ in 0..<5 { XCTAssertEqual(state.sync(sheetOpen: false), .none) }

        XCTAssertEqual(state.sync(sheetOpen: true), .park)
        // The shell re-renders on every keystroke and every timer tick while the
        // sheet is up: none of that may move the focus under the user.
        for _ in 0..<5 { XCTAssertEqual(state.sync(sheetOpen: true), .none) }

        XCTAssertEqual(state.sync(sheetOpen: false), .restore)
        for _ in 0..<5 { XCTAssertEqual(state.sync(sheetOpen: false), .none) }
    }

    func testTwoCallSitesReportingTheSameOverlayActOnce() {
        // The shell and the conversation panel both report the overlay on their
        // own commits; whichever commits first parks, the other is a no-op.
        var state = SheetFocusState()
        XCTAssertEqual(state.sync(sheetOpen: true), .park)
        XCTAssertEqual(state.sync(sheetOpen: true), .none)
        XCTAssertEqual(state.sync(sheetOpen: false), .restore)
        XCTAssertEqual(state.sync(sheetOpen: false), .none)
    }

    func testASecondSheetClosingStillRestoresOnlyOnce() {
        var state = SheetFocusState()
        let steps = [true, true, false, true, false, false, true, false].map {
            state.sync(sheetOpen: $0)
        }
        XCTAssertEqual(
            steps, [.park, .none, .restore, .park, .restore, .none, .park, .restore])
    }

    // MARK: The Tab ring

    func testTabFromTheCardEntersTheFirstControl() {
        // The sheet opens with the focus on its card (`SheetCardFocus`), which
        // is not a stop: the first Tab lands in the first control.
        XCTAssertEqual(FocusRing.next(from: nil, count: 5, forward: true), 0)
    }

    func testShiftTabFromTheCardEntersTheLastControl() {
        XCTAssertEqual(FocusRing.next(from: nil, count: 5, forward: false), 4)
    }

    func testTabStepsForwardAndWrapsAtTheLastControl() {
        XCTAssertEqual(FocusRing.next(from: 0, count: 4, forward: true), 1)
        XCTAssertEqual(FocusRing.next(from: 2, count: 4, forward: true), 3)
        // The last stop goes back to the first, never out to the window behind
        // the scrim.
        XCTAssertEqual(FocusRing.next(from: 3, count: 4, forward: true), 0)
    }

    func testShiftTabStepsBackAndWrapsAtTheFirstControl() {
        XCTAssertEqual(FocusRing.next(from: 3, count: 4, forward: false), 2)
        XCTAssertEqual(FocusRing.next(from: 1, count: 4, forward: false), 0)
        XCTAssertEqual(FocusRing.next(from: 0, count: 4, forward: false), 3)
    }

    func testASheetWithOneStopStaysOnIt() {
        XCTAssertEqual(FocusRing.next(from: 0, count: 1, forward: true), 0)
        XCTAssertEqual(FocusRing.next(from: 0, count: 1, forward: false), 0)
        XCTAssertEqual(FocusRing.next(from: nil, count: 1, forward: true), 0)
        XCTAssertEqual(FocusRing.next(from: nil, count: 1, forward: false), 0)
    }

    func testASheetWithNoStopsMovesNothing() {
        XCTAssertNil(FocusRing.next(from: nil, count: 0, forward: true))
        XCTAssertNil(FocusRing.next(from: 0, count: 0, forward: false))
    }

    func testAStaleIndexOfBoundsFallsBackToTheEnds() {
        // A stop that went away with a re-render: the ring re-enters at the end
        // the key asks for instead of trapping the focus nowhere.
        XCTAssertEqual(FocusRing.next(from: 9, count: 3, forward: true), 0)
        XCTAssertEqual(FocusRing.next(from: 9, count: 3, forward: false), 2)
        XCTAssertEqual(FocusRing.next(from: -1, count: 3, forward: true), 0)
    }

    func testTabAndShiftTabAreTheRingsKeys() {
        XCTAssertTrue(TabShortcut.isTab(keyval: TabShortcut.keyTab))
        // GTK reports Shift+Tab as ISO_Left_Tab.
        XCTAssertTrue(TabShortcut.isTab(keyval: TabShortcut.keyISOLeftTab))
        XCTAssertFalse(TabShortcut.isTab(keyval: 0x76))
        XCTAssertFalse(TabShortcut.isTab(keyval: EscapeShortcut.keyEscape))

        XCTAssertFalse(TabShortcut.isBackward(keyval: TabShortcut.keyTab, state: 0))
        XCTAssertTrue(
            TabShortcut.isBackward(keyval: TabShortcut.keyTab, state: TabShortcut.shiftMask))
        XCTAssertTrue(TabShortcut.isBackward(keyval: TabShortcut.keyISOLeftTab, state: 0))
        // Shift+Tab arrives both ways at once on some keyboards, never forwards.
        XCTAssertTrue(
            TabShortcut.isBackward(
                keyval: TabShortcut.keyISOLeftTab, state: TabShortcut.shiftMask))
    }

    func testOnlyTheSettingsSheetIsModal() {
        // The Settings sheet is the one overlay that covers the shell with a
        // scrim; the paperclip opens the system's own chooser, not a second
        // sheet.
        XCTAssertTrue(SheetFocusState.isModal(.settings))
        // The About card sits over the composer without covering it; the rest
        // are popovers or drawers.
        XCTAssertFalse(SheetFocusState.isModal(.none))
        XCTAssertFalse(SheetFocusState.isModal(.about))
        XCTAssertFalse(SheetFocusState.isModal(.orbit))
        XCTAssertFalse(SheetFocusState.isModal(.parts))
        XCTAssertFalse(SheetFocusState.isModal(.export))
    }
}
