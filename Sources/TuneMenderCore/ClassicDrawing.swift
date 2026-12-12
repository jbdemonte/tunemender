import Foundation

// Task 084, stage 4 (A7): the Classic windows are drawn once, in skin pixels, and replayed at a
// density from the record of that drawing.
//
// The composers keep their code exactly as it was: `ClassicCanvas` draws at one pixel per skin
// pixel with the same blit, the same clips and the same order, and only records an operation when
// it is asked to (`compose` never is, so it appends nothing and allocates no list). `drawing` asks,
// and the record it returns (`ClassicDrawing`) is what `ClassicHDRenderer` replays at the density
// of the skin it is given: a picture of (width × c) × (height × c) pixels, built from
// `skin.hdSheets` when the skin carries them and from the 1× sheet expanded on the fly when it does
// not.
//
// Every rectangle here is in skin pixels except the bytes it describes: `Update.dirty` and the
// rectangle given to `rows` are in skin pixels, the pixels they hold are at c.

// MARK: - What is drawn

/// One pixel of a drawing: the four bytes the pictures hold, in order.
public struct ClassicRGBA: Equatable, Hashable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// What a window starts as: opaque black.
    public static let opaqueBlack = ClassicRGBA(red: 0, green: 0, blue: 0, alpha: 255)
    /// What a menu starts as: nothing at all, so a sprite that lands on it is the whole picture.
    public static let transparent = ClassicRGBA(red: 0, green: 0, blue: 0, alpha: 0)
}

/// One single pixel drawn on its own: the equaliser's curve, whose colours are read from the 1×
/// sheet when the drawing is made.
public struct ClassicDrawPoint: Equatable, Sendable {
    public let x: Int
    public let y: Int
    public let colour: ClassicRGBA

    public init(x: Int, y: Int, colour: ClassicRGBA) {
        self.x = x
        self.y = y
        self.colour = colour
    }
}

/// One drawing operation. Every rectangle is in skin pixels; a `copy` source is in its own sheet's
/// pixels, so the same operation reads the 1× sheet and the sheet at c alike (A7).
public enum ClassicDrawOp: Equatable, Sendable {
    /// Clears a rectangle: opaque black for a window, transparent for a menu.
    case fill(ClassicRect, ClassicRGBA)
    /// Copies four bytes per pixel of a sheet, no blending.
    case copy(sheet: ClassicSheet, source: ClassicRect, x: Int, y: Int)
    /// Copies a 1× picture that is not a sheet (the shade's small visualiser).
    case picture(ClassicBitmap, x: Int, y: Int)
    /// Single pixels drawn together, over the rectangle they were clipped to.
    case points(bounds: ClassicRect, [ClassicDrawPoint])

    /// The rectangle the operation draws over, in window skin pixels, or nil when it draws nothing.
    var destination: ClassicRect? {
        switch self {
        case let .fill(rect, _):
            return rect.width > 0 && rect.height > 0 ? rect : nil
        case let .copy(_, source, x, y):
            guard source.width > 0, source.height > 0 else { return nil }
            return ClassicRect(x: x, y: y, width: source.width, height: source.height)
        case let .picture(picture, x, y):
            guard picture.width > 0, picture.height > 0 else { return nil }
            return ClassicRect(x: x, y: y, width: picture.width, height: picture.height)
        case let .points(bounds, points):
            return points.isEmpty ? nil : bounds
        }
    }
}

/// A window drawn once: the operations that drew it, and the 1× picture they produced — byte for
/// byte what `compose` gives (A7).
public struct ClassicDrawing: Equatable, Sendable {
    /// The size in skin pixels.
    public let width: Int
    public let height: Int
    /// The operations, in drawing order.
    public let ops: [ClassicDrawOp]
    /// The 1× picture.
    public let bitmap: ClassicBitmap

    public init(width: Int, height: Int, ops: [ClassicDrawOp], bitmap: ClassicBitmap) {
        self.width = width
        self.height = height
        self.ops = ops
        self.bitmap = bitmap
    }
}

// MARK: - The canvas the composers share

