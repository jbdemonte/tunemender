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
    public static func outline(_ bitmap: ClassicBitmap, _ rect: ClassicRect) -> ClassicBitmap {
        var pixels = bitmap.pixels
        guard rect.width > 0, rect.height > 0 else {
            return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
        }
        // The rect clipped to the bitmap: an outside rect has no pixel to invert, a part-outside
        // rect keeps only the pixels inside.
        let left = max(rect.x, 0)
        let top = max(rect.y, 0)
        let right = min(rect.x + rect.width, bitmap.width)
        let bottom = min(rect.y + rect.height, bitmap.height)
        guard left < right, top < bottom else {
            return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
        }
        let lastX = rect.x + rect.width - 1     // the rect's last column, even outside the bitmap
        let lastY = rect.y + rect.height - 1
        for y in top ..< bottom {
            for x in left ..< right {
                // A border pixel of the rect: on one of its four edges.
                guard x == rect.x || x == lastX || y == rect.y || y == lastY else { continue }
                // The dots: (x + y) even is inverted, odd is left as it is. x and y are clipped
                // to ≥ 0 here, so the parity is never of a negative sum.
                guard (x + y) % 2 == 0 else { continue }
                let at = 4 * (y * bitmap.width + x)
                pixels[at] = UInt8(255 - Int(pixels[at]))
                pixels[at + 1] = UInt8(255 - Int(pixels[at + 1]))
                pixels[at + 2] = UInt8(255 - Int(pixels[at + 2]))
                // The alpha (pixels[at + 3]) is kept.
            }
        }
        return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
    }
}