import XCTest
@testable import TuneMenderCore

final class PhonesPaceTests: XCTestCase {
    /// The room writes `written` frames a turn, the headphones take `taken`: what waits for them over `turns`.
    private func run(written: Int, taken: Int, every: Int = 1, turns: Int, startWith: Int) -> (least: Int, most: Int, last: Int, dry: Int, jumps: Int) {
        let ring = SoundRing(capacity: 32_768)
        var block = [Float](repeating: 0.5, count: 4096), out = [Float](repeating: 0, count: 4096), other = out
        block.withUnsafeBufferPointer { ring.write(left: $0.baseAddress!, right: $0.baseAddress!, count: min(startWith, 4096)) }
        if startWith > 4096 { block.withUnsafeBufferPointer { ring.write(left: $0.baseAddress!, right: $0.baseAddress!, count: startWith - 4096) } }
        var primed = false, least = Int.max, most = 0, dry = 0, jumps = 0
        for turn in 0..<turns {
            block.withUnsafeBufferPointer { ring.write(left: $0.baseAddress!, right: $0.baseAddress!, count: written) }
            guard turn % every == 0 else { continue }
            let waiting = ring.count
            var count = taken
            switch PhonesPace.step(waiting: waiting, count: taken, primed: primed) {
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
        return (least, most, ring.count, dry, jumps)
    }

    func testSoundPiledUpAtTheStartIsNotKeptWaiting() {
        // A quarter of a second was there before the headphones took their first frame, as when they start late.
        let result = run(written: 512, taken: 512, turns: 400, startWith: 11_000)
        XCTAssertLessThanOrEqual(result.most, PhonesPace.wanted(512) + 512)
        XCTAssertEqual(result.dry, 0)
    }

    func testHeadphonesThatRunSlowerDoNotFallBehind() {
        // They take 511 frames when the room writes 512: two thousandths slower, far more than any two cards differ.
        let result = run(written: 512, taken: 511, turns: 20_000, startWith: 0)
        XCTAssertLessThanOrEqual(result.most, PhonesPace.wanted(511) + 512, "held near what is wanted, not left to pile up")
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
        XCTAssertLessThanOrEqual(result.most, PhonesPace.wanted(2048) + 512)
    }
}
