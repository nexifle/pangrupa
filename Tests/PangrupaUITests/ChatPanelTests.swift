// Pangrupa — the composer's one control, two faces.
//
// SendButton used to be a single `if model.isRunning { … }` with the Send pill
// inside it, so the idle composer had no Send at all and a running turn showed
// Stop and Send together. The decision now lives in `ComposerAction.of`, and
// these tests pin every cell of its truth table: the idle composer always
// renders a Send pill (enabled or disabled), the running composer renders Stop
// only, and the two are mutually exclusive.

import XCTest

@testable import PangrupaUI

final class ComposerActionTests: XCTestCase {
    func testIdleWithADraftIsTheEnabledSend() {
        XCTAssertEqual(ComposerAction.of(isRunning: false, canSend: true), .send(enabled: true))
    }

    /// The disabled tile is a control, not an absence: the composer's right end
    /// never empties while idle (docs/ux.md §5.1).
    func testIdleWithAnEmptyDraftStillShowsTheDisabledSend() {
        XCTAssertEqual(ComposerAction.of(isRunning: false, canSend: false), .send(enabled: false))
    }

    func testARunningTurnShowsStopOnly() {
        // `canSend` is irrelevant while a turn runs — the draft may be anything.
        XCTAssertEqual(ComposerAction.of(isRunning: true, canSend: true), .stop)
        XCTAssertEqual(ComposerAction.of(isRunning: true, canSend: false), .stop)
    }

    func testTheTwoFacesAreMutuallyExclusive() {
        for isRunning in [false, true] {
            for canSend in [false, true] {
                let action = ComposerAction.of(isRunning: isRunning, canSend: canSend)
                switch action {
                    case .stop:
                        XCTAssertTrue(isRunning, "Stop only while a turn runs")
                    case .send(let enabled):
                        XCTAssertFalse(isRunning, "Send only while idle")
                        XCTAssertEqual(enabled, canSend, "the Send pill follows canSend")
                }
            }
        }
    }

    /// Every combination resolves to exactly one face, and the idle one is never
    /// missing: the set of actions over the four inputs covers both faces.
    func testEveryInputResolvesToAFace() {
        var sawSend = false
        var sawStop = false
        for isRunning in [false, true] {
            for canSend in [false, true] {
                switch ComposerAction.of(isRunning: isRunning, canSend: canSend) {
                    case .send: sawSend = true
                    case .stop: sawStop = true
                }
            }
        }
        XCTAssertTrue(sawSend, "an idle composer must render Send")
        XCTAssertTrue(sawStop, "a running turn must render Stop")
    }
}
