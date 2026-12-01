import XCTest
@testable import LidRelayCore

final class HelperRunnerTests: XCTestCase {
    private func soon(_ seconds: TimeInterval = 5) -> Date { Date().addingTimeInterval(seconds) }

    func testAQueryReturnsWhatTheToolPrinted() {
        let out = HelperRunner().query("/bin/echo", ["hello"], until: soon())
        XCTAssertTrue(out.ok)
        XCTAssertEqual(out.text, "hello")
    }

    func testANonZeroExitIsAFailure() {
        XCTAssertFalse(HelperRunner().query("/usr/bin/false", [], until: soon()).ok)
    }

    func testAToolThatMissesItsDeadlineIsStopped() {
        let started = Date()
        let out = HelperRunner().query("/bin/sleep", ["5"], until: soon(0.3))
        XCTAssertFalse(out.ok)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    func testAnExpiredDeadlineStartsNothing() {
        XCTAssertFalse(HelperRunner().query("/bin/echo", ["hello"], until: Date().addingTimeInterval(-1)).ok)
    }

    func testAChangeRunsUnderTheCurrentTicket() {
        let runner = HelperRunner()
        var gate = Gate()
        let ticket = gate.begin()!
        XCTAssertTrue(runner.change("/bin/echo", ["unpair"], ticket: ticket, until: soon()).ok)
    }

    /// The gap a manual Release fell through: its worker ran after the Mac had slept and woken again.
    /// A change must be refused under the old ticket even though the runner is running again.
    func testAChangeFromBeforeSleepIsRefusedAfterWake() {
        let runner = HelperRunner()
        var gate = Gate()
        let ticket = gate.begin()!
        gate.sleep()
        runner.suspend(epoch: gate.epoch)
        runner.resume()
        XCTAssertFalse(runner.isLive(ticket))
        XCTAssertFalse(runner.change("/bin/echo", ["unpair"], ticket: ticket, until: soon()).ok)
        XCTAssertTrue(runner.change("/bin/echo", ["unpair"], ticket: gate.epoch, until: soon()).ok)
    }

    func testEverythingButTheSleepNoticesOwnWorkIsRefusedWhileGoingToSleep() {
        let runner = HelperRunner()
        var gate = Gate()
        let ticket = gate.begin()!
        gate.sleep()
        runner.suspend(epoch: gate.epoch)
        XCTAssertFalse(runner.query("/bin/echo", ["state"], until: soon()).ok)
        XCTAssertFalse(runner.change("/bin/echo", ["pair"], ticket: ticket, until: soon(), duringSleep: true).ok)
        XCTAssertTrue(runner.change("/bin/echo", ["unpair"], ticket: gate.epoch, until: soon(), duringSleep: true).ok)
        XCTAssertTrue(runner.query("/bin/echo", ["paired"], until: soon(), duringSleep: true).ok)
    }

    func testSuspendStopsAToolInFlight() {
        let runner = HelperRunner()
        let done = expectation(description: "the tool was stopped")
        let started = Date()
        DispatchQueue.global().async {
            let out = runner.change("/bin/sleep", ["5"], ticket: 0, until: Date().addingTimeInterval(10))
            XCTAssertFalse(out.ok)
            done.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.3)
        runner.suspend(epoch: 1)
        wait(for: [done], timeout: 3)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    func testAnInteractiveToolWaitsInsteadOfReadingEndOfFile() {
        // `cat` returns at once on end-of-file. Held open, it has to be stopped by the deadline.
        let runner = HelperRunner()
        XCTAssertTrue(runner.change("/bin/cat", [], ticket: 0, until: soon()).ok)
        let started = Date()
        XCTAssertFalse(runner.change("/bin/cat", [], ticket: 0, until: soon(0.4), interactive: true).ok)
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.3)
    }

    func testAToolsErrorTextIsKeptWhenItIsStopped() {
        let out = HelperRunner().change("/bin/sh", ["-c", "echo 'Type pin code' >&2; exec sleep 5"], ticket: 0,
                                        until: soon(0.5), interactive: true)
        XCTAssertFalse(out.ok)
        XCTAssertTrue(out.text.contains("Type pin code"))
    }
}
