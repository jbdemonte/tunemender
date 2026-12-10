import XCTest
@testable import TuneMenderCore

final class MixEffectsTests: XCTestCase {
    private let rate = 44_100.0

    /// A stretch of signal processed with the same knobs.
    private struct Stretch {
        var seconds: Double
        var wet: Float = 1
        var period = 0.5
        var beats = 1.0
        var feeding = true
    }

    /// The signal run through the effect in blocks of `block` samples; each stretch starts a new block.
    private func render(_ effect: MixEffect, _ left: [Float], _ right: [Float], block: Int = 512, _ stretches: [Stretch]) -> ([Float], [Float]) {
        var left = left, right = right
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                var at = 0
                for stretch in stretches {
                    let end = min(l.count, at + Int((stretch.seconds * rate).rounded()))
                    while at < end {
                        let count = min(block, end - at)
                        effect.process(left: l.baseAddress! + at, right: r.baseAddress! + at, count: count, wet: stretch.wet,
                                       period: stretch.period, beats: stretch.beats, feeding: stretch.feeding)
                        at += count
                    }
                }
            }
        }
        return (left, right)
    }

    private func render(_ effect: MixEffect, _ left: [Float], _ right: [Float], block: Int = 512, wet: Float = 1,
                        period: Double = 0.5, beats: Double = 1, feeding: Bool = true) -> ([Float], [Float]) {
        render(effect, left, right, block: block, [Stretch(seconds: Double(left.count) / rate, wet: wet, period: period, beats: beats, feeding: feeding)])
    }

    private func sine(_ hertz: Double, seconds: Double, amplitude: Float = 1) -> [Float] {
        (0..<Int(seconds * rate)).map { amplitude * Float(sin(2 * .pi * hertz * Double($0) / rate)) }
    }

    /// White noise that is the same on every run.
    private func noise(seconds: Double, seed: UInt64, amplitude: Float = 0.5) -> [Float] {
        var state = seed
        return (0..<Int(seconds * rate)).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return amplitude * (Float(state >> 40) / Float(1 << 24) * 2 - 1)
        }
    }

    private func silence(seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }

    /// The largest sample, or infinity if any is not a number: plain loops, as the tests run in a debug build.
    private func peak(_ samples: ArraySlice<Float>) -> Float {
        samples.withUnsafeBufferPointer { buffer in
            var largest: Float = 0, index = 0
            while index < buffer.count {
                let size = abs(buffer[index])
                if !size.isFinite { return .infinity }
                largest = max(largest, size)
                index += 1
            }
            return largest
        }
    }

    private func peak(_ samples: [Float]) -> Float { peak(samples[...]) }

    private func largestDifference(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float {
        a.withUnsafeBufferPointer { first in
            b.withUnsafeBufferPointer { second in
                var largest: Float = 0, index = 0
                while index < min(first.count, second.count) {
                    largest = max(largest, abs(first[index] - second[index]))
                    index += 1
                }
                return largest
            }
        }
    }

    private func largestDifference(_ a: [Float], _ b: [Float]) -> Float { largestDifference(a[...], b[...]) }

    private func correlation(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Double {
        var both = 0.0, first = 0.0, second = 0.0
        for (x, y) in zip(a, b) {
            both += Double(x * y)
            first += Double(x * x)
            second += Double(y * y)
        }
        return both / (first * second).squareRoot()
    }

    // MARK: Every effect

    func testWetZeroLeavesTheSignalAlone() {
        for sampleRate in [44_100.0, 48_000, 96_000] {
            for kind in EffectKind.allCases {
                let effect = MixEffects.make(kind, sampleRate: sampleRate)
                let left = noise(seconds: 0.2, seed: 1), right = noise(seconds: 0.2, seed: 2)
                let (outLeft, outRight) = render(effect, left, right, block: 256, wet: 0)
                XCTAssertLessThanOrEqual(largestDifference(outLeft, left), 1e-6, "\(kind) at \(sampleRate)")
                XCTAssertLessThanOrEqual(largestDifference(outRight, right), 1e-6, "\(kind) at \(sampleRate)")
            }
        }
    }

    func testEveryEffectChangesTheSoundWhenWet() {
        let input = zip(noise(seconds: 0.5, seed: 3), sine(220, seconds: 0.5, amplitude: 0.5)).map { 0.3 * $0 + $1 }
        for kind in EffectKind.allCases {
            let (output, _) = render(MixEffects.make(kind, sampleRate: rate), input, input, wet: 1, beats: 0.25)
            let change = zip(output, input).dropFirst(4_410).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
            let energy = input.dropFirst(4_410).reduce(0) { $0 + $1 * $1 }
            XCTAssertGreaterThan(change, 0.05 * energy, "\(kind)")
        }
    }

    func testLoudSignalsStayBounded() {
        let trainSpacing = Int(0.1 * rate)
        let train = (0..<Int(rate)).map { $0 % trainSpacing == 0 ? Float(1) : 0 }
        // 1225 Hz is where the combs of the longest reverb pile up the most.
        let cases: [([Float], Double, Double)] = [
            (sine(50, seconds: 3), 0.5, 1),
            (sine(1_225, seconds: 1), 2, 4),
            (sine(9_000, seconds: 0.5), 0.25, 0.125),
            (train, 0.25, 0.5),
        ]
        for kind in EffectKind.allCases {
            for (input, period, beats) in cases {
                let (left, right) = render(MixEffects.make(kind, sampleRate: rate), input, input, wet: 1, period: period, beats: beats)
                // A NaN or an infinity counts as infinitely loud.
                XCTAssertLessThanOrEqual(max(peak(left), peak(right)), 4, "\(kind) period \(period) beats \(beats)")
            }
        }
    }

    func testBlockSizeDoesNotChangeTheOutput() {
        let left = noise(seconds: 1.1, seed: 4), right = noise(seconds: 1.1, seed: 5)
        // Knobs that move between stretches: the glides, crossings, engaging and the tail all take part.
        let stretches = [
            Stretch(seconds: 0.3, wet: 0.8, period: 0.5, beats: 0.5),
            Stretch(seconds: 0.2, wet: 0.3, period: 0.4, beats: 0.25),
            Stretch(seconds: 0.1, wet: 0, period: 0.4, beats: 0.25),
            Stretch(seconds: 0.2, wet: 1, period: 0.4, beats: 1),
            Stretch(seconds: 0.3, wet: 1, period: 0.4, beats: 1, feeding: false),
        ]
        for kind in EffectKind.allCases {
            let reference = render(MixEffects.make(kind, sampleRate: rate), left, right, block: 64, stretches)
            for block in [512, 333] {
                let other = render(MixEffects.make(kind, sampleRate: rate), left, right, block: block, stretches)
                XCTAssertLessThanOrEqual(largestDifference(other.0, reference.0), 1e-5, "\(kind) in blocks of \(block)")
                XCTAssertLessThanOrEqual(largestDifference(other.1, reference.1), 1e-5, "\(kind) in blocks of \(block)")
            }
        }
    }

    func testTailsStopRinging() {
        for kind in EffectKind.allCases {
            let effect = MixEffects.make(kind, sampleRate: rate)
            XCTAssertFalse(effect.ringing, "\(kind) rings before any sound")
            // The reverb at its longest, the others at a usual length.
            let (period, beats) = kind == .reverb ? (2.0, 4.0) : (0.5, 1.0)
            let loud = noise(seconds: 0.5, seed: 6, amplitude: 1)
            _ = render(effect, loud, loud, wet: 1, period: period, beats: beats)
            XCTAssertTrue(effect.ringing, "\(kind) does not ring while fed")
            let block = silence(seconds: 512 / rate)
            var seconds = 0.0
            while effect.ringing && seconds < 12 {
                _ = render(effect, block, block, wet: 1, period: period, beats: beats, feeding: false)
                seconds += 512 / rate
            }
            XCTAssertFalse(effect.ringing, "\(kind) still rings after 12 s")
            let after = render(effect, silence(seconds: 0.1), silence(seconds: 0.1), wet: 1, period: period, beats: beats, feeding: false)
            XCTAssertLessThan(max(peak(after.0), peak(after.1)), 2e-4, "\(kind) still audible once it stopped ringing")
        }
    }

    func testResetSilencesTheTail() {
        for kind in EffectKind.allCases {
            let effect = MixEffects.make(kind, sampleRate: rate)
            let loud = noise(seconds: 0.3, seed: 7, amplitude: 1)
            _ = render(effect, loud, loud, wet: 1, beats: 0.5)
            effect.reset()
            XCTAssertFalse(effect.ringing, "\(kind)")
            let (left, right) = render(effect, silence(seconds: 0.5), silence(seconds: 0.5), wet: 1, beats: 0.5, feeding: false)
            XCTAssertEqual(max(peak(left), peak(right)), 0, "\(kind)")
            XCTAssertFalse(effect.ringing, "\(kind)")
        }
    }

    // MARK: Each effect

    func testEchoRepeatsAfterOneLength() {
        let wet: Float = 0.8, period = 0.4, beats = 0.75
        let start = 2_000, delay = Int((period * beats * rate).rounded())
        var input = silence(seconds: 1)
        input[start] = 1
        let (output, right) = render(MixEffects.make(.echo, sampleRate: rate), input, input, block: 256, wet: wet, period: period, beats: beats)
        XCTAssertEqual(largestDifference(output, right), 0, "both sides repeat alike")
        XCTAssertLessThan(peak(output[(start + 1)..<(start + delay - 2)]), 1e-6, "nothing before the first repeat")

        let first = output[(start + delay - 50)...(start + delay + 50)]
        let firstPeak = first.indices.max { abs(output[$0]) < abs(output[$1]) }!
        XCTAssertLessThanOrEqual(abs(firstPeak - (start + delay)), 2)
        XCTAssertEqual(output[firstPeak], wet, accuracy: 0.02)

        // The second repeat went once round the darkening filter: its peak is softer, but it carries the feedback.
        let second = output[(start + 2 * delay - 2)...(start + 2 * delay + 100)]
        let secondPeak = second.indices.max { abs(output[$0]) < abs(output[$1]) }!
        XCTAssertLessThanOrEqual(abs(secondPeak - (start + 2 * delay)), 2)
        XCTAssertEqual(second.reduce(0, +), wet * 0.55, accuracy: 0.03)
    }

    func testEchoChangesLengthWithoutClicking() {
        let input = sine(300, seconds: 1.5, amplitude: 0.5)
        let (output, _) = render(MixEffects.make(.echo, sampleRate: rate), input, input, [
            Stretch(seconds: 0.8, wet: 1, period: 0.5, beats: 0.5),
            Stretch(seconds: 0.7, wet: 1, period: 0.5, beats: 0.375),
        ])
        // The dry sine and its repeats never move by more than 0.07 from one sample to the next; a jump of the read head would.
        let largestStep = zip(output.dropFirst(), output).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
        XCTAssertLessThan(largestStep, 0.1)
    }

    func testPingPongAlternatesSides() {
        let wet: Float = 0.8, period = 0.5, beats = 0.5
        let start = 2_000, delay = Int((period * beats * rate).rounded())
        var input = silence(seconds: 2)
        input[start] = 1
        let (left, right) = render(MixEffects.make(.pingPong, sampleRate: rate), input, input,
                                   block: 256, wet: wet, period: period, beats: beats)
        XCTAssertLessThan(peak(left[(start + 1)..<(start + delay - 2)]), 1e-6, "nothing before the first repeat")
        XCTAssertLessThan(peak(right[(start + 1)..<(start + 2 * delay - 2)]), 1e-6, "the right side waits for the second repeat")

        let first = left[(start + delay - 50)...(start + delay + 50)]
        let firstPeak = first.indices.max { abs(left[$0]) < abs(left[$1]) }!
        XCTAssertLessThanOrEqual(abs(firstPeak - (start + delay)), 2)
        XCTAssertEqual(left[firstPeak], wet, accuracy: 0.02)

        let second = right[(start + 2 * delay - 50)...(start + 2 * delay + 50)]
        let secondPeak = second.indices.max { abs(right[$0]) < abs(right[$1]) }!
        XCTAssertLessThanOrEqual(abs(secondPeak - (start + 2 * delay)), 2)
        XCTAssertEqual(right[secondPeak], wet, accuracy: 0.02)
        XCTAssertLessThan(peak(left[(start + 2 * delay - 50)...(start + 2 * delay + 50)]), 0.05, "the second repeat is on the right only")

        // The third repeat crossed back through the feedback: it is on the left, softer.
        let third = left[(start + 3 * delay - 50)...(start + 3 * delay + 50)]
        XCTAssertGreaterThan(peak(third), 0.1 * wet)
        XCTAssertLessThan(peak(right[(start + 3 * delay - 50)...(start + 3 * delay + 50)]), 0.05)
    }

    func testFreezeHoldsAfterTheInputStops() {
        let effect = MixEffects.make(.freeze, sampleRate: rate)
        let burst = noise(seconds: 0.3, seed: 14, amplitude: 0.8)
        _ = render(effect, burst, burst, wet: 1, period: 0.5, beats: 1)
        let (tail, _) = render(effect, silence(seconds: 2), silence(seconds: 2), wet: 1, period: 0.5, beats: 1)
        XCTAssertTrue(effect.ringing)
        XCTAssertGreaterThan(peak(tail[(Int(1.8 * rate))...]), 0.001, "the tail still turns two seconds after the input")
    }

    func testTransformCutsAtTheRequestedStep() {
        let period = 0.5, beats = 0.25
        let input = noise(seconds: 1.5, seed: 15, amplitude: 0.8)
        let (output, _) = render(MixEffects.make(.transform, sampleRate: rate), input, input, block: 300, wet: 1, period: period, beats: beats)
        let length = period * beats * rate, edge = 0.002 * rate
        for index in 1..<Int(Double(input.count) / length) - 1 {
            let start = Double(index) * length
            let shut = (Int(start + length / 2) + 1)..<Int(start + length - edge)
            XCTAssertLessThan(peak(output[shut]), 1e-6, "step \(index)")
            let open = (Int(start) + 1)..<Int(start + length / 2 - edge)
            XCTAssertLessThan(largestDifference(output[open], input[open]), 1e-6, "step \(index)")
        }

        // At half depth the shut half is only halved.
        let ones = [Float](repeating: 1, count: Int(rate))
        let (half, _) = render(MixEffects.make(.transform, sampleRate: rate), ones, ones, wet: 0.5, period: period, beats: beats)
        XCTAssertEqual(half[Int(0.75 * length)], 0.5, accuracy: 1e-5)
    }

    func testGateShutsTheSecondHalfOfEachLength() {
        let period = 0.5, beats = 0.5
        let input = noise(seconds: 1.5, seed: 8, amplitude: 0.8)
        let (output, _) = render(MixEffects.make(.gate, sampleRate: rate), input, input, block: 300, wet: 1, period: period, beats: beats)
        let length = period * beats * rate, edge = 0.004 * rate
        var shut = 0
        for index in 0..<Int(Double(input.count) / length) - 1 {
            let start = Double(index) * length
            let shutPart = (Int(start + length / 2) + 1)..<Int(start + length - edge)
            XCTAssertLessThan(peak(output[shutPart]), 1e-6, "length \(index)")
            shut += shutPart.count
            if index > 0 {
                let openPart = (Int(start) + 1)..<Int(start + length / 2 - edge)
                XCTAssertLessThan(largestDifference(output[openPart], input[openPart]), 1e-6, "length \(index)")
            }
        }
        XCTAssertGreaterThan(shut, Int(0.5 * rate))

        // At half depth the shut half is only halved.
        let ones = [Float](repeating: 1, count: Int(0.5 * rate))
        let (half, _) = render(MixEffects.make(.gate, sampleRate: rate), ones, ones, wet: 0.5, period: period, beats: beats)
        XCTAssertEqual(half[Int(0.75 * length)], 0.5, accuracy: 1e-5)
    }

    func testRollRepeatsTheCapturedSlice() {
        let period = 0.5, beats = 0.5
        let left = noise(seconds: 2.2, seed: 9, amplitude: 0.7), right = noise(seconds: 2.2, seed: 10, amplitude: 0.7)
        let engaged = Int(rate), length = Int((period * beats * rate).rounded())
        let effect = MixEffects.make(.roll, sampleRate: rate)
        let (outLeft, outRight) = render(effect, left, right, [
            Stretch(seconds: 1, wet: 0, period: period, beats: beats),
            Stretch(seconds: 1.2, wet: 1, period: period, beats: beats),
        ])
        XCTAssertEqual(largestDifference(outLeft[..<engaged], left[..<engaged]), 0, "untouched before it is engaged")
        for repetition in 1...3 {
            let from = engaged + repetition * length
            XCTAssertGreaterThan(correlation(outLeft[from..<(from + length)], left[(engaged - length)..<engaged]), 0.95, "repetition \(repetition)")
            XCTAssertGreaterThan(correlation(outRight[from..<(from + length)], right[(engaged - length)..<engaged]), 0.95, "repetition \(repetition)")
        }

        // Released, then engaged again: a new slice is taken.
        let again = Int((2.7 * rate).rounded())
        let input = noise(seconds: 3.5, seed: 11, amplitude: 0.7)
        let (output, _) = render(MixEffects.make(.roll, sampleRate: rate), input, input, [
            Stretch(seconds: 1, wet: 0, period: period, beats: beats),
            Stretch(seconds: 1, wet: 1, period: period, beats: beats),
            Stretch(seconds: 0.7, wet: 0, period: period, beats: beats),
            Stretch(seconds: 0.8, wet: 1, period: period, beats: beats),
        ])
        let released = (again - Int(0.6 * rate))..<again
        XCTAssertEqual(largestDifference(output[released], input[released]), 0, "dry once released")
        XCTAssertGreaterThan(correlation(output[(again + length)..<(again + 2 * length)], input[(again - length)..<again]), 0.95)
    }

    func testRollWithNothingRecordedRepeatsWhatPlays() {
        let input = noise(seconds: 1, seed: 13, amplitude: 0.7)
        let length = Int(0.25 * rate)
        let (output, _) = render(MixEffects.make(.roll, sampleRate: rate), input, input, wet: 1, period: 0.5, beats: 0.5)
        XCTAssertLessThan(largestDifference(output[600..<(length - 200)], input[600..<(length - 200)]), 1e-6, "the first time round is what plays")
        XCTAssertGreaterThan(correlation(output[(2 * length)..<(3 * length)], input[0..<length]), 0.95)
    }

    func testRollLoopsWithoutClicking() {
        // A loop length that cuts a sine anywhere: without the crossfade the jump back would click.
        let input = sine(1_000, seconds: 1.5, amplitude: 0.5)
        let (output, _) = render(MixEffects.make(.roll, sampleRate: rate), input, input, [
            Stretch(seconds: 0.5, wet: 0, beats: 0.3),
            Stretch(seconds: 1, wet: 1, beats: 0.3),
        ])
        let largestSineStep = Float(2 * Double.pi * 1_000 / rate) * 0.5
        let largestStep = zip(output.dropFirst(), output).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
        XCTAssertLessThan(largestStep, 1.5 * largestSineStep)
    }

    func testCrusherHoldsSamples() {
        for beats in [0.125, 1] {
            let input = sine(440, seconds: 0.3, amplitude: 0.8)
            let (output, _) = render(MixEffects.make(.crusher, sampleRate: rate), input, input, wet: 1, beats: beats)
            let settled = output.dropFirst(1_000)
            let repeated = zip(settled.dropFirst(), settled).filter { $0.0 == $0.1 }.count
            XCTAssertGreaterThan(Double(repeated) / Double(settled.count), 0.6, "beats \(beats)")
        }
    }

    func testLongReverbRingsLonger() {
        func tail(beats: Double) -> Float {
            let effect = MixEffects.make(.reverb, sampleRate: rate)
            let burst = noise(seconds: 0.2, seed: 12)
            _ = render(effect, burst, burst, wet: 1, beats: beats)
            let (output, _) = render(effect, silence(seconds: 1), silence(seconds: 1), wet: 1, beats: beats, feeding: false)
            return output.dropFirst(Int(0.3 * rate)).reduce(0) { $0 + $1 * $1 }
        }
        let room = tail(beats: 0.25), hall = tail(beats: 4)
        XCTAssertGreaterThan(hall, 0.01)
        XCTAssertGreaterThan(hall, 100 * room)
    }

    func testFilterCutsHighsAtTheBottomOfTheSweep() {
        // A sweep of one second: wide open at the start and the end, at its lowest half way.
        let input = sine(10_000, seconds: 1.05, amplitude: 0.8)
        let (output, _) = render(MixEffects.make(.filter, sampleRate: rate), input, input, wet: 1, period: 0.25, beats: 1)
        func level(_ from: Double, _ to: Double) -> Float {
            let part = output[Int(from * rate)..<Int(to * rate)]
            return (part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
        }
        let inputLevel = Float(0.8 / 2.0.squareRoot())
        XCTAssertLessThan(level(0.47, 0.53), 0.01 * inputLevel)
        XCTAssertGreaterThan(level(0.98, 1.02), 0.5 * inputLevel)
    }
}
