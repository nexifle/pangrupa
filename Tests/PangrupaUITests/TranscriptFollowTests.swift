// Pangrupa — when the transcript follows the newest turn.
//
// The viewport is moved through GTK's vertical adjustment, which a unit test
// cannot reach, so what is pinned down here is the rule the move follows:
// a new row brings the newest turn into view wherever the reader is, while a
// reply that lands in the slot the running card already had — and a row that
// is only still being measured — keeps the bottom in view only while the
// reader is there. A reader who scrolled up to read history is not pulled down.
//
// The write itself has to be queued on the main loop rather than done inside
// the adjustment's own `changed` emission: measured on a landing reply, the
// value reached the bottom (1835 = upper − page) while the scrolled child's
// offset stayed 708 px behind, so the last lines of the reply were below the
// viewport and unreachable. That ordering is GTK's and is covered by the
// live-send probe, not by a unit test.

import XCTest

@testable import PangrupaUI

final class TranscriptFollowTests: XCTestCase {
    private let seeded = TranscriptKey(session: "part-a", rows: 2, running: false)

    // MARK: What moved

    /// The first key is a transcript appearing: it opens at its newest row.
    func testTheFirstKeyBringsTheNewestRowIntoView() {
        XCTAssertEqual(TranscriptChange.of(from: nil, to: seeded), .arrived)
    }

    /// Switching parts can swap one row for another without changing the count,
    /// so the part is part of the key.
    func testAnotherPartIsANewRow() {
        let other = TranscriptKey(session: "part-b", rows: 2, running: false)
        XCTAssertEqual(TranscriptChange.of(from: seeded, to: other), .arrived)
        // Even when the row count happens to match the turn flag's flip.
        let otherRunning = TranscriptKey(session: "part-b", rows: 2, running: true)
        XCTAssertEqual(TranscriptChange.of(from: seeded, to: otherRunning), .arrived)
    }

    /// A send adds the optimistic bubble and then the running slot.
    func testAnAddedRowIsANewRow() {
        let pending = TranscriptKey(session: "part-a", rows: 3, running: false)
        let running = TranscriptKey(session: "part-a", rows: 4, running: true)
        XCTAssertEqual(TranscriptChange.of(from: seeded, to: pending), .arrived)
        XCTAssertEqual(TranscriptChange.of(from: pending, to: running), .arrived)
    }

    /// The reply replaces the running slot with itself: same part, same count,
    /// only the turn flag flips — in either direction.
    func testTheTurnFlagFlipIsALandingTurn() {
        let running = TranscriptKey(session: "part-a", rows: 4, running: true)
        let idle = TranscriptKey(session: "part-a", rows: 4, running: false)
        XCTAssertEqual(TranscriptChange.of(from: running, to: idle), .landed)
        XCTAssertEqual(TranscriptChange.of(from: idle, to: running), .landed)
    }

    func testTheSameKeyMovesNothing() {
        XCTAssertEqual(TranscriptChange.of(from: seeded, to: seeded), .none)
    }

    // MARK: How far the follow reaches

    func testANewRowFollowsTheReaderWhereverTheyAre() {
        XCTAssertEqual(TranscriptChange.arrived.intent, .newestRow)
        XCTAssertTrue(TranscriptIntent.newestRow.pins(atBottom: true))
        XCTAssertTrue(TranscriptIntent.newestRow.pins(atBottom: false))
    }

    /// The acceptance case of the live-send probe: a reader scrolled up while a
    /// turn runs is left where they are when the reply lands.
    func testALandingTurnFollowsOnlyAReaderAtTheBottom() {
        XCTAssertEqual(TranscriptChange.landed.intent, .ifAtBottom)
        XCTAssertTrue(TranscriptIntent.ifAtBottom.pins(atBottom: true))
        XCTAssertFalse(TranscriptIntent.ifAtBottom.pins(atBottom: false))
    }

    func testNothingMovedAsksForNoFollow() {
        XCTAssertNil(TranscriptChange.none.intent)
    }

    /// Every change either asks for a follow or for nothing, and the one intent
    /// that depends on the reader only pins in one of the two positions.
    func testEveryChangeResolvesToAnIntent() {
        var pinnedAtBottom = 0
        var pinnedWhileUp = 0
        var unpinned = 0
        for change in [TranscriptChange.arrived, .landed, .none] {
            guard let intent = change.intent else {
                unpinned += 1
                continue
            }
            if intent.pins(atBottom: true) { pinnedAtBottom += 1 }
            if intent.pins(atBottom: false) { pinnedWhileUp += 1 }
        }
        XCTAssertEqual(pinnedAtBottom, 2, "a new row and a landing turn both follow a reader at the bottom")
        XCTAssertEqual(pinnedWhileUp, 1, "only a new row pulls a reader who scrolled up")
        XCTAssertEqual(unpinned, 1, "an unchanged key asks for nothing")
    }
}
