import AppKit
import Foundation
import TuneMenderCore

// MARK: - The counters of the HD drawing (B4)

/// What `classic.perf` measures (tasks/084 B4): one of these per Classic view, owned by the view,
/// started and read by the controller. Nothing is counted and no clock is read outside a
/// measurement: the counters cost nothing and keep nothing while the app runs normally. Every
/// counter counts since `start`; the durations keep their samples until the next `start`, for the
/// p50, the p95 and the max.
@MainActor
final class ClassicHDStats {
    /// The counters a renderer keeps itself: bytes copied out of its buffer and its buffer
    /// allocations.
    struct RendererCounters: Equatable {
        var rowsBytes = 0
        var bufferAllocations = 0

        init() {}
        init(_ renderer: ClassicHDRenderer) {
            rowsBytes = renderer.rowsBytes
            bufferAllocations = renderer.bufferAllocations
        }
        static func + (a: Self, b: Self) -> Self {
            var sum = a
            sum.rowsBytes += b.rowsBytes
            sum.bufferAllocations += b.bufferAllocations
            return sum
        }
        static func - (a: Self, b: Self) -> Self {
            var difference = a
            difference.rowsBytes -= b.rowsBytes
            difference.bufferAllocations -= b.bufferAllocations
            return difference
        }
    }

    /// Whether a measurement runs.
    private(set) var measuring = false
    /// Calls of the view's `refresh()`.
    private(set) var refreshes = 0
    /// Changes of the Core state: states composed again because they differed from the last.
    private(set) var stateChanges = 0
    /// Drawings recorded by the composers: one per state change, one per frame for the reader's
    /// shade (its small visualiser is part of its drawing), and the playlist's menu picture when
    /// it is composed at a density above 1.
    private(set) var drawings = 0
    /// Renders that left the picture alone (`changed == false` with no overlay change), the
    /// partial renders and the whole renders.
    private(set) var unchangedRenders = 0
    private(set) var partialRenders = 0
    private(set) var fullRenders = 0
    /// One count per `fullReason` of the renderer: "first render", "new identity", "new size",
    /// "new density", and any reason the renderer may add.
    private(set) var fullReasons: [String: Int] = [:]
    /// Pixels replayed, at the density c: the whole picture when the replay was whole, else the
    /// dirty rectangles' areas times c squared. The renderer does not count them; the surface computes
    /// them from what the render returned.
    private(set) var pixelsReplayed = 0
    /// The whole window's pixels at the density c, summed over the renders that changed it (whole
    /// or partial): the share of the window replayed is `pixelsReplayed / renderedArea`.
    private(set) var renderedArea = 0
    /// Tiles renewed; whole pictures renewed (the whole-image mode of `classic.tiles:0` and the
    /// playlist's menu); visualiser patches renewed. A visualiser that moves alone renews patches,
    /// never tiles.
    private(set) var tilesRenewed = 0
    private(set) var picturesRenewed = 0
    private(set) var patchesRenewed = 0
    /// Bytes handed to the layer contents and to the tiles (the density-1 pictures included, as
    /// the reference), and to the visualiser patch: the per-second rates of B4 are computed from
    /// these by the reader.
    private(set) var bytesToLayers = 0
    private(set) var bytesToPatch = 0
    /// The renderers' own counters (bytes copied out of their buffers by `rows`, buffer
    /// allocations) are read by difference: those of the renderers replaced since `start`, plus
    /// those of the renderers alive now, minus those of the renderers alive at `start`. After the
    /// first render of a size and density, the allocations stay.
    private var absorbed = RendererCounters()
    private var liveAtStart = RendererCounters()

    /// The durations of the `refresh()` calls, in milliseconds.
    private var durations: [Double] = []

    /// A measurement starts: every counter and duration goes back to zero, and the counters of the
    /// renderers alive now (`live`) are noted, to be taken off at the end.
    func start(live: RendererCounters) {
        reset()
        liveAtStart = live
        measuring = true
    }

    /// What the renderers did during the last measurement, fixed when it stopped.
    private(set) var renderers = RendererCounters()