/// The picture a composer draws into: four bytes per skin pixel, row by row from the top, and —
/// only when `recording` — every operation it records (A7).
///
/// The blit, the pixel writer and the clips are the ones the composers had before this file: the
/// picture is clipped to its own size, a patch whose source runs past its sheet bails out entirely,
/// and a row whose ends run past either array ends the copy where it stopped. Alpha is copied as it
/// is, never blended.
struct ClassicCanvas {
    /// The size in skin pixels: what the blit and the pixel writer clip to.
    let width: Int
    let height: Int
    /// Four bytes per pixel (red, green, blue, alpha).
    var pixels: [UInt8]
    /// Whether the operations are recorded. Only the `drawing` twins ask for it.
    let recording: Bool
    /// The operations, in drawing order: empty, and never allocated, while `recording` is false.
    private(set) var ops: [ClassicDrawOp]

    /// A picture of `width` × `height` skin pixels, `opaque` black (a window) or fully transparent
    /// (a menu), recording or not as asked.
    init(width: Int, height: Int, opaque: Bool, recording: Bool = false) {
        self.width = width
        self.height = height
        self.recording = recording
        self.ops = []
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        if opaque {
            for index in 0 ..< width * height {
                pixels[4 * index + 3] = 255
            }
        }
        self.pixels = pixels
    }

    /// The picture as it stands.
    func bitmap() -> ClassicBitmap {
        ClassicBitmap(width: width, height: height, pixels: pixels)
    }

    /// The record of what was drawn — and nothing at all when the canvas does not record.
    mutating func record(_ op: ClassicDrawOp) {
        guard recording else { return }
        ops.append(op)
    }

    /// Copies the pixels of `source` of `sheet` into the picture at the destination top-left,
    /// clipped to the picture and to the patch's size.
    mutating func blit(_ sheet: ClassicBitmap, source: ClassicRect,
                       destinationX: Int, destinationY: Int) {
        // Clip to the picture.
        let left = max(destinationX, 0)
        let top = max(destinationY, 0)
        let right = min(destinationX + source.width, width)
        let bottom = min(destinationY + source.height, height)
        guard left < right, top < bottom else { return }
        // The part of the patch this clip takes: the clip only shrinks the drawn area, so the
        // source stays inside the patch (which callers keep inside the sheet).
        let fromX = source.x + (left - destinationX)
        let fromY = source.y + (top - destinationY)
        let patchWidth = right - left
        let patchHeight = bottom - top
        guard fromX + patchWidth <= sheet.width, fromY + patchHeight <= sheet.height else { return }

        // Row by row: one slice copy, no per-pixel objects.
        for row in 0 ..< patchHeight {
            let sourceStart = 4 * ((fromY + row) * sheet.width + fromX)
            let sourceEnd = sourceStart + 4 * patchWidth
            let destinationStart = 4 * ((top + row) * width + left)
            let destinationEnd = destinationStart + 4 * patchWidth
            guard sourceEnd <= sheet.pixels.count, destinationEnd <= pixels.count else { return }
            pixels.replaceSubrange(destinationStart ..< destinationEnd,
                                   with: sheet.pixels[sourceStart ..< sourceEnd])
        }
    }

    /// One pixel of the picture, clipped to it.
    mutating func writePixel(x: Int, y: Int, colour: ClassicRGBA) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        let at = 4 * (y * width + x)
        guard at + 3 < pixels.count else { return }
        pixels[at] = colour.red
        pixels[at + 1] = colour.green
        pixels[at + 2] = colour.blue
        pixels[at + 3] = colour.alpha
    }
}

// MARK: - Rectangles of skin pixels

