import XCTest
@testable import TuneMenderCore

final class DriveTicketTests: XCTestCase {
    /// What the system would say of the drive, and the time, both set by the test.
    private final class World: @unchecked Sendable {
        let lock = NSLock()
        var identity: String? = "A"
        var time = 100.0
        var reads = 0
        func read(_ path: String) -> String? { lock.lock(); defer { lock.unlock() }; reads += 1; return identity }
        func now() -> Double { lock.lock(); defer { lock.unlock() }; return time }
    }

    func testATicketIsValidOnlyWhileThatVeryDriveIsThere() {
        let world = World()
        let ticket = DriveTicket(path: "/Volumes/CARD", identity: "A", read: world.read)
        XCTAssertTrue(ticket.isValid)
        world.identity = "B"
        XCTAssertFalse(ticket.isValid, "another card at the same place")
        world.identity = "A"
        XCTAssertTrue(ticket.isValid)
        world.identity = nil
        XCTAssertFalse(ticket.isValid, "a drive that says nothing of itself is not the same")
        world.identity = "A"
        ticket.revoke()
        XCTAssertFalse(ticket.isValid, "the system said it left: the same card back is not enough")
    }

    func testTheCheckBeforeAWriteNeverUsesALookOfAMomentAgo() {
        let world = World()
        let flag = CancelFlag(clock: world.now)
        flag.follows(DriveTicket(path: "/Volumes/CARD", identity: "A", read: world.read))
        XCTAssertFalse(flag.isCancelled)
        XCTAssertTrue(flag.driveHere)
        // Swapped a few milliseconds later: the loops have not looked again yet, a write does.
        world.identity = "B"; world.time += 0.01
        XCTAssertFalse(flag.isCancelled, "the loops look at most every tenth of a second")
        let before = world.reads
        XCTAssertFalse(flag.driveHere, "a write looks now")
        XCTAssertEqual(world.reads, before + 1)
        // A tenth of a second later the loops see it too, and the job stays stopped.
        world.time += 0.1
        XCTAssertTrue(flag.isCancelled)
        world.identity = "A"; world.time += 1
        XCTAssertTrue(flag.isCancelled)
    }

    func testAFlagWithoutADriveOnlyStopsByHand() {
        let flag = CancelFlag()
        XCTAssertFalse(flag.isCancelled)
        XCTAssertTrue(flag.driveHere)
        flag.cancel()
        XCTAssertTrue(flag.isCancelled)
    }

    func testTheIdentityOfARealVolumeIsRead() {
        XCTAssertNotNil(VolumeIdentity.now(at: NSTemporaryDirectory()))
    }
}