    /// The measurement ends: given the counters of the renderers alive now, read in the same run
    /// of the main actor, what the renderers did since `start` is fixed in `renderers` and
    /// returned; every counter stays as it is, to be read.
    @discardableResult
    func stop(live: RendererCounters) -> RendererCounters {
        if measuring { renderers = absorbed + live - liveAtStart }
        measuring = false
        return renderers
    }

    /// A renderer is being replaced (`reset` of the surface, the menu's): what it counted is kept
    /// while a measurement runs.
    func absorb(_ renderer: ClassicHDRenderer) {
        guard measuring else { return }
        absorbed = absorbed + RendererCounters(renderer)
    }

    /// A refresh begins: the time it began while a measurement runs, else nil and no clock read.
    func refreshBegan() -> CFTimeInterval? {
        guard measuring else { return nil }
        refreshes += 1
        return CACurrentMediaTime()
    }
    func refreshEnded(_ began: CFTimeInterval?) {
        guard let began, measuring else { return }
        durations.append((CACurrentMediaTime() - began) * 1000)
    }
    func countedStateChange() { if measuring { stateChanges += 1 } }
    /// The wake-ups of the view's clocks (the main window's ticker, blink and visualiser clock).
    private(set) var wakeUps = 0
    func countedWake() { if measuring { wakeUps += 1 } }
    func countedDrawing() { if measuring { drawings += 1 } }
    func countedUnchanged() { if measuring { unchangedRenders += 1 } }
    func countedPartial() { if measuring { partialRenders += 1 } }

    /// Counts one render of a drawing of `width` by `height` skin pixels at the density c: whole,
    /// partial (the dirty rectangles' areas times c squared) or unchanged. Shared by the surfaces and by
    /// the playlist's menu renderer.
    func countedRender(_ rendered: ClassicHDRenderer.Update, width: Int, height: Int, c: Int) {
        guard measuring else { return }
        if rendered.full || rendered.changed { renderedArea += width * c * height * c }
        if rendered.full {
            countedFull(rendered.fullReason)
            countedPixels(width * c * height * c)
        } else if rendered.changed {
            countedPartial()
            countedPixels(rendered.dirty.reduce(0) { total, rect in
                total + rect.width * rect.height * c * c
            })
        } else {
            countedUnchanged()
        }
    }
    func countedFull(_ reason: String?) {
        guard measuring else { return }
        fullRenders += 1
        fullReasons[reason ?? "unexplained", default: 0] += 1
    }
    func countedPixels(_ pixels: Int) { if measuring { pixelsReplayed += pixels } }
    func countedTiles(_ tiles: Int) { if measuring { tilesRenewed += tiles } }
    func countedPictures(_ pictures: Int) { if measuring { picturesRenewed += pictures } }
    func countedPatches(_ patches: Int) { if measuring { patchesRenewed += patches } }
    func countedBytesToLayers(_ bytes: Int) { if measuring { bytesToLayers += bytes } }
    func countedBytesToPatch(_ bytes: Int) { if measuring { bytesToPatch += bytes } }

    /// Everything goes: the counters and the durations.
    private func reset() {
        refreshes = 0
        stateChanges = 0
        drawings = 0
        unchangedRenders = 0
        partialRenders = 0
        fullRenders = 0
        fullReasons = [:]
        pixelsReplayed = 0
        renderedArea = 0
        tilesRenewed = 0
        picturesRenewed = 0
        patchesRenewed = 0
        wakeUps = 0
        bytesToLayers = 0
        bytesToPatch = 0
        absorbed = RendererCounters()
        liveAtStart = RendererCounters()
        renderers = RendererCounters()
        durations = []
    }

    // MARK: The durations

    var durationCount: Int { durations.count }

    /// The longest refresh, in milliseconds.
    func slowest() -> Double { durations.max() ?? 0 }

