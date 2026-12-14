import Foundation

// MARK: - Bounded arithmetic

/// `a × b`, or nil when it overflows or is not positive: the products of the memory budget are
/// weighed before they are counted, and a picture that would not fit in an `Int` does not fit in
/// the budget either.
private func hdProduct(_ a: Int, _ b: Int) -> Int? {
    let (value, overflow) = a.multipliedReportingOverflow(by: b)
    return overflow || value <= 0 ? nil : value
}

/// `a + b`, or nil when it overflows.
private func hdSum(_ a: Int, _ b: Int) -> Int? {
    let (value, overflow) = a.addingReportingOverflow(b)
    return overflow ? nil : value
}

// MARK: - The three densities (A6 of task 084)

/// What the screen asked for and what the windows will be composed at. Three densities are kept
/// apart:
/// - `t`, asked by the screen (`asked`): `max(scale, 1 / backing) × backing`, screen pixels per
///   skin pixel;
/// - `c`, composed (`composed`): what the windows are drawn at;
/// - `r`, used (`ClassicHDChoice.used?.density`): the density of the HD picture each sheet got.
///
/// A value is made only by `ClassicSkin.hdDensity(scale:backing:enabled:playlistArea(forced:))`, so
/// that the whole context of the decision travels with it; a test makes one through `@testable`.
public struct ClassicHDDensity: Equatable, Sendable {
    /// `t`: the screen's ask, in screen pixels per skin pixel. 1 when an input was not usable.
    public let asked: Double
    /// `c`: 1 … 8, what the windows are composed at.
    public let composed: Int
    /// True when the memory budget of parts 2 and 3 lowered `c` (a forced density is lowered too).
    public let budgetLimited: Bool
    /// The playlist's area in skin pixels, as the caller measured it: B2 counts it at `c²` and falls
    /// back to density 1 when that is over 4 194 304 pixels.
    public let playlistArea: Int

    init(asked: Double, composed: Int, budgetLimited: Bool, playlistArea: Int) {
        self.asked = asked
        self.composed = composed
        self.budgetLimited = budgetLimited
        self.playlistArea = playlistArea
    }

    /// One pixel per skin pixel, nothing asked: what the app holds before any ask, and without a
    /// skin. No skin is read to make it.
    public static let one = ClassicHDDensity(asked: 1, composed: 1, budgetLimited: false,
                                             playlistArea: 0)
}

// MARK: - The memory budget (A6, parts 2 and 3)

extension ClassicHDDensity {
    /// The 192 MiB of parts 2 and 3: what HD adds to composition.
    static let compositionBudget = 192 * 1024 * 1024
    /// The 128 MiB of part 4: the work of preparing one candidate.
    static let workBudget = 128 * 1024 * 1024
    /// A playlist drawn at `c` covers `area × c²` pixels; over 4 194 304 it falls back to density 1
    /// and is not counted in part 3 (B2).
    public static let playlistPixelCap = 4_194_304

    /// Part 3: the main window and the equaliser, 275 × 116 each, and the playlist when it is drawn
    /// at `c`, each about three copies (renderer buffer, the surface each layer shows and its
    /// spare): `3 × 4 × c² × area`.
    ///
    /// The playlist term is weighed with a division and never with a multiplication:
    /// `playlistArea × c²` overflows for the areas a large playlist reaches, while
    /// `4 194 304 / (c · c)` cannot, and the two comparisons are the same. Every product below is
    /// bounded by the budget itself or by that division, so none can overflow.
    static func presentationBytes(composed c: Int, playlistArea: Int) -> Int {
        let square = c * c
        var total = 12 * square * (275 * 116 + 275 * 116)
        let cap = playlistPixelCap / square
        if playlistArea > 0, playlistArea <= cap {
            total += 12 * square * playlistArea
        }
        return total
    }

