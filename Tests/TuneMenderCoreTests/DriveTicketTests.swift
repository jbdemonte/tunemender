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

    func testARevocationWhileTheDriveIsReadCounts() {
        // The card leaves and comes back while the drive is being read: the read says "A" again, the
        // ticket was revoked meanwhile, and that wins.
        final class Box: @unchecked Sendable { weak var ticket: DriveTicket? }
        let box = Box()
        let ticket = DriveTicket(path: "/Volumes/CARD", identity: "A", read: { _ in box.ticket?.revoke(); return "A" })
        box.ticket = ticket
        XCTAssertFalse(ticket.isValid)
    }

    func testSplitCueIsNeverTakenUpByHeadphonesThatLeft() {
        var guarded = SplitCueGuard()
        // The usual split, with no second output ever: allowed.
        guarded.before(splitCue: true, phonesListed: false)
        XCTAssertTrue(guarded.allows(splitCue: true))
        guarded.after(phonesOpened: false)

        // Headphones on their own output, then they fail to open again while still listed, then leave
        // the list: held all along, even though the last start had no headphones open.
        guarded.before(splitCue: true, phonesListed: true); guarded.after(phonesOpened: true)
        guarded.before(splitCue: true, phonesListed: true); guarded.after(phonesOpened: false)
        guarded.before(splitCue: true, phonesListed: false)
        XCTAssertFalse(guarded.allows(splitCue: true))
        guarded.after(phonesOpened: false)
        // Back in the list but still refusing to open: still held.
        guarded.before(splitCue: true, phonesListed: true); guarded.after(phonesOpened: false)
        guarded.before(splitCue: true, phonesListed: false)
        XCTAssertFalse(guarded.allows(splitCue: true))
        // They really open again: let go of.
        guarded.before(splitCue: true, phonesListed: true); guarded.after(phonesOpened: true)
        XCTAssertFalse(guarded.held)
        // Gone again, then the switch is touched: allowed, as asked by hand.
        guarded.before(splitCue: true, phonesListed: false)
        XCTAssertTrue(guarded.held)
        guarded.reset()
        guarded.before(splitCue: true, phonesListed: false)
        XCTAssertTrue(guarded.allows(splitCue: true))
        XCTAssertFalse(guarded.allows(splitCue: false))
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