    /// The percentile of the refresh durations, in milliseconds: the value at
    /// `floor(fraction times count)`, clamped to the samples. With no sample, 0.
    func percentile(_ fraction: Double) -> Double {
        guard !durations.isEmpty else { return 0 }
        let sorted = durations.sorted()
        let index = min(sorted.count - 1,
                        max(0, Int((fraction * Double(sorted.count)).rounded(.down))))
        return sorted[index]
    }
}

// MARK: - The HD surface of one window

/// The HD picture of one Classic window, shown in the view's layer (tasks/084 B2): the view owns
/// one of these, the surface owns the renderer, the tiles of 32-by-32 skin pixels (the edge tiles
/// smaller), and the overlay state. The view feeds it the recorded drawing of the state; at
/// density 1 the view keeps its own picture path and never calls this.
///
/// The tiles go under the view's other sublayers, so the title layer and the playlist's rows stay
/// above them. Each renewal takes a fresh `Data`, handed straight to Core Graphics: a tile's
/// storage is never written again. `classic.tiles:0` (B4) shows the whole picture in one layer
/// instead; the surface reads `FlyingPlayerController.classicTiles` for that.
@MainActor
final class ClassicHDSurface {
    /// The side of a tile, in skin pixels.
    static let tileSide = 32

    private unowned let view: NSView
    private unowned let controller: FlyingPlayerController
    private let stats: ClassicHDStats

    /// The renderer of this picture. `reset()` replaces it, so the buffer allocations a size
    /// change caused are never charged twice. The visualiser patch reads it through the surface,
    /// so it never holds a replaced renderer.
    var renderer = ClassicHDRenderer()
    /// The tiles, keyed by their place in the grid: `row * columns + column`.
    private var tiles: [Int: CALayer] = [:]
    private var columns = 0
    private var rowsCount = 0
    /// The whole-image layer of `classic.tiles:0` (B4), and the size its picture was made at.
    private var wholeLayer: CALayer?
    private var wholeSize = (width: 0, height: 0)
    /// The overlays drawn in place over the pictures: the shape's mask and the focus outline,
    /// with the density and the size they were last drawn at, to know when every tile has to be
    /// rebuilt.
    private var mask: [Bool]?
    private var maskSize = (width: 0, height: 0)
    private var focus: ClassicRect?
    private var density = 1
    private var size = (width: 0, height: 0)
    /// Set by `reset()`: the next update rebuilds every tile, whatever the renderer says.
    private var forceAll = false
    /// The mode of the last update: the whole image (`classic.tiles:0`) or tiles; nil before the
    /// first. A change rebuilds the whole picture in the new mode, whatever the renderer says.
    private var shownWhole: Bool?

    init(view: NSView, controller: FlyingPlayerController, stats: ClassicHDStats) {
        self.view = view
        self.controller = controller
        self.stats = stats
    }