extension ClassicRect {
    /// The part two rectangles share, or nil when they share no pixel.
    func intersecting(_ other: ClassicRect) -> ClassicRect? {
        let left = max(x, other.x)
        let top = max(y, other.y)
        let right = min(x + width, other.x + other.width)
        let bottom = min(y + height, other.y + other.height)
        guard left < right, top < bottom else { return nil }
        return ClassicRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// The smallest rectangle holding both.
    func enclosing(_ other: ClassicRect) -> ClassicRect {
        let left = min(x, other.x)
        let top = min(y, other.y)
        let right = max(x + width, other.x + other.width)
        let bottom = max(y + height, other.y + other.height)
        return ClassicRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

// MARK: - The renderer

/// Replays a drawing at the density of a skin into one buffer it holds and mutates in place (A7).
/// One renderer per window and per kind of picture (the main window, its shade, the equaliser, the
/// playlist frame, the playlist menu); the app never holds the buffer.
///
/// `identity` names the skin and its preparation (the app's generation × 16 + density): a new
/// identity, a new size or the first call replays the whole drawing. Else only the operations are
/// compared — never the pictures — and only the rectangles they changed are replayed.
public final class ClassicHDRenderer {
    /// What one `render` did (A7).
    public struct Update {
        /// Whether the whole picture was replayed.
        public let full: Bool
        /// The rectangles that were replayed, in skin pixels, at most 16 of them.
        public let dirty: [ClassicRect]
        /// Whether the drawing differed from the one rendered before. False leaves the buffer
        /// alone, with `dirty` empty.
        public let changed: Bool
        /// Why the replay was whole, nil when it was not.
        public let fullReason: String?

        public init(full: Bool, dirty: [ClassicRect], changed: Bool, fullReason: String?) {
            self.full = full
            self.dirty = dirty
            self.changed = changed
            self.fullReason = fullReason
        }
    }

    /// How many dirty rectangles are kept apart before they merge into one bounding box.
    private static let dirtyLimit = 16

    /// The buffer: (width × c) × (height × c) RGBA, referenced by the renderer alone and mutated
    /// in place, so its address stays the same from one render to the next.
    private var buffer: [UInt8] = []
    /// The size of the buffer in skin pixels, and the density it was built at.
    private var bufferWidth = 0
    private var bufferHeight = 0
    private var bufferDensity = 0
    /// The identity and the drawing of the last render, kept to compare the operations.
    private var lastIdentity: Int? = nil
    private var lastDrawing: ClassicDrawing? = nil
    /// One expanded row, built once per source row and copied to the c rows that share it.
    private var rowScratch: [UInt8] = []

    public init() {}

    // MARK: Rendering

    /// Renders `drawing` with `skin` at the identity `identity`, and says what it did.
    public func render(_ drawing: ClassicDrawing, skin: ClassicSkin, identity: Int) -> Update {
        let c = min(8, max(1, skin.density))
        let width = drawing.width
        let height = drawing.height
        guard width > 0, height > 0 else {
            // Nothing to draw: the buffer goes empty and the record is kept.
            buffer = []
            bufferWidth = 0
            bufferHeight = 0
            bufferDensity = c
            lastIdentity = identity
            lastDrawing = drawing
            return Update(full: false, dirty: [], changed: false, fullReason: nil)
        }

        // A new size, a new density, a new identity or the first call replays the whole drawing.
        var reason: String? = nil
        if lastIdentity == nil {
            reason = "first render"
        } else if lastIdentity != identity {
            reason = "new identity"
        } else if bufferWidth != width || bufferHeight != height {
            reason = "new size"
        } else if bufferDensity != c {
            reason = "new density"
        }

        var dirty: [ClassicRect] = []
        var changed = true
        if reason == nil, let previous = lastDrawing {
            if previous.ops == drawing.ops {
                // The same drawing: nothing is touched.
                lastIdentity = identity
                lastDrawing = drawing
                return Update(full: false, dirty: [], changed: false, fullReason: nil)
            }
            dirty = dirtyRects(old: previous.ops, new: drawing.ops, width: width, height: height)
            if dirty.isEmpty {
                // The operations differ, but every difference lands outside the window.
                lastIdentity = identity
                lastDrawing = drawing
                return Update(full: false, dirty: [], changed: false, fullReason: nil)
            }
        }
        if reason != nil {
            dirty = [ClassicRect(x: 0, y: 0, width: width, height: height)]
        }

        // The buffer, built once and then mutated in place.
        if bufferWidth != width || bufferHeight != height || bufferDensity != c || buffer.isEmpty {
            buffer = [UInt8](repeating: 0, count: 4 * width * c * height * c)
            bufferWidth = width
            bufferHeight = height
            bufferDensity = c
        }
        rowScratch = []

        let stride = bufferWidth * c * 4
        buffer.withUnsafeMutableBufferPointer { destination in
            guard let out = destination.baseAddress else { return }
            if reason != nil {
                // A whole replay starts from an empty buffer, so a drawing whose first operation
                // does not cover every pixel cannot leave the previous picture behind.
                memset(out, 0, destination.count)
            }
            for rect in dirty {
                replay(rect, ops: drawing.ops, skin: skin, c: c, stride: stride,
                       into: destination)
            }
        }

        lastIdentity = identity
        lastDrawing = drawing
        return Update(full: reason != nil, dirty: dirty, changed: changed, fullReason: reason)
    }

    /// A copy of `rect` of the buffer at c, in its own array: what the tiles and the visualiser
    /// patch are built from (A7, B2).
    public func rows(_ rect: ClassicRect) -> ClassicBitmap {
        let c = min(8, max(1, bufferDensity))
        guard bufferWidth > 0, bufferHeight > 0, rect.width > 0, rect.height > 0,
              !buffer.isEmpty else {
            return ClassicBitmap(width: 0, height: 0, pixels: [])
        }
        let left = max(rect.x, 0)
        let top = max(rect.y, 0)
        let right = min(rect.x + rect.width, bufferWidth)
        let bottom = min(rect.y + rect.height, bufferHeight)
        guard left < right, top < bottom else {
            return ClassicBitmap(width: 0, height: 0, pixels: [])
        }
        let outWidth = (right - left) * c
        let outStride = outWidth * 4
        let stride = bufferWidth * c * 4
        var pixels = [UInt8](repeating: 0, count: outStride * (bottom - top) * c)
        buffer.withUnsafeBufferPointer { from in
            pixels.withUnsafeMutableBufferPointer { to in
                guard let base = from.baseAddress, let out = to.baseAddress else { return }
                for row in top ..< bottom {
                    // The c rows this skin pixel row holds, copied whole.
                    let sourceStart = row * c * stride + left * c * 4
                    let destinationStart = (row - top) * c * outStride
                    for copy in 0 ..< c {
                        memcpy(out + destinationStart + copy * outStride,
                               base + sourceStart + copy * stride, outStride)
                    }
                }
            }
        }
        return ClassicBitmap(width: outWidth, height: (bottom - top) * c, pixels: pixels)
    }

    /// The buffer, for tests only: the app never holds it.
    var pixels: [UInt8] { buffer }

    // MARK: The dirty rectangles

    /// The rectangles to replay: the destinations of the operations that differ, clipped to the
    /// window, the empty ones dropped and more than 16 merged into their bounding box (A7).
    private func dirtyRects(old: [ClassicDrawOp], new: [ClassicDrawOp],
                           width: Int, height: Int) -> [ClassicRect] {
        let window = ClassicRect(x: 0, y: 0, width: width, height: height)
        var rects: [ClassicRect] = []
        func add(_ op: ClassicDrawOp) {
            guard let destination = op.destination,
                  let clipped = destination.intersecting(window) else { return }
            rects.append(clipped)
        }

        if old.count == new.count {
            for index in 0 ..< old.count where old[index] != new[index] {
                add(old[index])
                add(new[index])
            }
        } else {
            // The common prefix and the common suffix are kept: only what lies between them is
            // replayed, the operations of both drawings.
            let shared = min(old.count, new.count)
            var prefix = 0
            while prefix < shared, old[prefix] == new[prefix] { prefix += 1 }
            var suffix = 0
            while suffix < shared - prefix,
                  old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
                suffix += 1
            }
            for index in prefix ..< old.count - suffix { add(old[index]) }
            for index in prefix ..< new.count - suffix { add(new[index]) }
        }
        return merge(rects)
    }

    /// Drops the empty rectangles and, above `dirtyLimit` of them, merges them into their bounding
    /// box (again, while there are more than `dirtyLimit`).
    private func merge(_ rects: [ClassicRect]) -> [ClassicRect] {
        var kept = [ClassicRect]()
        kept.reserveCapacity(min(rects.count, Self.dirtyLimit))
        for rect in rects where rect.width > 0 && rect.height > 0 {
            kept.append(rect)
        }
        while kept.count > Self.dirtyLimit {
            var bounding = kept[0]
            for rect in kept[1...] { bounding = bounding.enclosing(rect) }
            kept = [bounding]
        }
        return kept
    }

    // MARK: The replay

    /// Replays `ops` over one rectangle of the buffer, in order, each operation clipped to it
    /// (A7). The first `fill` clears the part of the rectangle it covers.
    private func replay(_ rect: ClassicRect, ops: [ClassicDrawOp], skin: ClassicSkin, c: Int,
                        stride: Int, into destination: UnsafeMutableBufferPointer<UInt8>) {
        let window = ClassicRect(x: 0, y: 0, width: bufferWidth, height: bufferHeight)
        guard let area = rect.intersecting(window) else { return }
        for op in ops {
            switch op {
            case let .fill(opRect, colour):
                guard let clipped = opRect.intersecting(area) else { continue }
                fill(clipped, colour: colour, c: c, stride: stride, into: destination)

            case let .copy(sheet, source, x, y):
                let placed = ClassicRect(x: x, y: y, width: source.width, height: source.height)
                guard let clipped = placed.intersecting(area) else { continue }
                // The sheet at c when the skin carries one, else the 1× sheet, expanded on the fly.
                let hd = c > 1 ? skin.hdSheets[sheet] : nil
                let sheetBitmap = hd ?? skin.sheets[sheet]
                guard let sheetBitmap, sheetBitmap.width > 0, sheetBitmap.height > 0 else { continue }
                let scale = hd == nil ? 1 : c
                copy(sheetBitmap, source: source, x: x, y: y, clipped: clipped, scale: scale,
                     c: c, stride: stride, into: destination)

            case let .picture(picture, x, y):
                let placed = ClassicRect(x: x, y: y, width: picture.width, height: picture.height)
                guard let clipped = placed.intersecting(area) else { continue }
                pictureInto(picture, x: x, y: y, clipped: clipped, c: c, stride: stride,
                            into: destination)

            case let .points(bounds, drawn):
                guard let clipped = bounds.intersecting(area) else { continue }
                drawPoints(drawn, bounds: clipped, c: c, stride: stride, into: destination)
            }
        }
    }

    /// Clears `clipped`: every skin pixel a c × c square of `colour`. The row is built once in
    /// `rowScratch`, as `copy` builds its expanded row, then copied to the c rows that share it: no
    /// allocation per operation, however many fills a replay runs.
    private func fill(_ clipped: ClassicRect, colour: ClassicRGBA, c: Int, stride: Int,
                      into destination: UnsafeMutableBufferPointer<UInt8>) {
        let outStride = clipped.width * c * 4
        guard let out = destination.baseAddress else { return }
        if rowScratch.count < outStride {
            rowScratch = [UInt8](repeating: 0, count: outStride)
        }
        rowScratch.withUnsafeMutableBufferPointer { expanded in
            guard let row = expanded.baseAddress else { return }
            var at = 0
            while at < outStride {
                row[at] = colour.red
                row[at + 1] = colour.green
                row[at + 2] = colour.blue
                row[at + 3] = colour.alpha
                at += 4
            }
            for skinRow in 0 ..< clipped.height {
                let first = (clipped.y + skinRow) * c * stride + clipped.x * c * 4
                // The row is built once, then copied to the c rows that share it.
                for copy in 0 ..< c {
                    memcpy(out + first + copy * stride, row, outStride)
                }
            }
        }
    }

    /// Copies part of a sheet over `clipped`. `source` is in the 1× sheet's pixels and `x`, `y` the
    /// operation's destination, so the source starts at `source.x + clipped.x - x` (A7). `scale` is
    /// c when the sheet read is the one at c, 1 when it is the 1× sheet.
    private func copy(_ sheet: ClassicBitmap, source: ClassicRect, x: Int, y: Int,
                      clipped: ClassicRect, scale: Int, c: Int, stride: Int,
                      into destination: UnsafeMutableBufferPointer<UInt8>) {
        let fromX = source.x + (clipped.x - x)
        let fromY = source.y + (clipped.y - y)
        let patchWidth = clipped.width
        let patchHeight = clipped.height
        guard fromX >= 0, fromY >= 0,
              fromX + patchWidth <= sheet.width, fromY + patchHeight <= sheet.height else { return }
        let outStride = patchWidth * c * 4
        guard let out = destination.baseAddress else { return }

        if scale == c, c > 1 {
            // The sheet at c: the c × c square of one skin pixel is exactly one of its pixels.
            let sheetStride = sheet.width * 4
            let sourceColumn = fromX * c
            guard sheet.height >= (fromY + patchHeight) * c,
                  sheet.width >= (fromX + patchWidth) * c else { return }
            sheet.pixels.withUnsafeBufferPointer { from in
                guard let base = from.baseAddress else { return }
                for skinRow in 0 ..< patchHeight {
                    let sourceStart = (fromY + skinRow) * c * sheetStride + sourceColumn * 4
                    let destinationStart = (clipped.y + skinRow) * c * stride + clipped.x * c * 4
                    for copy in 0 ..< c {
                        memcpy(out + destinationStart + copy * stride,
                               base + sourceStart + copy * sheetStride, outStride)
                    }
                }
            }
            return
        }

        // The 1× sheet: one expanded row built at a time, then copied to the c rows that share it.
        if rowScratch.count < outStride {
            rowScratch = [UInt8](repeating: 0, count: outStride)
        }
        rowScratch.withUnsafeMutableBufferPointer { expanded in
            guard let row = expanded.baseAddress else { return }
            sheet.pixels.withUnsafeBufferPointer { from in
                for skinRow in 0 ..< patchHeight {
                    let sourceStart = 4 * ((fromY + skinRow) * sheet.width + fromX)
                    let sourceEnd = sourceStart + 4 * patchWidth
                    guard sourceEnd <= from.count else { return }
                    ClassicHDRenderer.expandRow(from, start: sourceStart, pixels: patchWidth, by: c,
                                                into: row)
                    let destinationStart = (clipped.y + skinRow) * c * stride + clipped.x * c * 4
                    for copy in 0 ..< c {
                        memcpy(out + destinationStart + copy * stride, row, outStride)
                    }
                }
            }
        }
    }

    /// One row of `pixels` 1× pixels from `start` in `from`, each written `c` times into `row`: four
    /// bytes read once per pixel, then copied, with no division per output pixel.
    private static func expandRow(_ from: UnsafeBufferPointer<UInt8>, start: Int, pixels: Int,
                                  by c: Int, into row: UnsafeMutablePointer<UInt8>) {
        guard let source = from.baseAddress else { return }
        var out = row
        var at = source + start
        for _ in 0 ..< pixels {
            for _ in 0 ..< c {
                out.update(from: at, count: 4)
                out += 4
            }
            at += 4
        }
    }

    /// Copies a 1× picture that is not a sheet over `clipped`, every pixel a c × c square, all four
    /// bytes as they are.
    private func pictureInto(_ picture: ClassicBitmap, x: Int, y: Int, clipped: ClassicRect,
                             c: Int, stride: Int,
                             into destination: UnsafeMutableBufferPointer<UInt8>) {
        // The picture is drawn at its top-left (x, y), so the clip starts at that offset inside it.
        let originX = clipped.x - x
        let originY = clipped.y - y
        let patchWidth = clipped.width
        let patchHeight = clipped.height
        guard originX >= 0, originY >= 0,
              originX + patchWidth <= picture.width,
              originY + patchHeight <= picture.height else { return }
        let outStride = patchWidth * c * 4
        guard let out = destination.baseAddress else { return }
        if rowScratch.count < outStride {
            rowScratch = [UInt8](repeating: 0, count: outStride)
        }
        rowScratch.withUnsafeMutableBufferPointer { expanded in
            guard let row = expanded.baseAddress else { return }
            picture.pixels.withUnsafeBufferPointer { from in
                for skinRow in 0 ..< patchHeight {
                    let sourceStart = 4 * ((originY + skinRow) * picture.width + originX)
                    let sourceEnd = sourceStart + 4 * patchWidth
                    guard sourceEnd <= from.count else { return }
                    ClassicHDRenderer.expandRow(from, start: sourceStart, pixels: patchWidth, by: c,
                                                into: row)
                    let destinationStart = (clipped.y + skinRow) * c * stride + clipped.x * c * 4
                    for copy in 0 ..< c {
                        memcpy(out + destinationStart + copy * stride, row, outStride)
                    }
                }
            }
        }
    }

    /// Draws single pixels over `bounds` (already clipped to the rectangle being replayed), each a
    /// c × c square.
    private func drawPoints(_ drawn: [ClassicDrawPoint], bounds: ClassicRect, c: Int, stride: Int,
                        into destination: UnsafeMutableBufferPointer<UInt8>) {
        guard let out = destination.baseAddress else { return }
        if rowScratch.count < c * 4 {
            rowScratch = [UInt8](repeating: 0, count: c * 4)
        }
        rowScratch.withUnsafeMutableBufferPointer { expanded in
            guard let row = expanded.baseAddress else { return }
            for point in drawn {
                guard point.x >= bounds.x, point.x < bounds.x + bounds.width,
                      point.y >= bounds.y, point.y < bounds.y + bounds.height else { continue }
                row[0] = point.colour.red
                row[1] = point.colour.green
                row[2] = point.colour.blue
                row[3] = point.colour.alpha
                var at = 4
                while at < c * 4 {
                    row[at] = row[0]
                    row[at + 1] = row[1]
                    row[at + 2] = row[2]
                    row[at + 3] = row[3]
                    at += 4
                }
                let destinationStart = point.y * c * stride + point.x * c * 4
                for copy in 0 ..< c {
                    memcpy(out + destinationStart + copy * stride, row, c * 4)
                }
            }
        }
    }
}