import Foundation
import Accelerate

/// Positions shown in the player are relative to the cue. Analysis and decoding
/// use the same physical sample coordinates in all views, including Classic.
public struct VisualPosition: Sendable {
    public let seconds: Double
    public let end: Double?

    public init(time: Double, cueStart: Double, cueEnd: Double?) {
        seconds = max(0, time) + max(0, cueStart)
        end = cueEnd
    }

    public func range(rate: Double, count: Int) -> Range<Int>? {
        guard VisualPCM.valid(rate), seconds.isFinite, seconds < 1e10, (1...100_000).contains(count) else { return nil }
        let first = Int((seconds * rate).rounded(.up))
        var last = first + count
        if let end {
            guard end.isFinite, (0..<1e10).contains(end) else { return nil }
            last = min(last, Int((end * rate).rounded(.up)))
        }
        return first..<max(first, last)
    }
}

/// A snapshot never carries filter history across discontinuities. Player windows
/// begin at the playhead, room windows end at the most recently mixed frame.
public struct VisualPCM: Sendable {
    public static let frames = 2048
    public static let target = 44_100.0
    public let left: [Float]
    public let right: [Float]
    public let rate: Double
    public let trailing: Bool

    public init(left: [Float], right: [Float], rate: Double, trailing: Bool = false) {
        self.left = left
        self.right = right.isEmpty ? left : right
        self.rate = rate
        self.trailing = trailing
    }

    public static let silence = VisualPCM(left: [], right: [], rate: target)

    public static func valid(_ rate: Double) -> Bool { (8_000...384_000).contains(rate) }

    public static func needed(rate: Double) -> Int {
        guard valid(rate), rate != target else { return frames }
        return max(frames, Int(ceil(Double(frames) * rate / target)) + Filter.half)
    }

    /// The native renderer still analyses exactly one native-rate window.
    public var native: (left: [Float], right: [Float], rate: Double) {
        func channel(_ data: [Float]) -> [Float] {
            Array(trailing ? data.suffix(Self.frames) : data.prefix(Self.frames))
        }
        return (channel(left), channel(right), rate)
    }

    private static func clean(_ sample: Float) -> Float { sample.isFinite ? min(1, max(-1, sample)) : 0 }

    /// A bank of normalized, windowed sinc kernels, reused on the serial rendering
    /// queue. Cut off below target Nyquist when decimating high-rate sources.
    public struct Filter {
        fileprivate static let half = 32
        private static let phases = 128
        private var rate: Double = 0
        private var kernels = [Float]()
        public init() {}

        private mutating func prepare(_ source: Double) {
            guard source != rate else { return }
            rate = source
            let cutoff = min(1, target / source) * 0.94
            kernels.removeAll(keepingCapacity: true)
            for phase in 0..<Self.phases {
                var weights = [Double]()
                for i in -Self.half...Self.half {
                    let x = Double(i) - Double(phase) / Double(Self.phases)
                    let angle = Double.pi * x
                    let window = 0.5 + 0.5 * cos(angle / Double(Self.half + 1))
                    weights.append((x == 0 ? cutoff : sin(angle * cutoff) / angle) * window)
                }
                let sum = weights.reduce(0, +)
                kernels.append(contentsOf: weights.map { Float($0 / sum) })
            }
        }

        public mutating func interleave(_ snapshot: VisualPCM) -> [Float] {
            var out = [Float](repeating: 0, count: frames * 2)
            let source = snapshot.rate
            guard valid(source), !snapshot.left.isEmpty else { return out }
            if source != target { prepare(source) }
            let stride = source / target
            let length = Self.half * 2 + 1
            for (channel, samples) in [snapshot.left, snapshot.right].enumerated() {
                let wanted = needed(rate: source)
                let input = snapshot.trailing ? samples.suffix(wanted) : samples.prefix(wanted)
                let missing = wanted - input.count
                if source == target {
                    let base = snapshot.trailing ? missing : 0
                    for (i, sample) in input.enumerated() { out[2 * (i + base) + channel] = clean(sample) }
                    continue
                }
                let padding = [Float](repeating: 0, count: Self.half + (snapshot.trailing ? missing : 0))
                let padded = padding + input.map(clean) + [Float](repeating: 0, count: Self.half + missing)
                let start = snapshot.trailing ? Double(wanted - 1) - Double(frames - 1) * stride : 0
                kernels.withUnsafeBufferPointer { weights in
                    padded.withUnsafeBufferPointer { data in
                        for i in 0..<frames {
                            let position = start + Double(i) * stride
                            let offset = Int(position)
                            let phase = Int((position - Double(offset)) * Double(Self.phases))
                            var sample: Float = 0
                            vDSP_dotpr(data.baseAddress! + offset, 1, weights.baseAddress! + phase * length,
                                       1, &sample, vDSP_Length(length))
                            out[2 * i + channel] = clean(sample)
                        }
                    }
                }
            }
            return out
        }
    }
}