    /// Renders `drawing` with `skin` at the identity `identity` (the generation times 16 + the
    /// density), and renews what changed. The tiles to renew are those touching a dirty
    /// rectangle (all of them when the replay was whole), plus those touching the old and the
    /// new focus rectangle when the focus changed, and all of them when the mask, the density or
    /// the size changed. When nothing changed and no overlay moved, no tile is touched.
    ///
    /// What the render did is returned, so the view can tell whether a dirty rectangle touched
    /// the visualiser's rectangle (its patch is redone then, even without new audio data).
    @discardableResult
    func update(drawing: ClassicDrawing, skin: ClassicSkin, identity: Int, scale: CGFloat,
                mask: [Bool]?, focus: ClassicRect?) -> ClassicHDRenderer.Update {
        guard view.layer != nil else { return emptyUpdate() }
        let c = skin.density
        let rendered = renderer.render(drawing, skin: skin, identity: identity)
        count(rendered, drawing: drawing, c: c)

        let focusChanged = focus != self.focus
        let maskChanged = mask != self.mask
            || (mask != nil && maskSize != (drawing.width, drawing.height))
        let sizeChanged = size.width != drawing.width || size.height != drawing.height
        // `classic.tiles:0` (B4) shows the whole picture in one layer; tiles are the default.
        let whole = !controller.classicTiles
        // All the tiles go when the replay was whole, when the skin was reset, when the mode
        // changed (the other mode's layers are gone), or when the mask, the density or the size
        // changed; a focus change alone rebuilds only the tiles touching the two focus
        // rectangles.
        let allTiles = rendered.full || forceAll || maskChanged || density != c || sizeChanged
            || shownWhole != whole
        shownWhole = whole

        let oldFocus = self.focus
        if mask != nil { maskSize = (drawing.width, drawing.height) }
        self.mask = mask
        self.focus = focus
        density = c
        size = (drawing.width, drawing.height)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The tiles outside the new grid go with the rest of the changes, inside the transaction.
        if sizeChanged {
            removeTilesOutside(width: drawing.width, height: drawing.height)
        }
        if whole {
            renewWhole(rendered: rendered, drawing: drawing, c: c, scale: scale,
                       mask: mask, focus: focus, allTiles: allTiles,
                       focusChanged: focusChanged)
        } else {
            // Back to tiles: the whole-image layer goes, if the mode had been switched.
            if wholeLayer != nil { removeWhole() }
            renewTiles(rendered: rendered, drawing: drawing, c: c, scale: scale,
                       mask: mask, focus: focus, oldFocus: oldFocus, allTiles: allTiles,
                       focusChanged: focusChanged)
        }
        CATransaction.commit()
        forceAll = false
        return rendered
    }

    /// The skin changed (B2): the renderer is reset, its counters folded into the stats, every
    /// tile goes, and the next update rebuilds them all.
    func reset() {
        stats.absorb(renderer)
        renderer = ClassicHDRenderer()
        removeAll()
    }

