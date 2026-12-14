import Foundation

/// Rendering cost does not grow with the number or backing scale of the views.
public struct VisualSize: Equatable, Sendable {
    let engine: VisualEngine
    public let width: Int
    public let height: Int
    public var bytes: Int { width * height * 4 }

    public init?(engine: VisualEngine, aspect: Double, shared: Bool = false) {
        self.engine = engine
        guard aspect.isFinite, aspect > 0 else { return nil }
        let ratios = [9.0/16, 0.75, 1, 4.0/3, 16.0/9]
        let ratio = ratios.min { abs($0 - aspect) < abs($1 - aspect) }!
        let bounds: (Int, Int)
        switch engine {
        case .goom: bounds = (800, 600)
        case .avs: bounds = (640, 480)
        // With several displays the full readback caused missed 60 Hz
        // deadlines. Use a smaller framebuffer while sharing a picture.
        case .milkdrop: bounds = shared ? (960, 540) : (1280, 720)
        case .native: return nil
        }
        let h = min(Double(bounds.1), Double(bounds.0) / ratio)
        width = Int(h * ratio) / 4 * 4
        height = Int(h) / 2 * 2
    }
}

public struct VisualGeneration: Sendable {
    public private(set) var value: UInt64 = 0
    public init() {}
    public mutating func invalidate() { value &+= 1 }
    public func accepts(_ generation: UInt64) -> Bool { value == generation }
}

/// Little-endian wire format shared with Contents/Helpers/TuneMenderVisual.
/// The caller allocates pixels only after checking the exact response length.
public enum VisualFrame {
    public static let magic: UInt32 = 0x31564D54
    public static let headerBytes = 12
    public enum Status: UInt32 { case ok, rejected, noGL, fatal }

    public static func request(engine: VisualEngine, size: VisualSize, preset: Data, trigger: Int,
                               milliseconds: Int, samples: [Float]) -> Data? {
        guard engine == size.engine, engine != .native, preset.count <= VisualPreset.byteLimit,
              (0...8).contains(trigger), (0...1000).contains(milliseconds),
              engine == .goom ? preset.isEmpty : trigger == 0,
              samples.count == VisualPCM.frames * 2 else { return nil }
        let words: [UInt32] = [magic, UInt32(engine.rawValue), UInt32(size.width), UInt32(size.height),
                               UInt32(preset.count), UInt32(trigger), UInt32(milliseconds), 0]
        var data = words.withUnsafeBytes { Data($0) }
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(preset)
        return data
    }

    public static func reply(_ data: Data, size: VisualSize) -> Status? {
        guard data.count == headerBytes else { return nil }
        return data.withUnsafeBytes { bytes in
            func word(_ i: Int) -> UInt32 { bytes.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) }
            guard word(0) == magic, let status = Status(rawValue: word(1)),
                  word(2) == (status == .ok ? UInt32(size.bytes) : 0) else { return nil }
            return status
        }
    }
}
