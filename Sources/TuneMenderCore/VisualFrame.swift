import Foundation

/// One picture is shared by all surfaces. Sharp mode follows backing pixels
/// within the TMV2 ceiling, automatic mode retains the measured 096 caps.
public struct VisualSize: Equatable, Sendable {
    let engine: VisualEngine
    public let width: Int
    public let height: Int
    public var bytes: Int { width * height * 4 }

    public init?(engine: VisualEngine, aspect: Double, shared: Bool = false,
                 sharpPixels: CGSize? = nil, goom: GoomControls = .init()) {
        self.engine = engine
        guard aspect.isFinite, aspect > 0 else { return nil }
        let ratios = [9.0/16, 0.75, 1, 4.0/3, 16.0/9]
        let ratio = ratios.min { abs($0 - aspect) < abs($1 - aspect) }!
        let bounds: (Int, Int)
        switch engine {
        case .goom:
            if !goom.automatic {
                width = min(800, max(240, goom.width)) / 4 * 4
                height = min(600, max(160, goom.height)) / 2 * 2
                return
            }
            bounds = (800, 600)
        case .avs: bounds = (640, 480)
        // With several displays the full readback caused missed 60 Hz
        // deadlines. Use a smaller framebuffer while sharing a picture.
        case .milkdrop:
            if let pixels = sharpPixels, pixels.width.isFinite, pixels.height.isFinite,
               pixels.width >= 4, pixels.height >= 2 {
                let factor = min(1, 2560 / pixels.width, 1440 / pixels.height)
                width = max(4, Int(pixels.width * factor) / 4 * 4)
                height = max(2, Int(pixels.height * factor) / 2 * 2)
                return
            }
            bounds = shared ? (960, 540) : (1280, 720)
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
    public static let magic: UInt32 = 0x32564D54
    public static let textureLimit = 16 * 1024 * 1024
    public static let headerBytes = 12
    public enum Status: UInt32 { case ok, rejected, noGL, fatal, pressure }

    public static func request(engine: VisualEngine, size: VisualSize, preset: Data, trigger: Int,
                               milliseconds: Int, samples: [Float], cinema: Bool = false,
                               textures: [VisualTexture] = []) -> Data? {
        guard engine == size.engine, engine != .native, preset.count <= VisualPreset.byteLimit,
              (0...8).contains(trigger), (0...1000).contains(milliseconds),
              engine == .goom ? preset.isEmpty : trigger == 0,
              samples.count == VisualPCM.frames * 2, !cinema || engine == .goom,
              textures.isEmpty || (engine == .milkdrop && !preset.isEmpty && textures.count <= 8) else { return nil }
        var textureBytes = 0, names = Set<String>()
        for texture in textures {
            guard names.insert(texture.name).inserted else { return nil }
            textureBytes += 12 + texture.name.utf8.count + texture.rgba.count
            guard textureBytes <= textureLimit else { return nil }
        }
        let words: [UInt32] = [magic, UInt32(engine.rawValue), UInt32(size.width), UInt32(size.height),
                               UInt32(preset.count), UInt32(trigger), UInt32(milliseconds), cinema ? 1 : UInt32(textureBytes)]
        var data = words.withUnsafeBytes { Data($0) }
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(preset)
        for texture in textures {
            let info = [UInt32(texture.name.utf8.count), UInt32(texture.width), UInt32(texture.height)]
            info.withUnsafeBytes { data.append(contentsOf: $0) }
            data.append(contentsOf: texture.name.utf8)
            data.append(texture.rgba)
        }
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
