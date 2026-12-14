import Foundation
import CAtomics

public struct Enhancement: Codable, Equatable, Sendable {
    public var enabled = false
    public var fidelity = 25
    public var ambience = 12
    public var width = 25
    public var boost = 20
    public var bass = 20
    public var headphones = false
    public init() {}

    // One coherent snapshot per block, five percentages plus the profile.
    fileprivate var packed: Int {
        guard enabled else { return 0 }
        var word = headphones ? 2 : 1
        for n in [bass, boost, width, ambience, fidelity] { word = (word << 7) | min(100, max(0, n)) }
        return word
    }
}

public final class EnhancerDSP: @unchecked Sendable {
    private let settings = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    private var low: Float = 0, darkL: Float = 0, darkR: Float = 0, env: Float = 0
    private var mix: Float = 0, color: Float = 0, space: Float = 0, side: Float = 0, drive: Float = 0, bottom: Float = 0
    private var delay = [Float]()
    private var head = 0
    private var lowPass: Float = 0, treble: Float = 0, smoothing: Float = 0

    public init(rate: Double) {
        settings.initialize(to: 0)
        reset(rate: rate)
    }
    deinit { settings.deinitialize(count: 1); settings.deallocate() }

    public func set(_ value: Enhancement) { tm_store_release(settings, value.packed) }

    /// During audio-unit resource allocation, never on a render callback.
    public func reset(rate: Double) {
        let hz = VisualPCM.valid(rate) ? rate : 48_000
        delay = Array(repeating: 0, count: Int(0.021 * hz))
        head = 0
        low = 0; darkL = 0; darkR = 0; env = 0; mix = 0
        lowPass = Float(1 - exp(-2 * Double.pi * 135 / hz))
        treble = Float(1 - exp(-2 * Double.pi * 4500 / hz))
        smoothing = Float(1 - exp(-1 / (0.008 * hz)))
    }

    public func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        let word = tm_load_acquire(settings)
        let active: Float = word == 0 ? 0 : 1
        if word == 0 && mix < 0.00001 { return }
        let phones = (word >> 35) == 2
        let f = Float(word & 127) * 0.006
        let a = Float((word >> 7) & 127) * 0.0025
        let w = Float((word >> 14) & 127) * (phones ? 0.003 : 0.008)
        let b = Float((word >> 21) & 127) * 0.009
        let h = Float((word >> 28) & 127) * (phones ? 0.010 : 0.006)
        for i in 0..<count {
            let l = left[i].isFinite ? max(-8, min(8, left[i])) : 0
            let r = right[i].isFinite ? max(-8, min(8, right[i])) : 0
            mix += (active - mix) * smoothing
            color += (f - color) * smoothing
            space += (a - space) * smoothing
            side += (w - side) * smoothing
            drive += (b - drive) * smoothing
            bottom += (h - bottom) * smoothing
            let mid = (l + r) * 0.5
            let difference = (l - r) * 0.5
            low += (mid - low) * lowPass
            darkL += (l - darkL) * treble
            darkR += (r - darkR) * treble
            let echo = delay[head]
            delay[head] = difference + echo * 0.23
            head += 1
            if head == delay.count { head = 0 }
            env = max(abs(l), abs(r), env * (1 - 0.15 * smoothing))
            let gain = 1 + drive * max(0, 1 - env * 1.5)
            let spread = difference * side + echo * space
            let first = (l + low * bottom + (l - darkL) * color + spread) * gain
            let second = (r + low * bottom + (r - darkR) * color - spread) * gain
            let headroom = max(1, abs(first), abs(second))
            left[i] = max(-1, min(1, l + mix * (first / headroom - l)))
            right[i] = max(-1, min(1, r + mix * (second / headroom - r)))
        }
    }
}