    /// Everything goes, back to the 1x picture of the view (HD to 1x): the tiles, the
    /// whole-image layer and the overlay state.
    func removeAll() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        removeTiles()
        wholeLayer?.removeFromSuperlayer()
        wholeLayer = nil
        CATransaction.commit()
        wholeSize = (width: 0, height: 0)
        mask = nil
        maskSize = (width: 0, height: 0)
        focus = nil
        density = 1
        size = (width: 0, height: 0)
        columns = 0
        rowsCount = 0
        forceAll = true
        shownWhole = nil
    }

    private func emptyUpdate() -> ClassicHDRenderer.Update {
        ClassicHDRenderer.Update(full: false, dirty: [], changed: false, fullReason: nil)
    }

    // MARK: The counters of one render

    private func count(_ rendered: ClassicHDRenderer.Update, drawing: ClassicDrawing, c: Int) {
        stats.countedRender(rendered, width: drawing.width, height: drawing.height, c: c)
    }

    // MARK: The tiles

    /// Renews the tiles that changed, inside the caller's transaction: those touching a dirty
    /// rectangle, those touching the old or the new focus rectangle when the focus changed, and
    /// all of them when `allTiles` says so. Nothing is touched when nothing changed.
    private func renewTiles(rendered: ClassicHDRenderer.Update, drawing: ClassicDrawing, c: Int,
                            scale: CGFloat, mask: [Bool]?, focus: ClassicRect?,
                            oldFocus: ClassicRect?, allTiles: Bool, focusChanged: Bool) {
        let wantColumns = (drawing.width + Self.tileSide - 1) / Self.tileSide
        let wantRows = (drawing.height + Self.tileSide - 1) / Self.tileSide
        if wantColumns != columns || wantRows != rowsCount {
            // The keys carry the grid they were made on: the tiles that stay are re-keyed on
            // the new grid (the ones outside it are already gone).
            if !tiles.isEmpty {
                var rekeyed: [Int: CALayer] = [:]
                let oldColumns = max(1, columns)
                for (key, tile) in tiles {
                    let oldRow = key / oldColumns
                    let oldColumn = key % oldColumns
                    rekeyed[oldRow * max(1, wantColumns) + oldColumn] = tile
                }
                tiles = rekeyed
            }
            columns = wantColumns
            rowsCount = wantRows
        }
        guard allTiles || rendered.changed || focusChanged else { return }
        var renewed = 0
        for row in 0 ..< rowsCount {
            for column in 0 ..< columns {
                let tileRect = tileGrid(column: column, row: row, width: drawing.width,
                                        height: drawing.height)
                let needs = allTiles
                    || (rendered.changed
                        && rendered.dirty.contains(where: { touches($0, tileRect) }))
                    || (focusChanged
                        && (focusTouches(oldFocus, tileRect) || focusTouches(focus, tileRect)))
                guard needs else { continue }
                renew(tile: tile(at: column, row: row), rect: tileRect, c: c, scale: scale,
                      mask: mask, focus: focus)
                renewed += 1
            }
        }
        stats.countedTiles(renewed)
    }

    /// The tile's rectangle in skin pixels: the edge tiles are smaller.
    private func tileGrid(column: Int, row: Int, width: Int, height: Int) -> ClassicRect {
        let side = Self.tileSide
        let x = column * side
        let y = row * side
        return ClassicRect(x: x, y: y, width: min(side, width - x), height: min(side, height - y))
    }

    /// Whether two rectangles in skin pixels share a pixel.
    private func touches(_ a: ClassicRect, _ b: ClassicRect) -> Bool {
        a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height
    }

    /// Whether a focus rectangle touches a tile: the outline is drawn inside its rectangle.
    private func focusTouches(_ rect: ClassicRect?, _ tile: ClassicRect) -> Bool {
        guard let rect else { return false }
        return touches(rect, tile)
    }

    /// The tile's layer, made when it is first needed: under the view's other sublayers, so the
    /// title and the rows stay above it, with the filters of B2.
    private func tile(at column: Int, row: Int) -> CALayer {
        let key = row * max(1, columns) + column
        if let tile = tiles[key] { return tile }
        let tile = CALayer()
        tile.magnificationFilter = .nearest
        tile.minificationFilter = .linear
        tile.contentsScale = 1
        view.layer?.insertSublayer(tile, at: 0)
        tiles[key] = tile
        return tile
    }

    /// Rebuilds one tile whole: fresh rows from the renderer, the mask and the focus in place
    /// over them, and a fresh picture from that `Data`, never written again.
    private func renew(tile: CALayer, rect: ClassicRect, c: Int, scale: CGFloat,
                       mask: [Bool]?, focus: ClassicRect?) {
        guard let size = renderer.rowsSize(rect) else { return }
        let width = size.width, height = size.height
        var data = Data(count: 4 * width * height)
        let wrote = data.withUnsafeMutableBytes { bytes -> Bool in
            guard renderer.rows(rect, into: bytes) != nil else { return false }
            if let mask {
                ClassicShape.apply(mask, maskWidth: maskSize.width, maskHeight: maskSize.height,
                                   to: bytes, width: width, height: height, density: c,
                                   origin: (rect.x, rect.y))
            }
            if let focus {
                ClassicFocus.outline(bytes, width: width, height: height, focus, density: c,
                                     origin: (rect.x, rect.y))
            }
            return true
        }
        guard wrote else { return }
        stats.countedBytesToLayers(4 * width * height)
        tile.frame = NSRect(x: CGFloat(rect.x) * scale, y: CGFloat(rect.y) * scale,
                            width: CGFloat(width) / CGFloat(c) * scale,
                            height: CGFloat(height) / CGFloat(c) * scale)
        tile.contents = ClassicHDSurface.picture(data, width: width, height: height)
        tile.isHidden = false
    }

    /// The tiles outside the new grid go, when the size changed. The keys use the grid as it
    /// was, which is still the one stored.
    private func removeTilesOutside(width: Int, height: Int) {
        let wantColumns = (width + Self.tileSide - 1) / Self.tileSide
        let wantRows = (height + Self.tileSide - 1) / Self.tileSide
        var doomed: [Int] = []
        for (key, tile) in tiles {
            let row = key / max(1, columns)
            let column = key % max(1, columns)
            if row >= wantRows || column >= wantColumns {
                doomed.append(key)
                tile.removeFromSuperlayer()
            }
        }
        for key in doomed { tiles.removeValue(forKey: key) }
    }

    private func removeTiles() {
        for tile in tiles.values { tile.removeFromSuperlayer() }
        tiles = [:]
        columns = 0
        rowsCount = 0
    }

    // MARK: The whole image (classic.tiles:0)

    /// The whole picture in one layer, renewed at every change (B4).
    private func renewWhole(rendered: ClassicHDRenderer.Update, drawing: ClassicDrawing, c: Int,
                            scale: CGFloat, mask: [Bool]?, focus: ClassicRect?,
                            allTiles: Bool, focusChanged: Bool) {
        // The tiles go when the mode is the whole image, and the whole layer goes when it is
        // back to tiles (the next update's tile path takes over).
        if !tiles.isEmpty { removeTiles() }
        let changed = rendered.full || rendered.changed || allTiles || focusChanged || forceAll
            || wholeSize != (drawing.width, drawing.height)
        guard changed else { return }
        let rect = ClassicRect(x: 0, y: 0, width: drawing.width, height: drawing.height)
        guard let size = renderer.rowsSize(rect) else { return }
        let width = size.width, height = size.height
        var data = Data(count: 4 * width * height)
        let wrote = data.withUnsafeMutableBytes { bytes -> Bool in
            guard renderer.rows(rect, into: bytes) != nil else { return false }
            if let mask {
                ClassicShape.apply(mask, maskWidth: maskSize.width, maskHeight: maskSize.height,
                                   to: bytes, width: width, height: height, density: c,
                                   origin: (0, 0))
            }
            if let focus {
                ClassicFocus.outline(bytes, width: width, height: height, focus, density: c,
                                     origin: (0, 0))
            }
            return true
        }
        guard wrote else { return }
        let made = wholeLayer ?? {
            let made = CALayer()
            made.magnificationFilter = .nearest
            made.minificationFilter = .linear
            made.contentsScale = 1
            view.layer?.insertSublayer(made, at: 0)
            wholeLayer = made
            return made
        }()
        stats.countedBytesToLayers(4 * width * height)
        made.frame = NSRect(x: 0, y: 0, width: CGFloat(width) / CGFloat(c) * scale,
                            height: CGFloat(height) / CGFloat(c) * scale)
        made.contents = ClassicHDSurface.picture(data, width: width, height: height)
        made.isHidden = false
        wholeSize = (drawing.width, drawing.height)
        stats.countedPictures(1)
    }

    /// Inserts `layer` just above the tiles the surface owns and below everything else already
    /// in the view's layer: where the visualiser patch of the main window goes (B2: above the
    /// tiles, under the title layer). Tiles made later go in below it, at the bottom.
    func insertAboveTiles(_ layer: CALayer) {
        guard let host = view.layer else { return }
        host.insertSublayer(layer, at: UInt32(tiles.count + (wholeLayer != nil ? 1 : 0)))
    }

    /// The whole-image layer goes when the mode is back to tiles.
    func removeWhole() {
        wholeLayer?.removeFromSuperlayer()
        wholeLayer = nil
        wholeSize = (width: 0, height: 0)
    }

    // MARK: The pictures

    /// The `Data` of rows as a picture in straight alpha, as B2 asks above density 1: the alpha
    /// of the pixels is their own, not premultiplied.
    static func picture(_ data: Data, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, data.count == 4 * width * height,
              let provider = CGDataProvider(data: data as CFData) else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue).union(.byteOrder32Big)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: 4 * width, space: space, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }
}

