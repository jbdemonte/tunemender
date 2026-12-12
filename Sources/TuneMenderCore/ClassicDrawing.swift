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

    /// Internal: the composers are the only producers, and every drawing they make starts with a
    /// fill of the whole window.
    init(width: Int, height: Int, ops: [ClassicDrawOp], bitmap: ClassicBitmap) {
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

/// Whether `bytes` holds a picture of `width` × `height` pixels of four bytes, without overflow:
/// what the overlays drawn in place ask before they touch a byte.
func classicHolds(_ bytes: UnsafeMutableRawBufferPointer, width: Int, height: Int) -> Bool {
    guard width >= 0, height >= 0 else { return false }
    let (area, wide) = width.multipliedReportingOverflow(by: height)
    let (count, big) = area.multipliedReportingOverflow(by: 4)
    return !wide && !big && bytes.count >= count
}

/// `origin + length` for a positive length, Int.max when the sum overflows: the end of a run of
/// pixels, which a clip can only bring back down.
func classicEnd(_ origin: Int, _ length: Int) -> Int {
    let (end, overflow) = origin.addingReportingOverflow(length)
    return overflow ? Int.max : end
}

/// `[origin, origin + length)` within `[0, limit)`, without overflow, or nil when they share
/// nothing: the part of a picture's rows or columns that lands inside a window, a mask or a sheet.
func classicOverlap(_ origin: Int, _ length: Int, within limit: Int) -> Range<Int>? {
    guard length > 0, limit > 0 else { return nil }
    let low = max(origin, 0)
    let high = min(classicEnd(origin, length), limit)
    return low < high ? low ..< high : nil
}

extension ClassicRect {
    /// The part two rectangles share, or nil when they share no pixel. No sum overflows: an end
    /// past Int.max is Int.max, and the shared part is never wider than either rectangle.
    func intersecting(_ other: ClassicRect) -> ClassicRect? {
        guard width > 0, height > 0, other.width > 0, other.height > 0 else { return nil }
        let left = max(x, other.x)
        let top = max(y, other.y)
        let right = min(classicEnd(x, width), classicEnd(other.x, other.width))
        let bottom = min(classicEnd(y, height), classicEnd(other.y, other.height))
        guard left < right, top < bottom else { return nil }
        let (shownWidth, wide) = right.subtractingReportingOverflow(left)
        let (shownHeight, tall) = bottom.subtractingReportingOverflow(top)
        return ClassicRect(x: left, y: top, width: wide ? Int.max : shownWidth,
                           height: tall ? Int.max : shownHeight)
    }

    /// The smallest rectangle holding both, its sides at most Int.max.
    func enclosing(_ other: ClassicRect) -> ClassicRect {
        let left = min(x, other.x)
        let top = min(y, other.y)
        let right = max(classicEnd(x, width), classicEnd(other.x, other.width))
        let bottom = max(classicEnd(y, height), classicEnd(other.y, other.height))
        let (shownWidth, wide) = right.subtractingReportingOverflow(left)
        let (shownHeight, tall) = bottom.subtractingReportingOverflow(top)
        return ClassicRect(x: left, y: top, width: wide ? Int.max : shownWidth,
                           height: tall ? Int.max : shownHeight)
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

    /// For the measuring commands (B4): how many times the buffer was allocated — once per size
    /// and density, never again while they stay — and the bytes `rows` copied out of it.
    public private(set) var bufferAllocations = 0
    public private(set) var rowsBytes = 0

    public init() {}

    // MARK: Rendering

    /// Renders `drawing` with `skin` at the identity `identity`, and says what it did.
    public func render(_ drawing: ClassicDrawing, skin: ClassicSkin, identity: Int) -> Update {
        let c = min(8, max(1, skin.density))
        let width = drawing.width
        let height = drawing.height
        let bytes = width > 0 && height > 0
            ? [4, c, width, c, height].reduce(Int?(1)) { total, factor in
                total.flatMap { value in
                    let (product, overflow) = value.multipliedReportingOverflow(by: factor)
                    return overflow ? nil : product
                }
            }
            : nil
        guard let bytes else {
            // Nothing to draw: the buffer goes empty and the record is kept. A picture that was
            // shown is gone, so the update says so — a view keeping its tiles on `changed ==
            // false` would show the old one.
            let shown = !buffer.isEmpty
            let reason: String? = !shown ? nil
                : lastIdentity != identity ? "new identity" : "new size"
            buffer = []
            bufferWidth = 0
            bufferHeight = 0
            bufferDensity = c
            lastIdentity = identity
            lastDrawing = drawing
            return Update(full: shown, dirty: [], changed: shown, fullReason: reason)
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
            buffer = [UInt8](repeating: 0, count: bytes)
            bufferAllocations += 1
            bufferWidth = width
            bufferHeight = height
            bufferDensity = c
        }
        let stride = bufferWidth * c * 4
        // One row of the window at c, kept from one render to the next: no operation of a replay
        // allocates.
        if rowScratch.count < stride {
            rowScratch = [UInt8](repeating: 0, count: stride)
        }

        buffer.withUnsafeMutableBufferPointer { destination in
            guard let out = destination.baseAddress else { return }
            if reason != nil {
                // A whole replay starts from an empty buffer, so a drawing whose first operation
                // does not cover every pixel cannot leave the previous picture behind.
                memset(out, 0, destination.count)
            }
            for rect in dirty {
                // A partial replay empties its rectangle first, as the whole replay does: every
                // operation overwrites, so the pixels come out as a fresh renderer gives them
                // whatever the first operation covers.
                if reason == nil {
                    for skinRow in rect.y ..< rect.y + rect.height {
                        for copy in 0 ..< c {
                            memset(out + (skinRow * c + copy) * stride + rect.x * c * 4, 0,
                                   rect.width * c * 4)
                        }
                    }
                }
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
        guard let size = rowsSize(rect) else { return ClassicBitmap(width: 0, height: 0, pixels: []) }
        var pixels = [UInt8](repeating: 0, count: 4 * size.width * size.height)
        _ = pixels.withUnsafeMutableBytes { rows(rect, into: $0) }
        return ClassicBitmap(width: size.width, height: size.height, pixels: pixels)
    }

    /// The size, in pixels at c, of what `rows(rect)` gives: the part of `rect` inside the window,
    /// times c; nil when they share nothing or nothing has been rendered.
    public func rowsSize(_ rect: ClassicRect) -> (width: Int, height: Int)? {
        guard let (columns, lines) = shared(rect) else { return nil }
        let c = min(8, max(1, bufferDensity))
        return (columns.count * c, lines.count * c)
    }

    /// The same copy as `rows(rect)`, written into `bytes` — where a tile or the visualiser patch
    /// is composed before it goes to its layer (B2) — which must hold at least 4 × width × height
    /// bytes of `rowsSize`; every one of those bytes is written.
    /// Returns that size, or nil, writing nothing, when the rectangle shares nothing with the
    /// window or `bytes` is too small.
    @discardableResult
    public func rows(_ rect: ClassicRect,
                     into bytes: UnsafeMutableRawBufferPointer) -> (width: Int, height: Int)? {
        guard let (columns, lines) = shared(rect), let out = bytes.baseAddress else { return nil }
        let c = min(8, max(1, bufferDensity))
        let outWidth = columns.count * c
        let outStride = outWidth * 4
        guard bytes.count >= outStride * lines.count * c else { return nil }
        let stride = bufferWidth * c * 4
        buffer.withUnsafeBufferPointer { from in
            guard let base = from.baseAddress else { return }
            for row in lines {
                // The c rows this skin pixel row holds, copied whole.
                let sourceStart = row * c * stride + columns.lowerBound * c * 4
                let destinationStart = (row - lines.lowerBound) * c * outStride
                for copy in 0 ..< c {
                    memcpy(out + destinationStart + copy * outStride,
                           base + sourceStart + copy * stride, outStride)
                }
            }
        }
        rowsBytes += outStride * lines.count * c
        return (outWidth, lines.count * c)
    }

    /// Read access to the pixels `rows(rect, into:)` would copy, where they lie in the buffer, for
    /// the time of `body`: the address of the top-left one, the bytes from one row to the next,
    /// and the size of `rowsSize`. Nil, without calling `body`, when the rectangle shares nothing
    /// with the window. `body` must not keep the address.
    public func withRows<Result>(_ rect: ClassicRect,
                                 _ body: (UnsafeRawPointer, Int, (width: Int, height: Int)) -> Result)
        -> Result? {
        guard let (columns, lines) = shared(rect) else { return nil }
        let c = min(8, max(1, bufferDensity))
        let stride = bufferWidth * c * 4
        return buffer.withUnsafeBytes { from -> Result? in
            guard let base = from.baseAddress else { return nil }
            let start = lines.lowerBound * c * stride + columns.lowerBound * c * 4
            return body(base + start, stride, (columns.count * c, lines.count * c))
        }
    }

    /// The columns and rows of `rect` inside the window rendered last, or nil.
    private func shared(_ rect: ClassicRect) -> (Range<Int>, Range<Int>)? {
        guard bufferWidth > 0, bufferHeight > 0, !buffer.isEmpty,
              let columns = classicOverlap(rect.x, rect.width, within: bufferWidth),
              let lines = classicOverlap(rect.y, rect.height, within: bufferHeight) else {
            return nil
        }
        return (columns, lines)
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

    /// Drops the empty rectangles and the repeated ones (an operation that changes its source but
    /// not its destination gives the same rectangle twice) and, above `dirtyLimit` of them, merges
    /// them into their bounding box.
    private func merge(_ rects: [ClassicRect]) -> [ClassicRect] {
        var kept = [ClassicRect]()
        kept.reserveCapacity(Self.dirtyLimit + 1)
        var bounding: ClassicRect? = nil
        for rect in rects where rect.width > 0 && rect.height > 0 {
            bounding = bounding?.enclosing(rect) ?? rect
            if kept.count <= Self.dirtyLimit, !kept.contains(rect) {
                kept.append(rect)
            }
        }
        if kept.count > Self.dirtyLimit, let bounding { return [bounding] }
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
        // `clipped` lies inside the destination, so `clipped.x - x` is between 0 and its width;
        // only the sum with the source can overflow, and a source that far is outside any sheet.
        let (fromX, wide) = source.x.addingReportingOverflow(clipped.x - x)
        let (fromY, tall) = source.y.addingReportingOverflow(clipped.y - y)
        let patchWidth = clipped.width
        let patchHeight = clipped.height
        guard !wide, !tall, fromX >= 0, fromY >= 0,
              fromX <= sheet.width - patchWidth, fromY <= sheet.height - patchHeight else { return }
        let outStride = patchWidth * c * 4
        guard let out = destination.baseAddress else { return }

        if scale == c, c > 1 {
            // The sheet at c: the c × c square of one skin pixel is exactly one of its pixels.
            let sheetStride = sheet.width * 4
            let sourceColumn = fromX * c
            guard fromY + patchHeight <= sheet.height / c,
                  fromX + patchWidth <= sheet.width / c else { return }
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