    /// Part 2: Σ over the sheets with candidates of `4 × (w · c) × (h · c)`, w × h the sheet's size
    /// after `withStandIns()`. A sum that would not fit in an `Int` is `Int.max`: over the budget.
    static func pictureBytes(sheets: [ClassicSheet: ClassicBitmap],
                             candidates: [ClassicSheet: [ClassicHDCandidate]],
                             composed c: Int) -> Int {
        var total = 0
        for sheet in ClassicSheet.allCases {
            guard candidates[sheet]?.isEmpty == false, let bitmap = sheets[sheet],
                  bitmap.width > 0, bitmap.height > 0 else { continue }
            guard let width = hdProduct(bitmap.width, c),
                  let height = hdProduct(bitmap.height, c),
                  let area = hdProduct(width, height),
                  let bytes = hdProduct(area, 4),
                  let sum = hdSum(total, bytes)
            else { return Int.max }
            total = sum
        }
        return total
    }

    /// Parts 2 and 3 at `c`: what HD adds to composition, weighed against the 192 MiB budget by
    /// `hdDensity` and again by `prepared`. `Int.max` when it does not fit in an `Int`.
    static func compositionBytes(sheets: [ClassicSheet: ClassicBitmap],
                                 candidates: [ClassicSheet: [ClassicHDCandidate]],
                                 composed c: Int, playlistArea: Int) -> Int {
        let pictures = pictureBytes(sheets: sheets, candidates: candidates, composed: c)
        return hdSum(pictures, presentationBytes(composed: c, playlistArea: playlistArea)) ?? Int.max
    }

    /// The highest density from `c` down whose composition fits in the budget, and whether the
    /// budget lowered it.
    static func withinBudget(_ c: Int, sheets: [ClassicSheet: ClassicBitmap],
                             candidates: [ClassicSheet: [ClassicHDCandidate]],
                             playlistArea: Int) -> (composed: Int, lowered: Bool) {
        var c = c
        var lowered = false
        while c > 1, compositionBytes(sheets: sheets, candidates: candidates, composed: c,
                                      playlistArea: playlistArea) > compositionBudget {
            c -= 1
            lowered = true
        }
        return (c, lowered)
    }
}

// MARK: - The density of a skin, and the choice order

extension ClassicSkin {
    /// The density to compose this skin at (A6): `t` from the screen, `c` from `t`, the HD pictures
    /// this skin holds and the memory budget. `playlistArea` is the playlist's area in skin pixels
    /// (B2 counts it at `c²`); `forced` is the density the user chose, clamped to 1 … 8 and still
    /// lowered by the budget.
    ///
    /// A non-finite or non-positive input, or a negative `playlistArea`, answers composed 1: there
    /// is nothing to go on, so the skin is drawn at one pixel per skin pixel.
    public func hdDensity(scale: Double, backing: Double, enabled: Bool,
                          playlistArea: Int, forced: Int? = nil) -> ClassicHDDensity {
        // Both of the screen's numbers must be finite and positive for `t` to mean anything, and a
        // playlist has no negative area. An input that is not usable answers composed 1, with no
        // ask and no playlist area to carry.
        // `max(scale, 1 / backing) × backing` is `max(scale × backing, 1)` for a positive backing:
        // no reciprocal, so a tiny backing cannot make it infinite. A product that overflows is no
        // more usable than an infinite input.
        let product = scale * backing
        let screenUsable = scale.isFinite && backing.isFinite && scale > 0 && backing > 0
            && product.isFinite
        let usable = screenUsable && playlistArea >= 0
        let t = usable ? max(product, 1) : 1
        let area = usable ? playlistArea : 0
        guard enabled, let pictures = hd, usable else {
            // Disabled or no HD picture: composed 1. The ask is still what the screen said; an
            // unusable input has no ask to report, so it reports 1.
            return ClassicHDDensity(asked: t, composed: 1, budgetLimited: false, playlistArea: area)
        }

        var c: Int
        if let forced {
            // The user's choice, clamped. The budget below still lowers it.
            c = min(max(forced, 1), 8)
        } else {
            // The epsilon keeps a screen that asks exactly 3 from being rounded up by a binary
            // double that landed a hair above 3.
            // Capped at 8 as a Double first: a huge but finite t never reaches the Int conversion.
            let asked = Int(min(ceil(t - 0.000_001), 8))
            if asked <= 1 {
                c = 1
            } else {
                c = min(asked, 8)
                // A layer cannot draw a density the pictures do not hold; when the largest one is an
                // exact divisor of `c`, the layer enlarges the picture exactly instead.
                if pictures.largestDensity < c, c % pictures.largestDensity == 0 {
                    c = pictures.largestDensity
                }
            }
        }

        let budget = ClassicHDDensity.withinBudget(c, sheets: sheets, candidates: pictures.candidates,
                                                   playlistArea: area)
        return ClassicHDDensity(asked: t, composed: budget.composed, budgetLimited: budget.lowered,
                                playlistArea: area)
    }

