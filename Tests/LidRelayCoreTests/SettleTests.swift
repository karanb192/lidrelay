import XCTest
@testable import LidRelayCore

final class SettleTests: XCTestCase {
    /// A clock that only moves when the code under test waits.
    private final class Clock {
        var time = Date(timeIntervalSince1970: 0)
        var waits = 0
        func wait(_ seconds: TimeInterval) {
            time.addTimeInterval(seconds)
            waits += 1
        }
    }

    private func settle(_ readings: [Set<String>?], seconds: TimeInterval = 4, clock: Clock = Clock()) -> Set<String>? {
        var left = readings
        return Settle.read(
            until: clock.time.addingTimeInterval(seconds), every: 0.4,
            now: { clock.time }, wait: clock.wait,
            { left.isEmpty ? readings.last! : left.removeFirst() },
            done: { $0.isEmpty }
        )
    }

    func testAnEmptyFirstReadingReturnsWithoutWaiting() {
        let clock = Clock()
        XCTAssertEqual(settle([[]], clock: clock), [])
        XCTAssertEqual(clock.waits, 0)
    }

    /// The false "STILL PAIRED": the first reading still listed a device that the next one no longer did.
    func testADeviceListedOnlyInTheFirstReadingIsNotReportedAsHeld() {
        let clock = Clock()
        XCTAssertEqual(settle([["keyboard"], []], clock: clock), [])
        XCTAssertEqual(clock.waits, 1)
    }

    func testADeviceThatStaysListedIsReportedWhenTimeIsUp() {
        let clock = Clock()
        XCTAssertEqual(settle([["keyboard"]], seconds: 2, clock: clock), ["keyboard"])
        XCTAssertGreaterThanOrEqual(clock.waits, 4)
        XCTAssertLessThanOrEqual(clock.time.timeIntervalSince1970, 2.001)
    }

    func testAFailedReadingDoesNotEraseAnEarlierOne() {
        XCTAssertEqual(settle([["keyboard"], nil], seconds: 1), ["keyboard"])
    }

    func testNoReadingAtAllIsNil() {
        XCTAssertNil(settle([nil], seconds: 1))
    }

    func testADeadlineAlreadyPassedStillReadsOnce() {
        XCTAssertEqual(settle([["mouse"]], seconds: -1), ["mouse"])
    }
}
