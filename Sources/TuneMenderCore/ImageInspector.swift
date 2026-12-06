import Foundation
import CryptoKit

public enum ImageFormat: String, Codable, Sendable {
    case jpeg, png, other
}

/// What can be learned about a picture from its bytes alone, without decoding.
public struct ImageInfo: Equatable, Sendable {
    public var format: ImageFormat = .other
    public var width = 0
    public var height = 0
    /// JPEG only.
    public var isProgressive = false
    public var components = 0
    public var precision = 0
    public var startsWithJFIF = false
    public var hasEmptyAppSegment = false

    /// True when the car is known to display this picture and nothing in it is unusual.
    public var isCanonical: Bool {
        format == .jpeg && !isProgressive && precision == 8 && components == 3
            && width > 0 && height > 0
            && width <= Cover.maxSide && height <= Cover.maxSide
            && startsWithJFIF && !hasEmptyAppSegment
    }

    public var isTooLarge: Bool { width > Cover.maxSide || height > Cover.maxSide }

    public var formatLabel: String {
        switch format {
        case .jpeg: return isProgressive ? L("Progressive JPEG") : "JPEG"
        case .png: return "PNG"
        case .other: return L("unknown format")
        }
    }
}

public enum Cover {
    /// Largest side, in pixels, that the profile allows (on the test car 800 works, 953 does not).
    public static var maxSide: Int { Profile.current.coverMaxSide }
    /// True when a picture of that many bytes is within the profile's weight limit.
    public static func fits(_ byteCount: Int) -> Bool { Profile.current.coverMaxBytes.map { byteCount <= $0 } ?? true }
    public static let jpegQuality = 0.85
}

public enum ImageInspector {
    public static func inspect(_ data: Data) -> ImageInfo {
        let bytes = [UInt8](data)
        if bytes.count > 24, bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            var info = ImageInfo()
            info.format = .png
            // A made-up header must not overflow what multiplies these.
            info.width = min(Int(be32(bytes, 16)), 100_000)
            info.height = min(Int(be32(bytes, 20)), 100_000)
            return info
        }
        if bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 {
            return inspectJPEG(bytes)
        }
        return ImageInfo()
    }

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func be16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
    private static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }

    /// Walks the JPEG segments up to the frame header.
    private static func inspectJPEG(_ b: [UInt8]) -> ImageInfo {
        var info = ImageInfo()
        info.format = .jpeg
        var i = 2
        var first = true
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { break }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }               // Fill byte.
            if marker == 0xD9 || marker == 0xDA { break }         // End of image / start of scan.
            let length = be16(b, i + 2)
            guard length >= 2, i + 2 + length <= b.count else { break }
            if (0xE0...0xEF).contains(marker) {
                if length == 2 { info.hasEmptyAppSegment = true }
                if first, marker == 0xE0, length >= 7,
                   Array(b[(i + 4)..<(i + 9)]) == [0x4A, 0x46, 0x49, 0x46, 0x00] {
                    info.startsWithJFIF = true
                }
            }
            // SOF0...SOF15 except DHT (C4), JPG (C8) and DAC (CC).
            if (0xC0...0xCF).contains(marker), marker != 0xC4, marker != 0xC8, marker != 0xCC, length >= 8 {
                info.isProgressive = marker != 0xC0 && marker != 0xC1
                info.precision = Int(b[i + 4])
                info.height = be16(b, i + 5)
                info.width = be16(b, i + 7)
                info.components = Int(b[i + 9])
                break
            }
            first = false
            i += 2 + length
        }
        return info
    }
}