    /// The choice order of one sheet's candidates (A6): those with density ≥ c in ascending order,
    /// then those below c in descending order. The first one that prepares is the sheet's picture.
    static func choiceOrder(_ candidates: [ClassicHDCandidate], composed c: Int)
        -> [ClassicHDCandidate] {
        let atLeast = candidates.filter { $0.density >= c }.sorted { $0.density < $1.density }
        let below = candidates.filter { $0.density < c }.sorted { $0.density > $1.density }
        return atLeast + below
    }
}

// MARK: - Resampling and expansion (A6)

/// Why a resample or an expansion made no picture.
public enum ClassicHDPictureError: Error, Equatable {
    /// The rectangle asked for holds no pixel of the picture.
    case emptyCrop
}

/// The picture work of task 084: the area resampling of an HD picture to the composed density, and
/// the nearest expansion of a sheet BMP.
public enum ClassicHD {
    /// The area average of `source`, taken from density `r` to density `c`, producing only the
    /// `crop` rectangle — in skin pixels, so it covers `crop.width × r` by `crop.height × r` source
    /// pixels — at `c`.
    ///
    /// For a target pixel (tx, ty): cell (tx / c, ty / c), offset (tx % c, ty % c); in units of 1/c
    /// source pixel its footprint on x is `[cellX·r·c + offX·r, cellX·r·c + (offX + 1)·r)` — that is,
    /// `[tx·r, (tx + 1)·r)` — and source pixel i covers `[i·c, (i + 1)·c)`; the weight of (i, j) is
    /// the product of the two overlaps, so the total over a footprint is r·r, however r and c compare.
    /// When r ≥ c the footprint is at least as wide as a source pixel on each axis, so it averages a
    /// box of ⌈r/c⌉ × ⌈r/c⌉ of them (8 → 4 averages 2 × 2, each weight 4 of the 16). When r < c the
    /// footprint is narrower than a source pixel, so it takes the colour of the pixel it falls in, or
    /// the weighted mix of the two it straddles: 4 → 8 duplicates every source pixel 2 × 2. A
    /// footprint never leaves its cell's r × r source pixels. Premultiplied: α = Σw·α /
    /// (r·r), colour = Σw·colour·α / Σw·α (0 when Σw·α = 0). Every division of non-negative
    /// integers rounds half up: `(n + d / 2) / d`. `r == c` is a copy.
    ///
    /// Only the source pixels a footprint meets are visited (at most `r/c + 2` per axis), read in
    /// place; the x spans and weights are made once for all rows, and the output is written into one
    /// preallocated array: no allocation per pixel. `isCancelled` is asked every 64 output rows.
    public static func resample(_ source: ClassicBitmap, from r: Int, to c: Int,
                                crop: ClassicRect,
                                isCancelled: () -> Bool = { false }) throws -> ClassicBitmap {
        precondition((1 ... 8).contains(r) && (1 ... 8).contains(c), "densities are 1 to 8")
        if isCancelled() { throw CancellationError() }
        // The crop in skin pixels, intersected with the picture's whole skin pixels (a side that is
        // not a multiple of r holds no whole skin pixel there and is left out). Its far edge is
        // computed from its own origin, without overflow whatever the rectangle.
        let (x0, x1) = span(crop.x, crop.width, within: source.width / r)
        let (y0, y1) = span(crop.y, crop.height, within: source.height / r)
        let cropWidth = x1 - x0
        let cropHeight = y1 - y0
        guard cropWidth > 0, cropHeight > 0 else { throw ClassicHDPictureError.emptyCrop }

        let outWidth = cropWidth * c
        let outHeight = cropHeight * c
        // The crop's corner in source pixels.
        let sourceLeft = x0 * r
        let sourceTop = y0 * r
        let sourceStride = source.width * 4
        let outStride = outWidth * 4
        var pixels = [UInt8](repeating: 0, count: outStride * outHeight)

        if r == c {
            // A copy: each target pixel's footprint is its own source pixel alone.
            try source.pixels.withUnsafeBufferPointer { from in
                try pixels.withUnsafeMutableBufferPointer { to in
                    for ty in 0 ..< outHeight {
                        if ty % 64 == 0, isCancelled() { throw CancellationError() }
                        let start = (sourceTop + ty) * sourceStride + sourceLeft * 4
                        UnsafeMutableRawPointer(to.baseAddress! + ty * outStride)
                            .copyMemory(from: from.baseAddress! + start, byteCount: outStride)
                    }
                }
            }
            return ClassicBitmap(width: outWidth, height: outHeight, pixels: pixels)
        }

        // In units of 1/c source pixel, a target pixel's footprint on one axis is
        // [cell·r·c + offset·r, cell·r·c + (offset + 1)·r) and source pixel i covers [i·c, (i + 1)·c):
        // it meets at most r / c + 2 source pixels. The x spans are the same on every row: made once.
        let span = r / c + 2
        var firstColumn = [Int](repeating: 0, count: outWidth)
        var columnCount = [Int](repeating: 0, count: outWidth)
        var columnWeight = [Int](repeating: 0, count: outWidth * span)
        for tx in 0 ..< outWidth {
            let low = (tx / c) * r * c + (tx % c) * r
            let high = low + r
            let first = low / c
            let last = (high - 1) / c
            firstColumn[tx] = first
            columnCount[tx] = last - first + 1
            for index in first ... last {
                columnWeight[tx * span + index - first] = min(high, (index + 1) * c) - max(low, index * c)
            }
        }
        let total = r * r
        try source.pixels.withUnsafeBufferPointer { from in
            try pixels.withUnsafeMutableBufferPointer { to in
                for ty in 0 ..< outHeight {
                    if ty % 64 == 0, isCancelled() { throw CancellationError() }
                    let low = (ty / c) * r * c + (ty % c) * r
                    let high = low + r
                    let firstRow = low / c
                    let lastRow = (high - 1) / c
                    var at = ty * outStride
                    for tx in 0 ..< outWidth {
                        // The premultiplied sums over the source pixels the footprint meets; the
                        // weight of (i, j) is the product of the two overlaps, r · r in all.
                        var red = 0, green = 0, blue = 0, alpha = 0
                        for row in firstRow ... lastRow {
                            let weightY = min(high, (row + 1) * c) - max(low, row * c)
                            var pixel = (sourceTop + row) * sourceStride + (sourceLeft + firstColumn[tx]) * 4
                            for index in 0 ..< columnCount[tx] {
                                let weighted = Int(from[pixel + 3]) * weightY * columnWeight[tx * span + index]
                                red += Int(from[pixel]) * weighted
                                green += Int(from[pixel + 1]) * weighted
                                blue += Int(from[pixel + 2]) * weighted
                                alpha += weighted
                                pixel += 4
                            }
                        }
                        // Every division half up: α = Σw·α / (r·r), colour = Σw·colour·α / Σw·α,
                        // 0 when Σw·α = 0.
                        if alpha > 0 {
                            to[at] = UInt8((red + alpha / 2) / alpha)
                            to[at + 1] = UInt8((green + alpha / 2) / alpha)
                            to[at + 2] = UInt8((blue + alpha / 2) / alpha)
                        }
                        to[at + 3] = UInt8((alpha + total / 2) / total)
                        at += 4
                    }
                }
            }
        }
        return ClassicBitmap(width: outWidth, height: outHeight, pixels: pixels)
    }

