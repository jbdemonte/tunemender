import Foundation
import ImageIO
import CoreGraphics
import Metal

extension SceneFile.Picture {
    /// The picture as the graphics card reads it: four bytes a point, top row first, in sRGB, colour already
    /// multiplied by opacity. Multiplied, so that between a point of the picture and a hole beside it the
    /// card finds the colour of the picture, fainter, and not that colour mixed with the black of the hole:
    /// no dark line around what is cut out. `image` divides it back.
    public func bytes() -> [UInt8]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let done = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return done ? bytes : nil
    }

    /// The picture on the graphics card, with the smaller copies of itself that keep it clean when drawn
    /// small. It waits for the card: not to be called from the main thread of an app.
    public func texture(on device: MTLDevice, with queue: MTLCommandQueue) -> MTLTexture? {
        guard let bytes = bytes() else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: true)
        descriptor.usage = [.shaderRead, .renderTarget]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        bytes.withUnsafeBytes { raw in
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: width * 4)
        }
        if texture.mipmapLevelCount > 1, let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
        }
        return texture
    }
}
