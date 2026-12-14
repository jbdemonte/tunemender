import Foundation
import CoreGraphics
import ImageIO

/// Pixel data only. Neither paths nor compressed image formats cross the pipe.
public struct VisualTexture: Sendable {
    public let name: String
    public let width: Int
    public let height: Int
    public let rgba: Data
    static let fileLimit = 8 * 1024 * 1024
    static let suffixes = ["png", "jpg", "jpeg"]

    static func key(_ filename: String) -> String? {
        let path = filename as NSString
        guard suffixes.contains(path.pathExtension.lowercased()) else { return nil }
        return logicalName(path.deletingPathExtension)
    }

    private static func logicalName(_ name: String) -> String? {
        let bytes = name.utf8
        guard (1...128).contains(bytes.count), bytes.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || [32, 45, 95].contains($0)
        }) else { return nil }
        return name.lowercased()
    }

    /// Match the forms used by projectM's custom shapes and shader samplers.
    /// Cap the work even for a deliberately repetitive shader.
    static func references(in preset: Data) -> [String] {
        let s = String(decoding: preset, as: UTF8.self) as NSString
        let pattern = #"(?im)^[ \t]*shapecode_[0-9]+_image[ \t]*=[ \t]*([^\r\n]{1,140})[ \t]*$|\b(?:sampler|texsize)_(?:[fp][cw]_)?([a-z0-9_]{1,128})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen = Set<String>(), names = [String]()
        regex.enumerateMatches(in: s as String, range: NSRange(location: 0, length: s.length)) { match, _, stop in
            guard let match else { return }
            let range = match.range(at: 1)
            let raw = s.substring(with: range.location == NSNotFound ? match.range(at: 2) : range)
                .trimmingCharacters(in: .whitespaces)
            if let name = key(raw) ?? logicalName(raw), seen.insert(name).inserted {
                names.append(name)
                if names.count == 64 { stop.pointee = true }
            }
        }
        return names
    }

    init?(name: String, data: Data, budget: Int) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard Self.logicalName(name) == name, data.count <= Self.fileLimit,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg"].contains(type),
              CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, (1...2048).contains(w),
              let h = info[kCGImagePropertyPixelHeight] as? Int, (1...2048).contains(h),
              12 + name.utf8.count + 4 * w * h <= budget,
              let image = CGImageSourceCreateImageAtIndex(source, 0, options),
              image.width == w, image.height == h else { return nil }
        var pixels = Data(count: 4 * w * h)
        let valid = pixels.withUnsafeMutableBytes { raw -> Bool in
            let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: 4 * w,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        }
        guard valid else { return nil }
        self.name = name
        width = w
        height = h
        rgba = pixels
    }
}