    /// The part of `[origin, origin + length)` inside `[0, limit)`, as its two ends (equal when
    /// nothing is inside). No sum can overflow: the far end saturates.
    private static func span(_ origin: Int, _ length: Int, within limit: Int) -> (Int, Int) {
        guard length > 0 else { return (0, 0) }
        let (end, overflow) = origin.addingReportingOverflow(length)
        let far = overflow ? (origin > 0 ? Int.max : Int.min) : end
        let low = min(max(origin, 0), limit)
        let high = min(max(far, 0), limit)
        return high > low ? (low, high) : (0, 0)
    }

    /// Nearest expansion: every pixel of `base` a c × c square. Each output row is built once, then
    /// copied to the c - 1 rows that share it; `isCancelled` is asked every 64 output rows.
    public static func expand(_ base: ClassicBitmap, by c: Int,
                              isCancelled: () -> Bool = { false }) throws -> ClassicBitmap {
        precondition((1 ... 8).contains(c), "densities are 1 to 8")
        if isCancelled() { throw CancellationError() }
        guard base.width > 0, base.height > 0 else { throw ClassicHDPictureError.emptyCrop }
        let outWidth = base.width * c
        let outHeight = base.height * c
        let outStride = outWidth * 4
        var pixels = [UInt8](repeating: 0, count: outStride * outHeight)
        try base.pixels.withUnsafeBufferPointer { from in
            try pixels.withUnsafeMutableBufferPointer { to in
                let out = UnsafeMutableRawPointer(to.baseAddress!)
                for y in 0 ..< base.height {
                    // Asked once for the c rows of this pixel row when they hold a multiple of 64.
                    let firstRow = y * c
                    if firstRow % 64 == 0 || firstRow / 64 != (firstRow + c - 1) / 64, isCancelled() {
                        throw CancellationError()
                    }
                    // The row, built once.
                    let first = y * c * outStride
                    var at = first
                    for x in 0 ..< base.width {
                        let pixel = (y * base.width + x) * 4
                        for _ in 0 ..< c {
                            to[at] = from[pixel]
                            to[at + 1] = from[pixel + 1]
                            to[at + 2] = from[pixel + 2]
                            to[at + 3] = from[pixel + 3]
                            at += 4
                        }
                    }
                    // Then copied to the rows that share it.
                    for copy in 1 ..< c {
                        (out + first + copy * outStride).copyMemory(from: out + first, byteCount: outStride)
                    }
                }
            }
        }
        return ClassicBitmap(width: outWidth, height: outHeight, pixels: pixels)
    }
}

