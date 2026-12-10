import XCTest
@testable import TuneMenderCore

final class CrossfeedTests: XCTestCase {
    private let rate = 44_100.0

    private func sine(_ hertz: Double, seconds: Double, rate: Double, amplitude: Float = 0.5) -> [Float] {
        (0..<Int(seconds * rate)).map { amplitude * Float(sin(2 * .pi * hertz * Double($0) / rate)) }
    }

    private func render(_ crossfeed: inout Crossfeed, _ left: inout [Float], _ right: inout [Float], block: Int = 512) {
        var at = 0
        while at < left.count {
            let count = min(block, left.count - at)
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    crossfeed.process(left: l.baseAddress! + at, right: r.baseAddress! + at, count: count)
                }
            }
            at += count
        }
    }

    private func rms(_ samples: [Float], from: Int) -> Double {
        var sum = 0.0
        for index in from..<samples.count { sum += Double(samples[index]) * Double(samples[index]) }
        return (sum / Double(samples.count - from)).squareRoot()
    }

    /// The magnitude of the one-pole low-pass of the other side, as `Crossfeed` makes it.
    private func lowPassMagnitude(_ hertz: Double, rate: Double) -> Double {
        let a = 1 - exp(-2 * Double.pi * Crossfeed.corner / rate)
        let w = 2 * Double.pi * hertz / rate
        let real = 1 - (1 - a) * cos(w)
        let imaginary = (1 - a) * sin(w)
        return a / (real * real + imaginary * imaginary).squareRoot()
    }

    private func decibels(_ ratio: Double) -> Double { 20 * log10(ratio) }

    // MARK: Levels

    func testACentredSoundKeepsItsLevelAt200Hz() {
        let input = sine(200, seconds: 1, rate: rate)
        var left = input, right = input
        var crossfeed = Crossfeed(sampleRate: rate, strength: .light)
        render(&crossfeed, &left, &right)
        let heard = rms(left, from: input.count / 2) / rms(input, from: input.count / 2)
        XCTAssertEqual(decibels(heard), 0, accuracy: 0.5)
        // The two sides stay together.
        XCTAssertEqual(left, right)
    }

    func testASoundOnTheLeftAppearsOnTheRightAtTheExpectedLevel() {
        let input = sine(200, seconds: 1, rate: rate)
        for strength in [Crossfeed.Strength.light, .strong] {
            var left = input
            var right = [Float](repeating: 0, count: input.count)
            var crossfeed = Crossfeed(sampleRate: rate, strength: strength)
            render(&crossfeed, &left, &right)
            let heard = rms(right, from: input.count / 2) / rms(input, from: input.count / 2)
            let gain = Double(strength.gain)
            let expected = gain * Double(crossfeed.outputScale) * lowPassMagnitude(200, rate: rate)
            XCTAssertEqual(decibels(heard), decibels(expected), accuracy: 1, "\(strength)")
            // The left side keeps the direct sound, reduced as the whole output is.
            let direct = rms(left, from: input.count / 2) / rms(input, from: input.count / 2)
            XCTAssertEqual(direct, Double(crossfeed.outputScale), accuracy: 0.01, "\(strength)")
            // What the other side lets in is the level asked for, before the whole output is reduced.
            let ratio = rms(right, from: input.count / 2) / rms(left, from: input.count / 2)
            XCTAssertEqual(decibels(ratio), strength.decibels, accuracy: 1, "\(strength)")
        }
    }

    func testTheOtherSideIsMuchQuieterAt5kHz() {
        for strength in [Crossfeed.Strength.light, .strong] {
            var quiet = sine(200, seconds: 1, rate: rate)
            var heardQuiet = [Float](repeating: 0, count: quiet.count)
            var high = sine(5_000, seconds: 1, rate: rate)
            var heardHigh = [Float](repeating: 0, count: high.count)
            var crossfeed = Crossfeed(sampleRate: rate, strength: strength)
            render(&crossfeed, &quiet, &heardQuiet)
            render(&crossfeed, &high, &heardHigh)
            let low = rms(heardQuiet, from: quiet.count / 2) / rms(quiet, from: quiet.count / 2)
            let top = rms(heardHigh, from: high.count / 2) / rms(high, from: high.count / 2)
            XCTAssertLessThan(decibels(top), decibels(low) - 10, "\(strength)")
        }
    }

    func testCentreAtAnotherRate() {
        let rate = 48_000.0
        let input = sine(200, seconds: 1, rate: rate)
        var left = input, right = input
        var crossfeed = Crossfeed(sampleRate: rate, strength: .strong)
        render(&crossfeed, &left, &right)
        let heard = rms(left, from: input.count / 2) / rms(input, from: input.count / 2)
        XCTAssertEqual(decibels(heard), 0, accuracy: 0.5)
    }

    // MARK: Off, silence, state

    func testOffLeavesEverySampleAsItIs() {
        var input = sine(1_000, seconds: 0.2, rate: rate)
        let left = input
        let right = input.map { $0 * 0.5 }
        var outLeft = left, outRight = right
        var crossfeed = Crossfeed(sampleRate: rate, strength: .off)
        render(&crossfeed, &outLeft, &outRight)
        XCTAssertEqual(outLeft, left)
        XCTAssertEqual(outRight, right)
    }

    func testSilenceStaysSilence() {
        var left = [Float](repeating: 0, count: 44_100)
        var right = [Float](repeating: 0, count: 44_100)
        var crossfeed = Crossfeed(sampleRate: rate, strength: .strong)
        render(&crossfeed, &left, &right)
        XCTAssertTrue(left.allSatisfy { $0 == 0 })
        XCTAssertTrue(right.allSatisfy { $0 == 0 })
    }

    func testTheStateIsKeptFromOneCallToTheNext() {
        var signal = sine(700, seconds: 0.5, rate: rate)
        let left = signal
        let right = signal.map { $0 * -0.3 }
        var oneLeft = left, oneRight = right
        var blockLeft = left, blockRight = right
        var one = Crossfeed(sampleRate: rate, strength: .light)
        var blocks = Crossfeed(sampleRate: rate, strength: .light)
        render(&one, &oneLeft, &oneRight, block: left.count)
        render(&blocks, &blockLeft, &blockRight, block: 37)
        XCTAssertEqual(oneLeft, blockLeft)
        XCTAssertEqual(oneRight, blockRight)
    }

    func testResetStartsFromSilence() {
        var left = sine(200, seconds: 0.2, rate: rate)
        var right = left
        var crossfeed = Crossfeed(sampleRate: rate, strength: .light)
        render(&crossfeed, &left, &right)
        crossfeed.reset()
        var silence = [Float](repeating: 0, count: 1_000)
        var other = silence
        render(&crossfeed, &silence, &other)
        XCTAssertTrue(silence.allSatisfy { $0 == 0 })
        XCTAssertTrue(other.allSatisfy { $0 == 0 })
    }
}