// MARK: - The visualiser patch of the main window

/// The visualiser of the main window at a density above 1 (tasks/084 B2): its own sublayer over
/// its 76-by-16 rectangle at (24, 43), above the tiles and under the title layer, rebuilt from
/// the renderer's rows of that rectangle with the visualiser picture placed over them and the
/// mask and the focus in place. The shade form needs none of this: its small visualiser goes
/// through the recorded drawing itself.
@MainActor
final class ClassicHDVisualiserPatch {
    /// The rectangle the patch covers, in skin pixels.
    static let rect = ClassicRect(x: ClassicVisualiser.origin.x, y: ClassicVisualiser.origin.y,
                                  width: ClassicVisualiser.size.width,
                                  height: ClassicVisualiser.size.height)

    private unowned let surface: ClassicHDSurface
    private let stats: ClassicHDStats
    private var layer: CALayer?
    /// What the patch was last built from, to skip a rebuild when nothing moved.
    private var lastPicture: ClassicBitmap?
    private var lastMask: [Bool]?
    private var lastFocus: ClassicRect?

    init(surface: ClassicHDSurface, stats: ClassicHDStats) {
        self.surface = surface
        self.stats = stats
    }

    /// Whether a dirty rectangle of the last render touched the patch's rectangle: the patch is
    /// redone then, even without new audio data.
    static func backgroundMoved(_ dirty: [ClassicRect]) -> Bool {
        dirty.contains { rect in
            rect.x < Self.rect.x + Self.rect.width
                && Self.rect.x < rect.x + rect.width
                && rect.y < Self.rect.y + Self.rect.height
                && Self.rect.y < rect.y + rect.height
        }
    }