// MARK: - What preparation produced (A6)

/// Why one candidate could not become a sheet's picture. `detail` is English, `shownDetail` is
/// translated.
public struct ClassicHDFailure: Equatable, Sendable {
    public let path: String
    public let density: Int
    public let detail: String
    public let shownDetail: String

    public init(path: String, density: Int, detail: String, shownDetail: String) {
        self.path = path
        self.density = density
        self.detail = detail
        self.shownDetail = shownDetail
    }
}

/// What became of one sheet's candidates. `used` is the candidate whose picture the sheet got, nil
/// when none worked; `failures` holds the ones that did not, in the order they were tried.
public struct ClassicHDChoice: Equatable, Sendable {
    public let sheet: ClassicSheet
    public let used: ClassicHDCandidate?
    public let failures: [ClassicHDFailure]

    public init(sheet: ClassicSheet, used: ClassicHDCandidate?, failures: [ClassicHDFailure]) {
        self.sheet = sheet
        self.used = used
        self.failures = failures
    }
}

// MARK: - Preparation (A6)

extension ClassicSkin {
    /// The bytes the pictures at one density hold: Σ over `hdSheets` of 4 × width × height.
    static func hdSheetsBytes(_ hdSheets: [ClassicSheet: ClassicBitmap]) -> Int {
        var total = 0
        for bitmap in hdSheets.values {
            guard let area = hdProduct(bitmap.width, bitmap.height),
                  let bytes = hdProduct(area, 4),
                  let sum = hdSum(total, bytes)
            else { continue }
            total = sum
        }
        return total
    }

