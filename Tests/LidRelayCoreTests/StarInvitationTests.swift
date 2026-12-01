import XCTest
@testable import LidRelayCore

final class StarInvitationTests: XCTestCase {
    func testItFallsDueOnTheFifthArrivalOnly() {
        var invitation = StarInvitation()
        let answers = (1...12).map { _ in invitation.arrival() }
        XCTAssertEqual(answers.firstIndex(of: true), StarInvitation.dueAt - 1)
        XCTAssertEqual(answers.filter { $0 }.count, 1)
    }

    func testAStoredInvitationNeverRepeats() {
        var invitation = StarInvitation(arrivals: 2, invited: true)
        XCTAssertFalse((1...10).contains { _ in invitation.arrival() })
        XCTAssertEqual(invitation.arrivals, 2)
    }

    func testTheCountCarriesOverARestart() {
        var first = StarInvitation()
        for _ in 1...3 { XCTAssertFalse(first.arrival()) }
        var second = StarInvitation(arrivals: first.arrivals, invited: first.invited)
        XCTAssertFalse(second.arrival())
        XCTAssertTrue(second.arrival())
    }

    func testACountAlreadyPastTheMarkInvitesOnce() {
        var invitation = StarInvitation(arrivals: 40, invited: false)
        XCTAssertTrue(invitation.arrival())
        XCTAssertFalse(invitation.arrival())
    }
}
