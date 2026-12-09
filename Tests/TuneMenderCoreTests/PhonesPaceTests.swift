import XCTest
@testable import TuneMenderCore

final class PhonesPaceTests: XCTestCase {
    /// The room writes `written` frames a turn, the headphones take `taken`: what waits for them over `turns`.
    private func run(written: Int, writeEvery: Int = 1, taken: Int, every: Int = 1, turns: Int, startWith: Int) -> (least: Int, most: Int, last: Int, dry: Int, jumps: Int, mended: Int) {
        let ring = SoundRing(capacity: 32_768)
        var block = [Float](repeating: 0.5, count: 4096), out = [Float](repeating: 0, count: 4096), other = out
        var seeded = 0
        while seeded < startWith {
            let piece = min(4096, startWith - seeded)
            block.withUnsafeBufferPointer { ring.write(left: $0.baseAddress!, right: $0.baseAddress!, count: piece) }
            seeded += piece
        }
        var pace = PhonesPace(), steps = [PhonesPace.Step: Int]()
        var primed = false, least = Int.max, most = 0, dry = 0, jumps = 0
        for turn in 0..<turns {
            if turn % writeEvery == 0 { block.withUnsafeBufferPointer { ring.write(left: $0.baseAddress!, right: $0.baseAddress!, count: written) } }
            guard turn % every == 0 else { continue }
            let waiting = ring.count
            var count = taken
            let step = pace.step(waiting: waiting, count: taken, written: written, primed: primed)
            if turn > turns / 2 { steps[step, default: 0] += 1 }
            switch step {
            case .wait: continue
            case .start(let keep): ring.trim(to: keep); primed = true
            case .jump(let keep): ring.trim(to: keep); jumps += 1
            case .drop: ring.skip(1)
            case .stretch: count = taken - 1
            case .plain: break
            }
            if turn > turns / 2 { least = min(least, ring.count); most = max(most, ring.count) }
            let got = out.withUnsafeMutableBufferPointer { left in other.withUnsafeMutableBufferPointer { right in ring.read(left: left.baseAddress!, right: right.baseAddress!, count: count) } }
            if got < count { primed = false; dry += 1 }
        }
        return (least, most, ring.count, dry, jumps, (steps[.drop] ?? 0) + (steps[.stretch] ?? 0))
    }

    func testSoundPiledUpAtTheStartIsNotKeptWaiting() {
        // A quarter of a second was there before the headphones took their first frame, as when they start late.
        let result = run(written: 512, taken: 512, turns: 400, startWith: 11_000)
        XCTAssertLessThanOrEqual(result.most, PhonesPace.wanted(512) + 768)
        XCTAssertEqual(result.dry, 0)
    }

    func testHeadphonesThatRunSlowerDoNotFallBehind() {
        // They take 511 frames when the room writes 512: two thousandths slower, far more than any two cards differ.
        let result = run(written: 512, taken: 511, turns: 20_000, startWith: 0)
        XCTAssertLessThanOrEqual(result.most, PhonesPace.wanted(511) + 768, "held near what is wanted, not left to pile up")
        XCTAssertEqual(result.dry, 0)
        XCTAssertEqual(result.jumps, 0, "taken back a frame at a time, never thrown away")
    }

    func testHeadphonesThatRunFasterDoNotRunDry() {
        let result = run(written: 511, taken: 512, turns: 20_000, startWith: 0)
        XCTAssertEqual(result.dry, 0)
        XCTAssertGreaterThanOrEqual(result.least, 512)
    }

    func testHeadphonesThatTakeBigPiecesAreServed() {
        // A wireless output asking for 2048 frames once in four turns of the room.
        let result = run(written: 512, taken: 2048, every: 4, turns: 8000, startWith: 0)
        XCTAssertEqual(result.dry, 0)
        XCTAssertLessThanOrEqual(result.most, PhonesPace.wanted(2048) + 768)
    }

    func testARoomThatHandsOverBigPiecesDoesNotStarveTheHeadphones() {
        // The room writes 2048 frames once in four turns, the headphones take 512 every turn: the same rate.
        let result = run(written: 2048, writeEvery: 4, taken: 512, turns: 8000, startWith: 0)
        XCTAssertEqual(result.dry, 0)
        XCTAssertEqual(result.mended, 0, "the same rate on both sides: nothing to take back")
    }

    func testBigPiecesFromARoomThatRunsSlowerNeverRunDry() {
        // 1023 frames written once in four turns against 256 taken every turn: unequal pieces and a clock that
        // drifts a thousandth, ten times more than two cards do.
        let result = run(written: 1023, writeEvery: 4, taken: 256, turns: 60_000, startWith: 0)
        XCTAssertEqual(result.dry, 0)
        XCTAssertGreaterThan(result.mended, 0)
    }

    func testBigPiecesFromARoomThatRunsFasterDoNotPileUp() {
        let result = run(written: 1025, writeEvery: 4, taken: 256, turns: 60_000, startWith: 0)
        XCTAssertEqual(result.dry, 0)
        XCTAssertEqual(result.jumps, 0)
        XCTAssertLessThanOrEqual(result.most, PhonesPace.wanted(256, written: 1025) + 768)
    }

    func testPiecesOfDifferentSizesAtTheSameRateAreLeftAlone() {
        // 1024 written once in two turns, 512 taken every turn: what waits goes up and down, and no clock drifts.
        let result = run(written: 1024, writeEvery: 2, taken: 512, turns: 8000, startWith: 0)
        XCTAssertEqual(result.dry, 0)
        XCTAssertEqual(result.mended, 0)
    }
}
