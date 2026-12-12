import Foundation

// Task 080, lot C4: the dotted focus outline a Classic ("webamp") skin paints around a focused
// control. The reference draws focus as a 1-pixel dotted rectangle (the browser's own focus ring
// look, from the skin's CSS); here the dots are made by inverting every other border pixel, so the
// outline works on any picture the app composes. Pure and deterministic: the app only scales and
// places the result.

/// The focus outline of a Classic skin.
public enum ClassicFocus {
    /// The bitmap with a dotted outline on the border pixels of `rect` (clipped to the bitmap):
    /// the pixels of the outline whose (x + y) is even are inverted (255 − r, 255 − g, 255 − b,
    /// alpha kept), the others left as they are. A rect of width or height 1 is a dotted line;
    /// an empty or outside rect changes nothing. The bitmap itself is not modified: a copy comes
    /// back.
    ///
    /// At `density` d the picture is d times the size of the window in skin pixels and `origin` is
    /// the top-left, in skin pixels, of the picture within the window: `rect` stays in window skin
    /// pixels, the parity is computed there (so a tile or a patch whose origin is odd inverts the
    /// same dots as the whole window would), and every sub-pixel of a chosen square has its own RGB
    /// inverted, alpha kept — HD detail stays visible. `density: 1, origin: (0, 0)` is the picture
    /// of the window itself at 1×. Pixels of the picture outside its whole skin-pixel grid (its
    /// width or height not a multiple of d) are left as they are.
    public static func outline(_ bitmap: ClassicBitmap, _ rect: ClassicRect, density: Int = 1,
                               origin: (x: Int, y: Int) = (0, 0)) -> ClassicBitmap {
        var pixels = bitmap.pixels
        pixels.withUnsafeMutableBytes { bytes in
            outline(bytes, width: bitmap.width, height: bitmap.height, rect, density: density,
                    origin: origin)
        }
        return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
    }

    /// The same outline drawn in place over `bytes`, a picture of `width` × `height` pixels of four
    /// bytes, row by row from the top: a tile's or a patch's own storage, so nothing is copied
    /// (task 084, B2). Bytes too few for the picture are left as they are.
    public static func outline(_ bytes: UnsafeMutableRawBufferPointer, width: Int, height: Int,
                               _ rect: ClassicRect, density: Int = 1,
                               origin: (x: Int, y: Int) = (0, 0)) {
        let c = max(1, density)
        guard rect.width > 0, rect.height > 0,
              classicHolds(bytes, width: width, height: height) else { return }
        // The picture's own region, in window skin pixels: an outside rect has no pixel to invert,
        // a part-outside rect keeps only the pixels inside.
        let columns = width / c
        let rows = height / c
        guard columns > 0, rows > 0,
              let shared = rect.intersecting(ClassicRect(x: origin.x, y: origin.y, width: columns,
                                                         height: rows))
        else { return }
        let left = shared.x
        let top = shared.y
        let right = shared.x + shared.width
        let bottom = shared.y + shared.height
        // The rect's last column and row, even outside the picture; nil when they lie past
        // Int.max, where no pixel of the picture can be.
        let (endX, wide) = rect.x.addingReportingOverflow(rect.width - 1)
        let (endY, tall) = rect.y.addingReportingOverflow(rect.height - 1)
        let lastX: Int? = wide ? nil : endX
        let lastY: Int? = tall ? nil : endY
        for y in top ..< bottom {
            for x in left ..< right {
                // A border pixel of the rect: on one of its four edges.
                guard x == rect.x || x == lastX || y == rect.y || y == lastY else { continue }
                // The dots: (x + y) even is inverted, odd is left as it is. The parity of a sum is
                // the low bit of the exclusive or, which never overflows.
                guard (x ^ y) & 1 == 0 else { continue }
                // The c × c square of this skin pixel inside the picture.
                let baseX = (x - origin.x) * c
                let baseY = (y - origin.y) * c
                for row in baseY ..< baseY + c {
                    for column in baseX ..< baseX + c {
                        let at = 4 * (row * width + column)
                        bytes[at] = 255 - bytes[at]
                        bytes[at + 1] = 255 - bytes[at + 1]
                        bytes[at + 2] = 255 - bytes[at + 2]
                        // The alpha (bytes[at + 3]) is kept.
                    }
                }
            }
        }
    }
}