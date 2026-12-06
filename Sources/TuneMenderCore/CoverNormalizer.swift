import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum CoverError: Error, LocalizedError {
    case undecodable
    case encodingFailed
    case notCanonical

    public var errorDescription: String? {
        switch self {
        case .undecodable: return L("Unreadable image")
        case .encodingFailed: return L("Cannot encode the image")
        case .notCanonical: return L("The image produced is not compliant")
        }
    }
}

public enum CoverNormalizer {
    /// Returns a canonical cover: baseline JPEG, sRGB, within the profile's size and weight, JFIF header only.
    /// Bytes that are already canonical are returned untouched.
    public static func normalize(_ source: Data) throws -> Data {
        if ImageInspector.inspect(source).isCanonical, Cover.fits(source.count) { return source }

        guard let imageSource = CGImageSourceCreateWithData(source as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            throw CoverError.undecodable
        }
        // Honour the EXIF orientation, which is dropped on output.
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up
        let swapsSides = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        let sourceWidth = swapsSides ? image.height : image.width
        let sourceHeight = swapsSides ? image.width : image.height

        // Under a weight limit, lower the JPEG quality first, then the size, until the picture fits.
        var side = Double(Cover.maxSide)
        var last = Data()
        for _ in 0..<12 {
            for quality in [Cover.jpegQuality, 0.75, 0.65, 0.55] {
                last = try encode(image, orientation: orientation, sourceWidth: sourceWidth, sourceHeight: sourceHeight,
                                  swapsSides: swapsSides, maxSide: side, quality: quality)
                if Cover.fits(last.count) { return last }
            }
            side = (side * 0.85).rounded()
            if side < 100 { break }
        }
        return last
    }

    private static func encode(_ image: CGImage, orientation: CGImagePropertyOrientation, sourceWidth: Int, sourceHeight: Int,
                               swapsSides: Bool, maxSide: Double, quality: Double) throws -> Data {
        let scale = min(1.0, maxSide / Double(max(sourceWidth, sourceHeight)))
        let width = max(1, Int((Double(sourceWidth) * scale).rounded()))
        let height = max(1, Int((Double(sourceHeight) * scale).rounded()))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CoverError.encodingFailed
        }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))   // Transparency flattens on white.
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        applyOrientation(orientation, to: context, width: CGFloat(width), height: CGFloat(height))
        let drawSize = swapsSides ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        context.draw(image, in: CGRect(origin: .zero, size: drawSize))
        guard let scaled = context.makeImage() else { throw CoverError.encodingFailed }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CoverError.encodingFailed
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: false],
        ]
        CGImageDestinationAddImage(destination, scaled, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CoverError.encodingFailed }

        let cleaned = stripMetadataSegments(output as Data)
        guard ImageInspector.inspect(cleaned).isCanonical else { throw CoverError.notCanonical }
        return cleaned
    }

    /// Maps the upright output space onto the stored pixel orientation.
    private static func applyOrientation(_ orientation: CGImagePropertyOrientation, to context: CGContext,
                                         width: CGFloat, height: CGFloat) {
        switch orientation {
        case .up: break
        case .upMirrored: context.translateBy(x: width, y: 0); context.scaleBy(x: -1, y: 1)
        case .down: context.translateBy(x: width, y: height); context.rotate(by: .pi)
        case .downMirrored: context.translateBy(x: 0, y: height); context.scaleBy(x: 1, y: -1)
        case .left: context.translateBy(x: 0, y: height); context.rotate(by: -.pi / 2)
        case .leftMirrored: context.translateBy(x: width, y: height); context.scaleBy(x: -1, y: 1); context.rotate(by: -.pi / 2)
        case .right: context.translateBy(x: width, y: 0); context.rotate(by: .pi / 2)
        case .rightMirrored: context.scaleBy(x: -1, y: 1); context.rotate(by: .pi / 2)
        }
    }

    /// Rebuilds the JPEG header as SOI + JFIF APP0, dropping every other APPn and comment segment.
    static func stripMetadataSegments(_ data: Data) -> Data {
        let b = [UInt8](data)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return data }
        var out: [UInt8] = [0xFF, 0xD8,
                            0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00,   // "JFIF\0"
                            0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00]  // v1.1, 1:1 aspect, no thumbnail
        var i = 2
        while i + 4 <= b.count, b[i] == 0xFF {
            let marker = b[i + 1]
            if marker == 0xDA { break }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard length >= 2, i + 2 + length <= b.count else { return data }
            let isMetadata = (0xE0...0xEF).contains(marker) || marker == 0xFE
            if !isMetadata { out.append(contentsOf: b[i..<(i + 2 + length)]) }
            i += 2 + length
        }
        out.append(contentsOf: b[i...])
        return Data(out)
    }
}
