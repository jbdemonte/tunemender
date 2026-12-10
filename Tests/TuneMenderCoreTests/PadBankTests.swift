import XCTest
@testable import TuneMenderCore

final class PadBankTests: XCTestCase {
    private let rate = 44_100.0

    /// A flat sound, written through the same path a decoded file takes.
    private func sound(seconds: Double, value: Float, sampleRate: Double? = nil) -> TrackSamples {
        let rate = sampleRate ?? self.rate
        let count = Int(seconds * rate)
        let samples = TrackSamples(rate: rate, capacity: count)
        let left = [Float](repeating: value, count: count)
        left.withUnsafeBufferPointer { buffer in
            samples.append(left: buffer.baseAddress!, right: buffer.baseAddress!, count: count)
        }
        samples.finish()
        return samples
    }

    private func render(_ bank: PadBank, _ left: inout [Float], _ right: inout [Float], from: Int, count: Int) {
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                bank.mix(into: l.baseAddress! + from, right: r.baseAddress! + from, count: count)
            }
        }
    }

    private func peak(_ samples: ArraySlice<Float>) -> Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    func testOneShotPlaysOnceAndStops() {
        let bank = PadBank(sampleRate: rate)
        bank.setSamples(0, sound(seconds: 0.05, value: 0.5))
        bank.setMode(0, .oneShot)
        bank.setVolume(0, 1)
        bank.trigger(0)
        var left = [Float](repeating: 0, count: Int(0.1 * rate)), right = left
        var at = 0
        while at + 512 <= left.count {
            render(bank, &left, &right, from: at, count: 512)
            at += 512
        }
        XCTAssertGreaterThan(peak(left[1_000..<2_000]), 0.4)
        XCTAssertLessThan(peak(left[Int(0.06 * rate)...]), 1e-4, "the one shot does not repeat")
        XCTAssertFalse(bank.isSounding(0))
    }

    func testWhileHeldStopsAtTheRelease() {
        let bank = PadBank(sampleRate: rate)
        bank.setSamples(1, sound(seconds: 0.5, value: 0.5))
        bank.setMode(1, .whileHeld)
        bank.setVolume(1, 1)
        bank.trigger(1)
        var left = [Float](repeating: 0, count: Int(0.1 * rate)), right = left
        render(bank, &left, &right, from: 0, count: Int(0.02 * rate))
        XCTAssertGreaterThan(peak(left[0..<Int(0.02 * rate)]), 0.4)
        bank.release(1)
        render(bank, &left, &right, from: Int(0.02 * rate), count: Int(0.08 * rate))
        XCTAssertLessThan(peak(left[Int(0.03 * rate)...]), 1e-4)
        XCTAssertFalse(bank.isSounding(1))
    }

    func testLoopKeepsPlayingPastTheEndUntilPressedAgain() {
        let bank = PadBank(sampleRate: rate)
        bank.setSamples(2, sound(seconds: 0.05, value: 0.5))
        bank.setMode(2, .loop)
        bank.setVolume(2, 1)
        bank.trigger(2)
        var left = [Float](repeating: 0, count: Int(0.2 * rate)), right = left
        var at = 0
        while at + 512 <= left.count {
            render(bank, &left, &right, from: at, count: 512)
            at += 512
        }
        XCTAssertGreaterThan(peak(left[Int(0.15 * rate)...]), 0.4, "the loop comes round again")
        XCTAssertTrue(bank.isSounding(2))
        bank.trigger(2)
        var tailLeft = [Float](repeating: 0, count: Int(0.05 * rate)), tailRight = tailLeft
        render(bank, &tailLeft, &tailRight, from: 0, count: tailLeft.count)
        XCTAssertLessThan(peak(tailLeft[Int(0.02 * rate)...]), 1e-4)
        XCTAssertFalse(bank.isSounding(2))
    }

    func testSoundAndVolumeAreTakenFromTheLatestExchange() {
        let bank = PadBank(sampleRate: rate)
        bank.setSamples(3, sound(seconds: 0.2, value: 0.5))
        bank.setSamples(3, sound(seconds: 0.2, value: 0.25))
        bank.setMode(3, .oneShot)
        bank.setVolume(3, 0.5)
        bank.trigger(3)
        var left = [Float](repeating: 0, count: Int(0.05 * rate)), right = left
        render(bank, &left, &right, from: 0, count: left.count)
        XCTAssertEqual(left[2_000], 0.125, accuracy: 0.01)
    }

    func testMixEngineAddsThePadsBeforeTheLimiterAndRecordsThem() {
        let engine = MixEngine(sampleRate: rate)
        let tape = SoundRing(capacity: 8_192)
        engine.recorder = tape
        engine.padBank.setSamples(0, sound(seconds: 0.2, value: 0.5))
        engine.padBank.setMode(0, .oneShot)
        engine.padBank.setVolume(0, 1)
        engine.padBank.trigger(0)
        var roomLeft = [Float](repeating: 0, count: 512), roomRight = roomLeft
        var cueLeft = roomLeft, cueRight = roomLeft
        roomLeft.withUnsafeMutableBufferPointer { l in
            roomRight.withUnsafeMutableBufferPointer { r in
                cueLeft.withUnsafeMutableBufferPointer { cl in
                    cueRight.withUnsafeMutableBufferPointer { cr in
                        engine.render(count: 512, mainLeft: l.baseAddress!, mainRight: r.baseAddress!,
                                      cueLeft: cl.baseAddress!, cueRight: cr.baseAddress!)
                    }
                }
            }
        }
        XCTAssertGreaterThan(peak(roomLeft[...]), 0.1, "the pad goes out to the room")
        XCTAssertEqual(tape.count, 512, "the pads are in the recording")
    }

    func testPadsAreResampledToTheMixRate() {
        let bank = PadBank(sampleRate: rate)
        // A sound read at half the rate of the mix: its half-second must still last half a second.
        bank.setSamples(4, sound(seconds: 0.5, value: 0.5, sampleRate: rate / 2))
        bank.setMode(4, .oneShot)
        bank.setVolume(4, 1)
        bank.trigger(4)
        var left = [Float](repeating: 0, count: Int(0.6 * rate)), right = left
        var at = 0
        while at + 512 <= left.count {
            render(bank, &left, &right, from: at, count: 512)
            at += 512
        }
        XCTAssertGreaterThan(peak(left[Int(0.45 * rate)..<Int(0.48 * rate)]), 0.4)
        XCTAssertLessThan(peak(left[Int(0.51 * rate)...]), 1e-4)
    }
}