    /// One preparation (A6): the pictures every sheet with candidates can use at `density`, and the
    /// skin to draw with them.
    ///
    /// The app calls this on the density-1 skin it keeps — never on a prepared one — and starts from
    /// the result of `withStandIns()`. A skin whose `density` is not 1 comes back unchanged with no
    /// choices, as does a composed density of 1. The density's budget is checked again here with
    /// `density.playlistArea`, so a caller cannot get past it: when it lowers `c` to 1 the skin
    /// itself comes back.
    ///
    /// Otherwise, one sheet at a time and every intermediate released before the next: each
    /// candidate in the choice order is weighed against the work budget of part 4 before it is
    /// decoded, then decoded with what is left, resampled to `c` cropped to the intersection of the
    /// candidate's logical rectangle with the sheet, and put source-over the expanded BMP at the
    /// top-left. The first that works is the sheet's picture; a failure is kept with its reason and
    /// the next candidate is tried. `CancellationError` is never a failure: it leaves the
    /// preparation at once. When no sheet got a picture the result is this skin at density 1, with
    /// the choices and their failures, so the app does not try again for this generation.
    public func prepared(density: ClassicHDDensity,
                         isCancelled: () -> Bool = { false }) throws -> ClassicHDPreparation {
        // A prepared skin holds no other skin: it is returned as it is.
        guard self.density == 1 else {
            return ClassicHDPreparation(skin: self, density: density, choices: [],
                                        preparedBytes: ClassicSkin.hdSheetsBytes(hdSheets))
        }
        // 1 … 8 whatever the density says: the layers, the outlines and the budget all assume it.
        var c = min(max(density.composed, 1), 8)
        guard c > 1 else {
            return ClassicHDPreparation(skin: self, density: density, choices: [],
                                        preparedBytes: ClassicSkin.hdSheetsBytes(hdSheets))
        }

        // The budget again, with the playlist's area this density carries: the pictures and the
        // presentation must still fit in 192 MiB. A caller cannot get past it.
        if let pictures = hd {
            c = ClassicHDDensity.withinBudget(c, sheets: sheets, candidates: pictures.candidates,
                                              playlistArea: max(density.playlistArea, 0)).composed
        }
        guard c > 1 else {
            return ClassicHDPreparation(skin: self, density: density, choices: [],
                                        preparedBytes: ClassicSkin.hdSheetsBytes(hdSheets))
        }

        var prepared = [ClassicSheet: ClassicBitmap]()
        var choices = [ClassicHDChoice]()
        var worked = false
        let square = c * c

        for sheet in ClassicSheet.allCases {
            if isCancelled() { throw CancellationError() }
            guard let candidates = hd?.candidates[sheet], !candidates.isEmpty,
                  let base = sheets[sheet] else { continue }

            var used: ClassicHDCandidate?
            var failures = [ClassicHDFailure]()
            for candidate in ClassicSkin.choiceOrder(candidates, composed: c) {
                if isCancelled() { throw CancellationError() }

                // Part 4: the expanded base (the whole sheet) and the resampled part (the
                // intersection of the candidate's logical rectangle with the sheet) are reserved
                // first; what is left is the decoder's budget.
                let intersectionWidth = min(candidate.logicalWidth, base.width)
                let intersectionHeight = min(candidate.logicalHeight, base.height)
                guard intersectionWidth > 0, intersectionHeight > 0,
                      let baseArea = hdProduct(base.width, base.height),
                      let area = hdProduct(baseArea, square),
                      let cutArea = hdProduct(intersectionWidth, intersectionHeight),
                      let area2 = hdProduct(cutArea, square),
                      let both = hdSum(area, area2),
                      let work = hdProduct(both, 4),
                      work <= ClassicHDDensity.workBudget
                else {
                    // Too large to prepare: skipped before anything is read.
                    failures.append(ClassicHDFailure(path: candidate.path, density: candidate.density,
                                                     detail: "too large to prepare",
                                                     shownDetail: L("too large to prepare")))
                    continue
                }

                // The minimal cost of decoding, from the IHDR alone: the inflated size plus one,
                // the decoded size and one row. Over the budget left, the candidate is skipped
                // before reading further.
                let left = ClassicHDDensity.workBudget - work
                let info = candidate.info
                let stride = info.height > 0 ? info.inflatedBytes / info.height - 1 : 0
                let minimal = hdSum(info.inflatedBytes, 1).flatMap { hdSum($0, info.decodedBytes) }
                    .flatMap { hdSum($0, stride) }
                guard let minimal, minimal <= left else {
                    failures.append(ClassicHDFailure(path: candidate.path, density: candidate.density,
                                                     detail: "too large to prepare",
                                                     shownDetail: L("too large to prepare")))
                    continue
                }

                // Decode, then resample the intersection only, then put it over the expanded BMP.
                do {
                    let decoded = try ClassicPNG.decode(candidate.png, workBudget: left,
                                                        isCancelled: isCancelled)
                    guard decoded.width == candidate.logicalWidth * candidate.density,
                          decoded.height == candidate.logicalHeight * candidate.density
                    else {
                        let width = candidate.logicalWidth * candidate.density
                        let height = candidate.logicalHeight * candidate.density
                        failures.append(ClassicHDFailure(
                            path: candidate.path, density: candidate.density,
                            detail: "\(decoded.width) \u{00D7} \(decoded.height) pixels instead of "
                                + "\(width) \u{00D7} \(height)",
                            shownDetail: L("%1$@ × %2$@ pixels instead of %3$@ × %4$@",
                                           "\(decoded.width)", "\(decoded.height)",
                                           "\(width)", "\(height)")))
                        continue
                    }
                    let crop = ClassicRect(x: 0, y: 0, width: intersectionWidth,
                                            height: intersectionHeight)
                    let picture = try ClassicHD.resample(decoded, from: candidate.density, to: c,
                                                         crop: crop, isCancelled: isCancelled)
                    let sheetPicture = try ClassicSkin.composited(base: base, picture: picture,
                                                                  at: c, standalone: candidate.standalone,
                                                                  isCancelled: isCancelled)
                    prepared[sheet] = sheetPicture
                    used = candidate
                    worked = true
                    break
                } catch let error as CancellationError {
                    // Never a failure: it leaves the preparation at once.
                    throw error
                } catch {
                    failures.append(ClassicHDFailure(path: candidate.path,
                                                     density: candidate.density,
                                                     detail: "\(error)",
                                                     shownDetail: ClassicSkin.shownReason(error)))
                }
            }
            choices.append(ClassicHDChoice(sheet: sheet, used: used, failures: failures))
        }

        guard worked else {
            // No sheet got a picture: the skin itself at density 1, with the choices and their
            // failures, so the app does not try again for this generation and density.
            return ClassicHDPreparation(skin: self, density: density, choices: choices,
                                        preparedBytes: 0)
        }
        let skin = ClassicSkin(sheets: sheets, playlist: playlist, visualizer: visualizer,
                               regions: regions, report: report, hd: hd, density: c,
                               hdSheets: prepared, frames: frames, cursors: cursors)
        return ClassicHDPreparation(skin: skin, density: density, choices: choices,
                                    preparedBytes: ClassicSkin.hdSheetsBytes(prepared))
    }

