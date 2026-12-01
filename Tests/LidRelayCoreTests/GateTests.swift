import XCTest
@testable import LidRelayCore

final class GateTests: XCTestCase {
    func testOneOperationAtATime() {
        var gate = Gate()
        XCTAssertNotNil(gate.begin())
        XCTAssertNil(gate.begin())
        XCTAssertFalse(gate.end())
        XCTAssertNotNil(gate.begin())
    }

    func testWakeWithNothingRunningMayTakeAtOnce() {
        var gate = Gate()
        XCTAssertTrue(gate.wake())
    }

    func testWakeDuringAnOperationRunsWhenItEnds() {
        var gate = Gate()
        _ = gate.begin()
        XCTAssertFalse(gate.wake())
        XCTAssertTrue(gate.end())
    }

    func testAQueuedWakeRunsOnlyOnce() {
        var gate = Gate()
        _ = gate.begin()
        _ = gate.wake()
        XCTAssertTrue(gate.end())
        _ = gate.begin()
        XCTAssertFalse(gate.end())
    }

    /// A screen wake queued behind a take, then the lid closes: the old take and the old wake must both be
    /// dead, so nothing pairs again until a fresh wake arrives.
    func testSleepVoidsTheRunningTakeAndTheWakeQueuedBehindIt() throws {
        var gate = Gate()
        let ticket = try XCTUnwrap(gate.begin())
        XCTAssertFalse(gate.wake())
        gate.sleep()
        XCTAssertFalse(gate.isCurrent(ticket))
        XCTAssertFalse(gate.end())
        XCTAssertTrue(gate.wake())
    }

    /// The Mac wakes while the take that sleep cut off is still winding down: that fresh wake is honoured.
    func testAWakeAfterSleepSurvivesTheOldOperationsEnd() throws {
        var gate = Gate()
        let ticket = try XCTUnwrap(gate.begin())
        gate.sleep()
        XCTAssertFalse(gate.wake())
        XCTAssertFalse(gate.isCurrent(ticket))
        XCTAssertTrue(gate.end())
    }

    func testATicketFromBeforeSleepNeverBecomesCurrentAgain() throws {
        var gate = Gate()
        let ticket = try XCTUnwrap(gate.begin())
        _ = gate.end()
        gate.sleep()
        let next = try XCTUnwrap(gate.begin())
        XCTAssertFalse(gate.isCurrent(ticket))
        XCTAssertTrue(gate.isCurrent(next))
    }
}