    /// Rebuilds the patch: fresh rows of its rectangle, the visualiser picture placed over them
    /// at (0, 0) of the rectangle, the mask and the focus in place with the rectangle's origin,
    /// over the window's mask dimensions. A nil picture removes the patch, as when the
    /// visualiser is off.
    func update(picture: ClassicBitmap?, scale: CGFloat, c: Int, mask: [Bool]?,
                maskSize: (width: Int, height: Int), focus: ClassicRect?,
                backgroundMoved: Bool) {
        guard let picture else {
            remove()
            return
        }
        // A background that moved always rebuilds the patch, however often it moves; otherwise
        // only a new picture, mask or focus does.
        let same = !backgroundMoved && layer != nil && picture == lastPicture && mask == lastMask
            && focus == lastFocus
        guard !same else { return }
        guard let rows = surface.renderer.rowsSize(Self.rect) else { remove(); return }
        let width = rows.width, height = rows.height
        var data = Data(count: 4 * width * height)
        let wrote = data.withUnsafeMutableBytes { bytes -> Bool in
            guard surface.renderer.rows(Self.rect, into: bytes) != nil else { return false }
            ClassicVisualiser.place(picture, on: bytes, width: width, height: height, x: 0, y: 0,
                                    density: c)
            if let mask {
                ClassicShape.apply(mask, maskWidth: maskSize.width, maskHeight: maskSize.height,
                                   to: bytes, width: width, height: height, density: c,
                                   origin: (Self.rect.x, Self.rect.y))
            }
            if let focus {
                ClassicFocus.outline(bytes, width: width, height: height, focus, density: c,
                                     origin: (Self.rect.x, Self.rect.y))
            }
            return true
        }
        guard wrote else { remove(); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let made = layer ?? {
            let made = CALayer()
            made.magnificationFilter = .nearest
            made.minificationFilter = .linear
            made.contentsScale = 1
            // Above the tiles, below everything else already in the layer: the title layer is
            // added after, and tiles made later go in below the patch (B2).
            surface.insertAboveTiles(made)
            layer = made
            return made
        }()
        stats.countedBytesToPatch(4 * width * height)
        stats.countedPatches(1)
        made.frame = NSRect(x: CGFloat(Self.rect.x) * scale, y: CGFloat(Self.rect.y) * scale,
                            width: CGFloat(width) / CGFloat(c) * scale,
                            height: CGFloat(height) / CGFloat(c) * scale)
        made.contents = ClassicHDSurface.picture(data, width: width, height: height)
        made.isHidden = false
        CATransaction.commit()
        lastPicture = picture
        lastMask = mask
        lastFocus = focus
    }

    /// The patch goes, as when the visualiser is off or the form changed.
    func remove() {
        if layer != nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.removeFromSuperlayer()
            CATransaction.commit()
        }
        layer = nil
        lastPicture = nil
        lastMask = nil
        lastFocus = nil
    }
}