    /// The sheet's HD picture: `base` expanded to `c`, with `picture` — the resampled intersection,
    /// `c` pixels per skin pixel — put source-over it at the top-left, and only inside the
    /// intersection. Straight alpha: αo = αs + αd(1 − αs), colour = (cs·αs + cd·αd(1 − αs)) / αo,
    /// 0 when αo = 0, 8-bit integers, half-up rounding. Where the BMP is opaque the result is
    /// opaque; a BMP that carries alpha keeps its transparency under transparent HD pixels.
    /// `isCancelled` is asked every 64 output rows.
    static func composited(base: ClassicBitmap, picture: ClassicBitmap, at c: Int, standalone: Bool = false,
                           isCancelled: () -> Bool = { false }) throws -> ClassicBitmap {
        if standalone, picture.width == base.width * c, picture.height == base.height * c { return picture }
        // The BMP expanded (its bitmap released at once, so the pixels are written in place), then
        // the picture put over it inside the resampled intersection only.
        var pixels = try ClassicHD.expand(base, by: c, isCancelled: isCancelled).pixels
        let width = base.width * c
        let height = base.height * c
        // The picture reaches the sheet's top-left and no further: the resampled intersection.
        let reachWidth = min(picture.width, width)
        let reachHeight = min(picture.height, height)
        try picture.pixels.withUnsafeBufferPointer { from in
            try pixels.withUnsafeMutableBufferPointer { to in
                for ty in 0 ..< reachHeight {
                    if ty % 64 == 0, isCancelled() { throw CancellationError() }
                    var source = ty * picture.width * 4
                    var at = ty * width * 4
                    for _ in 0 ..< reachWidth {
                        // Straight alpha over a common denominator of 255 × 255: with
                        // N = 255·αs + αd·(255 − αs), αo is N / 255 as a byte, half up, and the
                        // colour is (cs·αs·255 + cd·αd·(255 − αs)) / N, half up, and 0 when αo is
                        // 0. A fully transparent HD pixel leaves the BMP's own colour where the BMP
                        // has alpha, so a BMP that carries alpha keeps its transparency and an
                        // opaque BMP stays opaque.
                        let sourceAlpha = Int(from[source + 3])
                        if standalone {
                            // A short MacAmp sheet can have a stand-in beyond its bounds.
                            to[at] = from[source]
                            to[at + 1] = from[source + 1]
                            to[at + 2] = from[source + 2]
                            to[at + 3] = from[source + 3]
                        } else if sourceAlpha == 0 {
                            if to[at + 3] == 0 {
                                to[at] = 0
                                to[at + 1] = 0
                                to[at + 2] = 0
                            }
                        } else if sourceAlpha == 255 {
                            to[at] = from[source]
                            to[at + 1] = from[source + 1]
                            to[at + 2] = from[source + 2]
                            to[at + 3] = 255
                        } else if sourceAlpha > 0 {
                            let alpha = Int(to[at + 3])
                            let weight = alpha * (255 - sourceAlpha)
                            let numerator = 255 * sourceAlpha + weight
                            let half = numerator / 2
                            to[at] = UInt8((Int(from[source]) * sourceAlpha * 255 + Int(to[at]) * weight + half) / numerator)
                            to[at + 1] = UInt8((Int(from[source + 1]) * sourceAlpha * 255 + Int(to[at + 1]) * weight + half) / numerator)
                            to[at + 2] = UInt8((Int(from[source + 2]) * sourceAlpha * 255 + Int(to[at + 2]) * weight + half) / numerator)
                            to[at + 3] = UInt8((numerator + 127) / 255)
                        }
                        source += 4
                        at += 4
                    }
                }
            }
        }
        return ClassicBitmap(width: width, height: height, pixels: pixels)
    }
}

/// The result of one preparation: the skin to draw, the density that was asked for, one choice per
/// sheet with candidates, and the bytes the prepared pictures hold.
public struct ClassicHDPreparation: Sendable {
    /// The skin at `density.composed`, or at density 1 when no sheet got a picture.
    public let skin: ClassicSkin
    /// What was asked: the density `prepared` was called with, even when its budget lowered it.
    public let density: ClassicHDDensity
    /// One per sheet with candidates, in `ClassicSheet.allCases` order.
    public let choices: [ClassicHDChoice]
    /// Σ over `hdSheets` of the pixel bytes.
    public let preparedBytes: Int

    public init(skin: ClassicSkin, density: ClassicHDDensity, choices: [ClassicHDChoice],
                preparedBytes: Int) {
        self.skin = skin
        self.density = density
        self.choices = choices
        self.preparedBytes = preparedBytes
    }
}