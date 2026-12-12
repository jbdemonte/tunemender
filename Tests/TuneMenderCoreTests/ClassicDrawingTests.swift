import Foundation
import XCTest
@testable import TuneMenderCore

// Stage 4 of tasks/084 (A7, A8): the record a composer makes (`ClassicDrawing`) and the replay of
// that record at a density (`ClassicHDRenderer`), with the three overlays at a density.
//
// Every expected picture here is computed by the test itself, never read back from the code under
// test: the nearest expansion is written out pixel by pixel (`expanded`) and, where that would cost
// too much, taken from `ClassicHD.expand`; the focus outline, the mask and the visualiser patch are
// rebuilt by hand from the rules of A7; the incremental renders are compared with a whole render of
// a renderer that has never seen the drawing.
//
// The skins with HD pictures are built with the `ClassicSkin` initialiser `prepared` uses (A6): the
// test chooses the pictures and the density, so nothing is decoded and nothing is resampled. The
// helpers of `ClassicReferenceTests` are private to that file, so the ones needed here are recopied
// at the end of this file.
final class ClassicDrawingTests: XCTestCase {

    // MARK: - The record holds the composer's picture

    /// A8, first bullet: the bitmap of every `drawing` is `compose`'s (or `composeMenu`'s), for
    /// every composer, every state and every skin of the reference tests.
    func testTheDrawingHoldsTheSamePictureAsCompose() throws {
        for (skinName, skin) in try Self.referenceSkins() {
            for (stateName, state) in Self.mainStates() {
                let composed = ClassicMainWindow.compose(skin, state)
                let drawing = ClassicMainWindow.drawing(skin, state)
                XCTAssertEqual(drawing.width, composed.width, "\(skinName) main \(stateName)")
                XCTAssertEqual(drawing.height, composed.height, "\(skinName) main \(stateName)")
                Self.assertSameBitmaps(drawing.bitmap, composed, "\(skinName) main \(stateName)")
                XCTAssertFalse(drawing.ops.isEmpty, "\(skinName) main \(stateName) records nothing")
                Self.assertClearsTheWholeWindow(drawing, opaque: true,
                                               "\(skinName) main \(stateName)")
            }

            for (stateName, state) in Self.mainStates() {
                XCTAssertEqual(ClassicMainShade.drawing(skin, state).bitmap,
                               ClassicMainShade.compose(skin, state),
                               "\(skinName) shade \(stateName)")
            }
            let playing = Self.mainStates()[1].1
            for mode in [ClassicVisualiserMode.spectrum, .oscilloscope, .off] {
                let small = ClassicVisualiser.renderSmall(skin.visualizer, mode: mode,
                                                          bands: Self.bands(19),
                                                          samples: Self.samples(38))
                XCTAssertEqual(ClassicMainShade.drawing(skin, playing, small: small).bitmap,
                               ClassicMainShade.compose(skin, playing, small: small),
                               "\(skinName) shade+small \(mode.rawValue)")
                // The small visualiser is the one `picture` operation: it is not a sheet.
                XCTAssertTrue(ClassicMainShade.drawing(skin, playing, small: small).ops.contains { op in
                    if case .picture = op { return true }
                    return false
                }, "\(skinName) shade+small \(mode.rawValue) records no picture")
            }

            for (stateName, state) in Self.equaliserStates() {
                let composed = ClassicEqualiserWindow.compose(skin, state)
                let drawing = ClassicEqualiserWindow.drawing(skin, state)
                XCTAssertEqual(drawing.width, composed.width, "\(skinName) equaliser \(stateName)")
                XCTAssertEqual(drawing.height, composed.height, "\(skinName) equaliser \(stateName)")
                Self.assertSameBitmaps(drawing.bitmap, composed,
                                       "\(skinName) equaliser \(stateName)")
                // The curve of the graph is one `points` operation — but only in the full window:
                // the shaded form draws no graph at all.
                let hasPoints = drawing.ops.contains { op in
                    if case .points = op { return true }
                    return false
                }
                XCTAssertEqual(hasPoints, !state.shaded,
                               "\(skinName) equaliser \(stateName) has no curve it should have")
            }

            for (stateName, state) in Self.playlistStates() {
                let composed = ClassicPlaylistWindow.compose(skin, state)
                let drawing = ClassicPlaylistWindow.drawing(skin, state)
                XCTAssertEqual(drawing.width, composed.width, "\(skinName) playlist \(stateName)")
                XCTAssertEqual(drawing.height, composed.height, "\(skinName) playlist \(stateName)")
                Self.assertSameBitmaps(drawing.bitmap, composed,
                                       "\(skinName) playlist \(stateName)")
                Self.assertClearsTheWholeWindow(drawing, opaque: true,
                                               "\(skinName) playlist \(stateName)")
            }
        }
    }

    /// A8, first bullet, the menu: `menuDrawing`'s bitmap is `composeMenu`'s, and the menu starts
    /// transparent rather than opaque black.
    func testTheMenuDrawingHoldsTheSamePictureAsComposeMenu() throws {
        for (skinName, skin) in try Self.referenceSkins() {
            for menu in ClassicPlaylistMenu.allCases {
                let none = ClassicPlaylistWindow.menuDrawing(skin, menu, highlighted: nil)
                XCTAssertEqual(none.width, 25, "\(skinName) menu \(menu)")
                XCTAssertEqual(none.height, 18 * menu.items.count, "\(skinName) menu \(menu)")
                XCTAssertEqual(none.bitmap,
                               ClassicPlaylistWindow.composeMenu(skin, menu, highlighted: nil),
                               "\(skinName) menu \(menu) none")
                Self.assertClearsTheWholeWindow(none, opaque: false, "\(skinName) menu \(menu)")
                for item in menu.items {
                    XCTAssertEqual(
                        ClassicPlaylistWindow.menuDrawing(skin, menu, highlighted: item).bitmap,
                        ClassicPlaylistWindow.composeMenu(skin, menu, highlighted: item),
                        "\(skinName) menu \(menu) \(item.rawValue)")
                }
            }
        }
    }

    /// A8, second bullet: `compose` records nothing. A canvas that does not record keeps no list at
    /// all — `record` returns without appending, so the array is never allocated and its capacity
    /// stays 0, however many operations are asked for.
    func testComposeRecordsNothing() {
        var quiet = ClassicCanvas(width: 275, height: 116, opaque: true)
        var recording = ClassicCanvas(width: 275, height: 116, opaque: true, recording: true)
        XCTAssertTrue(quiet.ops.isEmpty)
        XCTAssertEqual(quiet.ops.capacity, 0)
        let sheet = ClassicStandIn.sheet(.main)
        let whole = ClassicRect(x: 0, y: 0, width: 275, height: 116)
        let picture = ClassicBitmap(width: 38, height: 5, pixels: [UInt8](repeating: 7, count: 4 * 38 * 5))
        for _ in 0 ..< 64 {
            quiet.blit(sheet, source: whole, destinationX: 0, destinationY: 0)
            quiet.writePixel(x: 12, y: 30, colour: ClassicRGBA(red: 200, green: 100, blue: 50,
                                                              alpha: 255))
            quiet.record(.fill(whole, .opaqueBlack))
            quiet.record(.copy(sheet: .main, source: whole, x: 0, y: 0))
            quiet.record(.picture(picture, x: 24, y: 43))
            quiet.record(.points(bounds: whole, [ClassicDrawPoint(x: 0, y: 0, colour: .opaqueBlack)]))

            recording.blit(sheet, source: whole, destinationX: 0, destinationY: 0)
            recording.writePixel(x: 12, y: 30, colour: ClassicRGBA(red: 200, green: 100, blue: 50,
                                                                   alpha: 255))
            recording.record(.fill(whole, .opaqueBlack))
            recording.record(.copy(sheet: .main, source: whole, x: 0, y: 0))
            recording.record(.picture(picture, x: 24, y: 43))
            recording.record(.points(bounds: whole, [ClassicDrawPoint(x: 0, y: 0, colour: .opaqueBlack)]))
        }
        XCTAssertTrue(quiet.ops.isEmpty, "a canvas that does not record keeps a list")
        XCTAssertEqual(quiet.ops.capacity, 0, "a canvas that does not record allocates a list")
        XCTAssertEqual(recording.ops.count, 256)
        XCTAssertEqual(recording.bitmap(), quiet.bitmap(), "recording changes the picture")

        // The composers agree: `compose` gives the picture, `drawing` the record of the same lines.
        let state = Self.mainStates()[1].1
        let builtIn = ClassicMainWindow.drawing(ClassicSkin.builtIn, state)
        Self.assertSameBitmaps(builtIn.bitmap, ClassicMainWindow.compose(ClassicSkin.builtIn, state),
                               "the built-in skin's window")
        XCTAssertFalse(builtIn.ops.isEmpty)
    }

    // MARK: - Replaying at a density

    /// A8, third bullet: replaying a drawing at 2 and 3 with a skin that carries no HD picture
    /// gives the nearest expansion of its 1× picture, byte for byte.
    func testReplayingWithoutHDPicturesEqualsTheExpansion() throws {
        for density in [2, 3] {
            let skin = Self.skin(ClassicSkin.builtIn, density: density)
            XCTAssertEqual(skin.density, density)
            XCTAssertTrue(skin.hdSheets.isEmpty)
            for (name, drawing) in Self.sampleDrawings(skin) {
                let renderer = ClassicHDRenderer()
                let update = renderer.render(drawing, skin: skin, identity: 1)
                XCTAssertTrue(update.full, "\(name) at \(density)")
                XCTAssertEqual(update.fullReason, "first render")
                XCTAssertEqual(update.dirty, [ClassicRect(x: 0, y: 0, width: drawing.width,
                                                          height: drawing.height)])
                XCTAssertEqual(renderer.pixels.count,
                               4 * drawing.width * density * drawing.height * density)
                // The test's own nearest expansion, pixel by pixel.
                Self.assertSamePixels(renderer.pixels,
                                      Self.expanded(drawing.bitmap, by: density).pixels,
                                      "\(name) at \(density)")
                // And the expansion the app prepares its pictures with.
                let prepared = try ClassicHD.expand(drawing.bitmap, by: density)
                Self.assertSamePixels(renderer.pixels, prepared.pixels,
                                      "\(name) at \(density) against ClassicHD.expand")
                // `rows` of the whole window is that picture.
                Self.assertSameBitmaps(renderer.rows(ClassicRect(x: 0, y: 0, width: drawing.width,
                                                                height: drawing.height)),
                                       prepared, "\(name) rows at \(density)")
            }
        }
    }

    /// The same, with a skin whose every sheet has its HD picture: the HD branch of `copy` reads one
    /// pixel per c × c square, so the bytes must be the expansion's all the same.
    func testReplayingWithExpandedHDPicturesEqualsTheExpansion() throws {
        for density in [2, 3] {
            let base = ClassicSkin.builtIn
            let skin = try Self.everySheetExpanded(base, density)
            XCTAssertEqual(skin.density, density)
            XCTAssertEqual(skin.hdSheets.count, base.sheets.count)
            for (name, drawing) in Self.sampleDrawings(skin) {
                let renderer = ClassicHDRenderer()
                XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
                Self.assertSamePixels(renderer.pixels,
                                      Self.expanded(drawing.bitmap, by: density).pixels,
                                      "\(name) at \(density) with HD pictures")
            }
        }
    }

    // MARK: - The overlays at a density

    /// A8, fourth bullet: the focus outline at a density inverts the RGB of every sub-pixel of a
    /// chosen square and keeps its alpha, on the parity of the window's skin pixels.
    func testTheFocusOutlineInvertsEverySubPixel() throws {
        for density in [2, 3] {
            let skin = Self.skin(ClassicSkin.builtIn, density: density)
            let drawing = ClassicMainWindow.drawing(skin, Self.sampleMainState())
            let renderer = ClassicHDRenderer()
            XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
            let window = renderer.pixels
            let width = drawing.width * density
            let height = drawing.height * density

            let rect = ClassicRect(x: 39, y: 88, width: 23, height: 18)
            // The outline, by hand: the border pixels of the rect whose (x + y) is even, each a
            // c × c square of inverted RGB and the alpha it had.
            var expected = window
            for y in rect.y ..< rect.y + rect.height {
                for x in rect.x ..< rect.x + rect.width where
                    x == rect.x || x == rect.x + rect.width - 1 || y == rect.y
                    || y == rect.y + rect.height - 1 {
                    guard (x + y) % 2 == 0 else { continue }
                    for row in 0 ..< density {
                        let base = ((y * density + row) * width + x * density) * 4
                        for column in 0 ..< density {
                            let at = base + column * 4
                            expected[at] = UInt8(255 - Int(expected[at]))
                            expected[at + 1] = UInt8(255 - Int(expected[at + 1]))
                            expected[at + 2] = UInt8(255 - Int(expected[at + 2]))
                        }
                    }
                }
            }
            let outlined = ClassicFocus.outline(ClassicBitmap(width: width, height: height,
                                                             pixels: window),
                                                rect, density: density, origin: (0, 0))
            Self.assertSamePixels(outlined.pixels, expected,
                                  "the outline at \(density) is not the one drawn by hand")
            // The alpha is kept, never inverted, and the picture outside the rect is untouched.
            var outsideSame = true
            for index in 0 ..< window.count where index % 4 == 3 {
                if outlined.pixels[index] != window[index] { outsideSame = false; break }
            }
            XCTAssertTrue(outsideSame)
            // And the outline of a window at 1× is the picture the app draws today.
            let one = ClassicMainWindow.compose(skin, Self.sampleMainState())
            let atOne = ClassicFocus.outline(one, rect)
            var agrees = true
            for y in rect.y ..< rect.y + rect.height {
                for x in rect.x ..< rect.x + rect.width where
                    x == rect.x || x == rect.x + rect.width - 1 || y == rect.y
                    || y == rect.y + rect.height - 1 {
                    guard (x + y) % 2 == 0 else { continue }
                    for row in 0 ..< density {
                        for column in 0 ..< density {
                            let at = ((y * density + row) * width + x * density + column) * 4
                            let from = 4 * (y * one.width + x)
                            // Both are outlined: the square at the density holds the 1× dot.
                            if outlined.pixels[at] != atOne.pixels[from]
                                || outlined.pixels[at + 1] != atOne.pixels[from + 1]
                                || outlined.pixels[at + 2] != atOne.pixels[from + 2]
                                || outlined.pixels[at + 3] != atOne.pixels[from + 3] {
                                agrees = false
                            }
                        }
                    }
                }
            }
            XCTAssertTrue(agrees, "the outline at \(density) is not the 1× outline enlarged")
        }
    }

    /// The parity of the outline is the window's, not the patch's: a rect drawn over a patch whose
    /// origin is odd inverts the same dots the whole window would.
    func testTheFocusOutlineParityFollowsTheOrigin() throws {
        let density = 2
        let skin = Self.skin(ClassicSkin.builtIn, density: density)
        let drawing = ClassicMainWindow.drawing(skin, Self.sampleMainState())
        let renderer = ClassicHDRenderer()
        XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
        let whole = renderer.pixels
        let width = drawing.width * density

        // The visualiser's patch: 76 × 16 at (24, 43), an origin odd in both directions.
        let origin = (x: ClassicVisualiser.origin.x, y: ClassicVisualiser.origin.y)
        let patchWidth = ClassicVisualiser.size.width
        let patchHeight = ClassicVisualiser.size.height
        let patchRect = ClassicRect(x: origin.x, y: origin.y, width: patchWidth, height: patchHeight)
        let patch = renderer.rows(patchRect)
        XCTAssertEqual(patch.width, patchWidth * density)
        XCTAssertEqual(patch.height, patchHeight * density)

        // The same rect in window skin pixels, and the same dots: (x + y) even, x and y in window
        // pixels, so the patch's own (0, 0) is odd and inverts nothing on its own.
        let rect = ClassicRect(x: 30, y: 46, width: 12, height: 9)
        let outlined = ClassicFocus.outline(patch, rect, density: density, origin: origin)
        var dots = 0
        for y in max(rect.y, origin.y) ..< min(rect.y + rect.height, origin.y + patchHeight) {
            for x in max(rect.x, origin.x) ..< min(rect.x + rect.width, origin.x + patchWidth)
                where x == rect.x || x == rect.x + rect.width - 1 || y == rect.y
                || y == rect.y + rect.height - 1 {
                guard (x + y) % 2 == 0 else { continue }
                dots += 1
                // Every sub-pixel of the square is inverted against the patch it was cut from.
                for row in 0 ..< density {
                    let base = (((y - origin.y) * density + row) * patch.width
                        + (x - origin.x) * density) * 4
                    for column in 0 ..< density {
                        let at = base + column * 4
                        XCTAssertEqual(outlined.pixels[at],
                                       UInt8(255 - Int(patch.pixels[at])))
                        XCTAssertEqual(outlined.pixels[at + 1],
                                       UInt8(255 - Int(patch.pixels[at + 1])))
                        XCTAssertEqual(outlined.pixels[at + 2],
                                       UInt8(255 - Int(patch.pixels[at + 2])))
                        XCTAssertEqual(outlined.pixels[at + 3], patch.pixels[at + 3])
                        // And the whole window inverts the same pixel the same way.
                        let windowAt = 4 * (y * density + row) * width
                            + (x * density + column) * 4
                        XCTAssertEqual(255 - Int(whole[windowAt]),
                                       Int(UInt8(255 - Int(patch.pixels[at]))))
                    }
                }
            }
        }
        XCTAssertGreaterThan(dots, 0)
        // The pixels of the patch the outline does not choose are the ones it was cut with.
        var kept = 0
        for y in 0 ..< patchHeight {
            for x in 0 ..< patchWidth {
                let windowX = origin.x + x
                let windowY = origin.y + y
                let onBorder = windowX == rect.x || windowX == rect.x + rect.width - 1
                    || windowY == rect.y || windowY == rect.y + rect.height - 1
                if onBorder, (windowX + windowY) % 2 == 0 { continue }
                for row in 0 ..< density {
                    let base = ((y * density + row) * patch.width + x * density) * 4
                    for column in 0 ..< density {
                        let at = base + column * 4
                        XCTAssertEqual(outlined.pixels[at], patch.pixels[at])
                        kept += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(kept, 0)
    }

    /// A8, fourth bullet: the visualiser patch at a density is the expansion of the patch at 1,
    /// over the picture it lands on — an origin of odd parity and a picture with transparent
    /// pixels alike.
    func testTheVisualiserPatchAtADensity() throws {
        for density in [2, 3] {
            let skin = Self.skin(ClassicSkin.builtIn, density: density)
            let drawing = ClassicMainWindow.drawing(skin, Self.sampleMainState())
            let renderer = ClassicHDRenderer()
            XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
            let window = renderer.pixels

            for mode in [ClassicVisualiserMode.spectrum, .oscilloscope, .off] {
                let picture = ClassicVisualiser.render(
                    skin.visualizer, mode: mode, bands: Self.bands(19),
                    peaks: Self.bands(19), samples: Self.samples(76))
                // At 1: the picture over the composed window, then enlarged.
                let atOne = ClassicVisualiser.place(
                    picture, on: ClassicMainWindow.compose(skin, Self.sampleMainState()),
                    x: ClassicVisualiser.origin.x, y: ClassicVisualiser.origin.y)
                let expected = Self.expanded(atOne, by: density)
                // At the density: the picture over the replayed window.
                let placed = ClassicVisualiser.place(
                    picture, on: ClassicBitmap(width: drawing.width * density,
                                               height: drawing.height * density, pixels: window),
                    x: ClassicVisualiser.origin.x, y: ClassicVisualiser.origin.y,
                    density: density)
                Self.assertSamePixels(placed.pixels, expected.pixels,
                                      "the patch at \(density) is not the expansion of the patch at 1")

                // And a picture with transparent pixels: the square they cover keeps what was
                // under it at both densities, so the equality holds all the same.
                var holed = picture.pixels
                for index in 0 ..< holed.count / 4 where index % 7 == 0 {
                    holed[4 * index + 3] = 0
                }
                let transparent = ClassicBitmap(width: picture.width, height: picture.height,
                                                pixels: holed)
                let atOneHoled = ClassicVisualiser.place(
                    transparent, on: ClassicMainWindow.compose(skin, Self.sampleMainState()),
                    x: ClassicVisualiser.origin.x, y: ClassicVisualiser.origin.y)
                let placedHoled = ClassicVisualiser.place(
                    transparent, on: ClassicBitmap(width: drawing.width * density,
                                                   height: drawing.height * density, pixels: window),
                    x: ClassicVisualiser.origin.x, y: ClassicVisualiser.origin.y,
                    density: density)
                Self.assertSamePixels(placedHoled.pixels,
                                      Self.expanded(atOneHoled, by: density).pixels,
                                      "the patch with holes at \(density)")
            }
        }
    }

    /// A8, fourth bullet: the mask at a density sets the alpha of the c × c square of every false
    /// cell and leaves the other three bytes, so a tile or a patch takes the right part of the
    /// mask; `apply(_:to:)` is unchanged.
    func testTheMaskAtADensity() throws {
        for density in [2, 3] {
            let base = try Self.positionalSkin(region: true)
            let skin = Self.skin(base, density: density)
            // The skin's mask, with a false cell every seventh so the visualiser's patch holds
            // some too.
            var wholeMask = try XCTUnwrap(ClassicShape.mask(skin, .normal))
            for index in wholeMask.indices where index % 7 == 0 { wholeMask[index] = false }
            let shadeMask = try XCTUnwrap(ClassicShape.mask(skin, .windowShade))

            // The whole window: every false cell of the 275 × 116 mask zeroes its c × c square's
            // alpha and nothing else.
            let drawing = ClassicMainWindow.drawing(skin, Self.sampleMainState())
            let renderer = ClassicHDRenderer()
            XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
            let window = renderer.pixels
            let width = drawing.width * density
            var masked = window
            for y in 0 ..< 116 {
                for x in 0 ..< 275 where !wholeMask[y * 275 + x] {
                    for row in 0 ..< density {
                        let base = ((y * density + row) * width + x * density) * 4
                        for column in 0 ..< density {
                            masked[base + column * 4 + 3] = 0
                        }
                    }
                }
            }
            let maskedBitmap = ClassicShape.apply(
                wholeMask, maskWidth: 275, maskHeight: 116,
                to: ClassicBitmap(width: width, height: drawing.height * density, pixels: window),
                density: density)
            Self.assertSamePixels(maskedBitmap.pixels, masked,
                                  "the mask at \(density) is not the alpha of the false cells")

            // A patch with an odd origin: the visualiser's (24, 43), 76 × 16, takes the part of
            // the mask it covers and nothing else.
            let origin = (x: ClassicVisualiser.origin.x, y: ClassicVisualiser.origin.y)
            let patch = renderer.rows(ClassicRect(x: origin.x, y: origin.y,
                                                  width: ClassicVisualiser.size.width,
                                                  height: ClassicVisualiser.size.height))
            var patchMasked = patch.pixels
            for y in 0 ..< ClassicVisualiser.size.height {
                for x in 0 ..< ClassicVisualiser.size.width
                    where !wholeMask[(origin.y + y) * 275 + origin.x + x] {
                    for row in 0 ..< density {
                        let base = ((y * density + row) * patch.width + x * density) * 4
                        for column in 0 ..< density {
                            patchMasked[base + column * 4 + 3] = 0
                        }
                    }
                }
            }
            let patchBitmap = ClassicShape.apply(
                wholeMask, maskWidth: 275, maskHeight: 116, to: patch, density: density,
                origin: origin)
            Self.assertSamePixels(patchBitmap.pixels, patchMasked,
                                  "the patch's mask at \(density) takes the wrong part of the mask")

            // The two agree with the window they were cut from: a pixel of the patch is masked
            // the same way in both.
            var agrees = true
            for y in 0 ..< ClassicVisualiser.size.height {
                for x in 0 ..< ClassicVisualiser.size.width {
                    for row in 0 ..< density {
                        for column in 0 ..< density {
                            let patchAt = 4 * ((y * density + row) * patch.width
                                + x * density + column)
                            let windowAt = 4 * (((origin.y + y) * density + row) * width
                                + (origin.x + x) * density + column)
                            if maskedBitmap.pixels[windowAt] != patchBitmap.pixels[patchAt]
                                || maskedBitmap.pixels[windowAt + 3]
                                    != patchBitmap.pixels[patchAt + 3] {
                                agrees = false
                            }
                        }
                    }
                }
            }
            XCTAssertTrue(agrees)

            // The shade's mask, 275 × 14, over the shade's picture.
            let shadeDrawing = ClassicMainShade.drawing(skin, Self.sampleMainState())
            let shadeRenderer = ClassicHDRenderer()
            XCTAssertTrue(shadeRenderer.render(shadeDrawing, skin: skin, identity: 1).full)
            let shadeMasked = ClassicShape.apply(
                shadeMask, maskWidth: 275, maskHeight: 14,
                to: ClassicBitmap(width: shadeDrawing.width * density,
                                  height: shadeDrawing.height * density,
                                  pixels: shadeRenderer.pixels),
                density: density)
            XCTAssertEqual(shadeMasked.width, shadeDrawing.width * density)
            XCTAssertEqual(shadeMasked.height, shadeDrawing.height * density)
            var anyZeroed = false
            for index in 0 ..< shadeMasked.pixels.count where index % 4 == 3 {
                if shadeMasked.pixels[index] == 0 { anyZeroed = true; break }
            }
            XCTAssertTrue(anyZeroed, "the shade mask zeroes no alpha")

            // The focus outline over both, at the density: the dots land on the same skin pixels
            // whether they are drawn over the window or over a patch of it.
            let rect = ClassicRect(x: 30, y: 46, width: 12, height: 9)
            let outlinedPatch = ClassicFocus.outline(patchBitmap, rect, density: density,
                                                     origin: origin)
            let outlinedWindow = ClassicFocus.outline(maskedBitmap, rect, density: density)
            var outlineAgrees = true
            for y in 0 ..< ClassicVisualiser.size.height {
                for x in 0 ..< ClassicVisualiser.size.width {
                    let windowX = origin.x + x
                    let windowY = origin.y + y
                    let onBorder = windowX == rect.x || windowX == rect.x + rect.width - 1
                        || windowY == rect.y || windowY == rect.y + rect.height - 1
                    if !onBorder || (windowX + windowY) % 2 != 0 { continue }
                    for row in 0 ..< density {
                        for column in 0 ..< density {
                            let patchAt = 4 * ((y * density + row) * patch.width
                                + x * density + column)
                            let windowAt = 4 * ((windowY * density + row) * width
                                + windowX * density + column)
                            if outlinedPatch.pixels[patchAt] != outlinedWindow.pixels[windowAt]
                                || outlinedPatch.pixels[patchAt + 3]
                                    != outlinedWindow.pixels[windowAt + 3] {
                                outlineAgrees = false
                            }
                        }
                    }
                }
            }
            XCTAssertTrue(outlineAgrees)
        }
    }

    /// `apply(_:to:)` — the call the app made before this stage — gives the same picture as the
    /// density-bearing one asked for at 1 over the window itself.
    func testApplyWithoutDensityIsUnchanged() throws {
        let skin = try Self.positionalSkin(region: true)
        for mode in [ClassicRegionMode.normal, .windowShade, .equalizer, .equalizerShade] {
            guard let mask = ClassicShape.mask(skin, mode) else { continue }
            let size: (width: Int, height: Int)
            switch mode {
            case .normal, .equalizer: size = (275, 116)
            case .windowShade, .equalizerShade: size = (275, 14)
            }
            XCTAssertEqual(mask.count, size.width * size.height)
            let picture = ClassicBitmap(width: size.width, height: size.height,
                                        pixels: Self.expanded(
                                            ClassicStandIn.sheet(.main).cropped(
                                                ClassicRect(x: 0, y: 0, width: size.width,
                                                             height: size.height))!,
                                            by: 1).pixels)
            XCTAssertEqual(ClassicShape.apply(mask, to: picture),
                           ClassicShape.apply(mask, maskWidth: size.width, maskHeight: size.height,
                                              to: picture))
            // A mask of the wrong size leaves the picture alone.
            XCTAssertEqual(ClassicShape.apply([Bool](repeating: false, count: mask.count + 1),
                                              to: picture), picture)
        }
    }

    // MARK: - Incremental renders

    /// A8, fifth bullet: each of the state changes the app makes gives the same buffer as a whole
    /// render, and a drawing that did not change touches nothing.
    func testAStateChangeRendersIncrementally() throws {
        let skin = Self.skin(ClassicSkin.builtIn, density: 2)
        let renderer = ClassicHDRenderer()

        // 1. The clock: one second more, so one digit changes and the ticker does not move.
        var main = Self.sampleMainState()
        var first = ClassicMainWindow.drawing(skin, main)
        XCTAssertTrue(renderer.render(first, skin: skin, identity: 1).full)
        main.elapsed += 1
        var next = ClassicMainWindow.drawing(skin, main)
        XCTAssertNotEqual(first.ops, next.ops)
        var update = renderer.render(next, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        XCTAssertFalse(update.dirty.isEmpty)
        XCTAssertLessThanOrEqual(update.dirty.count, 16)
        Self.assertSamePixels(renderer.pixels, Self.whole(next, skin: skin),
                              "the incremental render is not a whole render")
        // The ticker alone: the same digits, a different scroll.
        first = next
        main.tickerStep += 1
        next = ClassicMainWindow.drawing(skin, main)
        update = renderer.render(next, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        Self.assertSamePixels(renderer.pixels, Self.whole(next, skin: skin),
                              "the incremental render is not a whole render")

        // 2. The slider: the thumb moves over the position bar.
        first = next
        main.dragging = (control: .position, value: 0.25)
        next = ClassicMainWindow.drawing(skin, main)
        update = renderer.render(next, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        Self.assertSamePixels(renderer.pixels, Self.whole(next, skin: skin),
                              "the incremental render is not a whole render")
        main.dragging = nil

        // 3. A press that adds an operation: the playlist's close button is drawn over the frame.
        let playlistRenderer = ClassicHDRenderer()
        var playlist = ClassicPlaylistState()
        var playlistFirst = ClassicPlaylistWindow.drawing(skin, playlist)
        XCTAssertTrue(playlistRenderer.render(playlistFirst, skin: skin, identity: 1).full)
        playlist.pressed = .close
        let playlistNext = ClassicPlaylistWindow.drawing(skin, playlist)
        XCTAssertEqual(playlistNext.ops.count, playlistFirst.ops.count + 1,
                       "pressing close does not add an operation")
        update = playlistRenderer.render(playlistNext, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        Self.assertSamePixels(playlistRenderer.pixels, Self.whole(playlistNext, skin: skin),
                              "the press is not replayed")
        // Releasing it takes the operation away again.
        playlist.pressed = nil
        let playlistBack = ClassicPlaylistWindow.drawing(skin, playlist)
        update = playlistRenderer.render(playlistBack, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        Self.assertSamePixels(playlistRenderer.pixels, Self.whole(playlistBack, skin: skin),
                              "releasing the press is not replayed")

        // 4. The pause blink: the digits come and go, so the operations come and go.
        var paused = Self.sampleMainState()
        paused.transport = .paused
        paused.tickerStep = 8                    // (8 / 4) % 2 == 0: the digits are shown
        var shown = ClassicMainWindow.drawing(skin, paused)
        let shownOps = shown.ops
        let blinkRenderer = ClassicHDRenderer()
        XCTAssertTrue(blinkRenderer.render(shown, skin: skin, identity: 1).full)
        paused.tickerStep = 12                   // (12 / 4) % 2 == 1: they are not
        var hidden = ClassicMainWindow.drawing(skin, paused)
        // The ticker moves with the step too, so the digits are counted, not all the operations.
        func digitCopies(_ drawing: ClassicDrawing) -> Int {
            drawing.ops.filter { op in
                if case let .copy(sheet, _, _, _) = op { return sheet == .numbers || sheet == .numsEx }
                return false
            }.count
        }
        XCTAssertGreaterThan(digitCopies(shown), 0)
        XCTAssertEqual(digitCopies(hidden), 0, "the blink does not remove the digits")
        update = blinkRenderer.render(hidden, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        Self.assertSamePixels(blinkRenderer.pixels, Self.whole(hidden, skin: skin),
                              "the blink away is not replayed")
        paused.tickerStep = 8
        shown = ClassicMainWindow.drawing(skin, paused)
        XCTAssertEqual(shown.ops, shownOps, "the digits do not come back")
        update = blinkRenderer.render(shown, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        Self.assertSamePixels(blinkRenderer.pixels, Self.whole(shown, skin: skin),
                              "the blink back is not replayed")

        // 5. The equaliser's gain: the curve changes, the operations do not.
        let curveRenderer = ClassicHDRenderer()
        var equaliser = ClassicEqualiserState()
        equaliser.on = true
        var curveFirst = ClassicEqualiserWindow.drawing(skin, equaliser)
        XCTAssertTrue(curveRenderer.render(curveFirst, skin: skin, identity: 1).full)
        equaliser.bands = [0.9, 0.2, 0.7, 0.1, 0.8, 0.3, 0.6, 0.4, 0.95, 0.05]
        let curveNext = ClassicEqualiserWindow.drawing(skin, equaliser)
        XCTAssertEqual(curveFirst.ops.count, curveNext.ops.count)
        XCTAssertNotEqual(curveFirst.ops, curveNext.ops)
        update = curveRenderer.render(curveNext, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        Self.assertSamePixels(curveRenderer.pixels, Self.whole(curveNext, skin: skin),
                              "the new curve is not replayed")

        // 6. An identical drawing: nothing is touched.
        update = curveRenderer.render(curveNext, skin: skin, identity: 1)
        XCTAssertFalse(update.changed)
        XCTAssertFalse(update.full)
        XCTAssertTrue(update.dirty.isEmpty)
        XCTAssertNil(update.fullReason)
    }

    /// A8, sixth bullet: seeded sequences of state changes. 500 steps per picture at densities 2,
    /// 3 and 4; at each step the incremental render gives the buffer a renderer that has never seen
    /// the drawing gives, overlays and tiles included.
    func testSeededSequencesAtTwoThreeAndFour() throws {
        for density in [2, 3, 4] {
            try Self.runSequences(steps: 500, densities: [density], seed: 0x5EED_0001,
                                  label: "density \(density)")
        }
    }

    /// The shorter sequences at 6 and 8: 100 steps per picture, the same five pictures. At 8 the
    /// buffer of the main window is over two million pixels, so a debug build spends most of its
    /// time copying it; the step count is a fifth of the one above for that reason.
    func testSeededSequencesAtSixAndEight() throws {
        try Self.runSequences(steps: 100, densities: [6, 8], seed: 0x5EED_0002,
                              label: "high density")
    }

    // MARK: - The buffer, the identities, the tiles

    /// A8, seventh bullet: the renderer mutates one buffer in place, so its address is the same
    /// from one render to the next. The address is read inside one closure each time — a reference
    /// to `pixels` kept between two renders would let copy-on-write move the buffer.
    func testTheBufferKeepsItsAddress() throws {
        let skin = Self.skin(ClassicSkin.builtIn, density: 2)
        var main = Self.sampleMainState()
        let renderer = ClassicHDRenderer()
        var drawing = ClassicMainWindow.drawing(skin, main)
        XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
        let first = Self.bufferAddress(of: renderer)
        XCTAssertNotEqual(first, 0)

        main.elapsed += 1
        drawing = ClassicMainWindow.drawing(skin, main)
        XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).changed)
        XCTAssertEqual(Self.bufferAddress(of: renderer), first, "the buffer moved")

        // A whole replay keeps the address too: the buffer is cleared, not replaced.
        main.tickerStep += 1
        drawing = ClassicMainWindow.drawing(skin, main)
        _ = renderer.render(drawing, skin: skin, identity: 2)
        XCTAssertEqual(Self.bufferAddress(of: renderer), first, "a new identity moved the buffer")
        XCTAssertEqual(renderer.bufferAllocations, 1, "the buffer was allocated again")

        // A new size replays everything and says why. Whether the allocator hands back the same
        // storage afterwards is not something a test can ask for, so only the buffer's size is
        // checked here; the address is checked again above, between two renders of one size.
        var larger = ClassicPlaylistState()
        larger.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 0)
        let playlistRenderer = ClassicHDRenderer()
        let frame = ClassicPlaylistWindow.drawing(skin, ClassicPlaylistState())
        XCTAssertTrue(playlistRenderer.render(frame, skin: skin, identity: 1).full)
        XCTAssertEqual(playlistRenderer.pixels.count, 4 * frame.width * 2 * frame.height * 2)
        let grown = ClassicPlaylistWindow.drawing(skin, larger)
        let update = playlistRenderer.render(grown, skin: skin, identity: 1)
        XCTAssertTrue(update.full)
        XCTAssertEqual(update.fullReason, "new size")
        XCTAssertGreaterThan(grown.width, frame.width)
        XCTAssertEqual(playlistRenderer.pixels.count, 4 * grown.width * 2 * grown.height * 2)
        XCTAssertNotEqual(Self.bufferAddress(of: playlistRenderer), 0)
        XCTAssertEqual(playlistRenderer.bufferAllocations, 2, "one allocation per size")
    }

    /// A8, eighth bullet: a partial replay in the middle of a large background. Only the rectangle
    /// that changed is replayed; every pixel outside it keeps what it had.
    func testAPartialReplayInTheMiddleOfABackground() throws {
        let skin = Self.skin(try Self.positionalSkin(region: false), density: 2)
        var state = ClassicPlaylistState()
        state.size = ClassicPlaylistSize(widthSteps: 3, heightSteps: 5)      // 350 × 261
        state.scroll = 0.2
        let first = ClassicPlaylistWindow.drawing(skin, state)
        let renderer = ClassicHDRenderer()
        let whole = renderer.render(first, skin: skin, identity: 3)
        XCTAssertTrue(whole.full)
        XCTAssertEqual(whole.dirty, [ClassicRect(x: 0, y: 0, width: 350, height: 261)])
        let before = renderer.pixels

        // The close button is drawn over the frame: one operation more, in the top-right corner.
        state.pressed = .close
        let next = ClassicPlaylistWindow.drawing(skin, state)
        XCTAssertEqual(next.ops.count, first.ops.count + 1)
        let update = renderer.render(next, skin: skin, identity: 3)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        // The common prefix and suffix are kept: the one rectangle replayed is the button's.
        let added = next.ops.filter { !first.ops.contains($0) }
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(update.dirty, added.compactMap(\.destination),
                       "the replay is not the close button alone")
        XCTAssertNil(Self.firstDifferenceOutside(before, renderer.pixels, width: next.width,
                                                 height: next.height, density: 2,
                                                 dirty: update.dirty),
                     "a pixel outside the dirty rectangles changed")
        Self.assertSamePixels(renderer.pixels, Self.whole(next, skin: skin),
                              "the incremental render is not a whole render")

        // And the whole thing is the nearest expansion of the 1× picture.
        Self.assertSamePixels(renderer.pixels, Self.expanded(next.bitmap, by: 2).pixels,
                              "the large background is not the expansion of its picture")
    }

    /// A8, eighth bullet: a partial replay over a playlist tile whose HD texture is not uniform.
    func testAPartialReplayOverAPlaylistTile() throws {
        let base = try Self.positionalSkin(region: false)
        let pledit = try XCTUnwrap(base.sheets[.pledit])
        // A PLEDIT picture at 2 that is not the expansion of the BMP: a pattern that depends on
        // the pixel and on its place in the c × c square alike.
        let pattern = Self.pattern(pledit.width * 2, pledit.height * 2, offset: 3)
        let skin = Self.skin(base, density: 2, hdSheets: [.pledit: pattern])

        var state = ClassicPlaylistState()
        state.scroll = 0.3
        let first = ClassicPlaylistWindow.drawing(skin, state)
        let renderer = ClassicHDRenderer()
        XCTAssertTrue(renderer.render(first, skin: skin, identity: 5).full)
        let before = renderer.pixels

        // The scroll handle moves: the frame is tiled, and the replay lands inside the tiles.
        state.scroll = 0.8
        let next = ClassicPlaylistWindow.drawing(skin, state)
        XCTAssertNotEqual(first.ops, next.ops)
        let update = renderer.render(next, skin: skin, identity: 5)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        XCTAssertNil(Self.firstDifferenceOutside(before, renderer.pixels, width: next.width,
                                                 height: next.height, density: 2,
                                                 dirty: update.dirty))
        Self.assertSamePixels(renderer.pixels, Self.whole(next, skin: skin),
                              "the incremental render is not a whole render")

        // The tiles carry the HD texture, square by square. The state is focused, so the strip is
        // tiled with PLAYLIST_TOP_TILE_SELECTED from x = 25 to the centred title bar (x = 87 at
        // 275 wide) by 25-wide tiles, so the last one is 12 wide and starts at 75; its pixels are
        // the pattern's, not the BMP's expanded.
        let tile = try XCTUnwrap(ClassicSpriteCatalog.sprite("PLAYLIST_TOP_TILE_SELECTED"))
        XCTAssertEqual(tile.source, ClassicRect(x: 127, y: 0, width: 25, height: 20))
        let rows = renderer.rows(ClassicRect(x: 75, y: 0, width: 12, height: 20))
        XCTAssertEqual(rows.width, 24)
        XCTAssertEqual(rows.height, 40)
        var matches = 0
        for y in 0 ..< 40 {
            for x in 0 ..< 24 {
                let at = 4 * (y * rows.width + x)
                // The pattern is at 2 already: one of its pixels per output pixel.
                let from = 4 * (y * pattern.width + 127 * 2 + x)
                XCTAssertEqual(rows.pixels[at], pattern.pixels[from])
                XCTAssertEqual(rows.pixels[at + 1], pattern.pixels[from + 1])
                XCTAssertEqual(rows.pixels[at + 2], pattern.pixels[from + 2])
                XCTAssertEqual(rows.pixels[at + 3], pattern.pixels[from + 3])
                matches += 1
            }
        }
        XCTAssertEqual(matches, 24 * 40)
        // The 1× sheet would have given another picture here: the pattern is not its expansion.
        Self.assertDifferentPixels(rows.pixels,
                                   Self.expanded(pledit.cropped(
                                       ClassicRect(x: 127, y: 0, width: 12, height: 20))!,
                                       by: 2).pixels,
                                   "the tile took the BMP's expansion, not the HD texture")
    }

    /// A8, eighth bullet: a new identity replays everything, and says why.
    func testANewIdentityReplaysEverything() throws {
        let skin = Self.skin(ClassicSkin.builtIn, density: 2)
        let drawing = ClassicMainWindow.drawing(skin, Self.sampleMainState())
        let renderer = ClassicHDRenderer()

        let first = renderer.render(drawing, skin: skin, identity: 1)
        XCTAssertTrue(first.full)
        XCTAssertEqual(first.fullReason, "first render")
        XCTAssertEqual(first.dirty, [ClassicRect(x: 0, y: 0, width: 275, height: 116)])

        let again = renderer.render(drawing, skin: skin, identity: 1)
        XCTAssertFalse(again.changed)
        XCTAssertFalse(again.full)
        XCTAssertTrue(again.dirty.isEmpty)

        let other = renderer.render(drawing, skin: skin, identity: 2)
        XCTAssertTrue(other.full)
        XCTAssertEqual(other.fullReason, "new identity")
        XCTAssertEqual(other.dirty, [ClassicRect(x: 0, y: 0, width: 275, height: 116)])

        // A new density on the same identity is a whole replay too.
        let atThree = Self.skin(ClassicSkin.builtIn, density: 3)
        let denser = renderer.render(drawing, skin: atThree, identity: 2)
        XCTAssertTrue(denser.full)
        XCTAssertEqual(denser.fullReason, "new density")

        // And a new size.
        var wider = ClassicPlaylistState()
        wider.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 0)
        let larger = ClassicPlaylistWindow.drawing(skin, wider)
        XCTAssertGreaterThan(larger.width, 275)
        let playlistRenderer = ClassicHDRenderer()
        let plain = ClassicPlaylistWindow.drawing(skin, ClassicPlaylistState())
        XCTAssertTrue(playlistRenderer.render(plain, skin: skin, identity: 1).full)
        let resized = playlistRenderer.render(larger, skin: skin, identity: 1)
        XCTAssertTrue(resized.full)
        XCTAssertEqual(resized.fullReason, "new size")
        XCTAssertEqual(resized.dirty, [ClassicRect(x: 0, y: 0, width: larger.width,
                                                   height: larger.height)])

        // A drawing of nothing at all empties the buffer: the picture shown is gone, so the
        // update says it changed; a second one changes nothing.
        let empty = ClassicDrawing(width: 0, height: 0, ops: [], bitmap: ClassicBitmap(
            width: 0, height: 0, pixels: []))
        let gone = renderer.render(empty, skin: skin, identity: 2)
        XCTAssertTrue(gone.changed)
        XCTAssertTrue(gone.full)
        XCTAssertEqual(gone.fullReason, "new size")
        XCTAssertEqual(gone.dirty, [])
        XCTAssertTrue(renderer.pixels.isEmpty)
        XCTAssertTrue(renderer.rows(ClassicRect(x: 0, y: 0, width: 10, height: 10)).pixels.isEmpty)
        let nothing = renderer.render(empty, skin: skin, identity: 2)
        XCTAssertFalse(nothing.changed)
        XCTAssertFalse(nothing.full)
        XCTAssertNil(nothing.fullReason)
        // A renderer that never showed anything has nothing to take away.
        let neverShown = ClassicHDRenderer().render(empty, skin: skin, identity: 1)
        XCTAssertFalse(neverShown.changed)
        XCTAssertFalse(neverShown.full)
    }

    /// A8, eighth bullet: a menu over a skin that has no PLEDIT stays transparent — the fill is
    /// recorded, every sprite is skipped.
    func testAMenuOverAMissingSheetStaysTransparent() throws {
        let base = try Self.positionalSkin(region: false)
        let skin = Self.skin(base, density: 2, omitting: .pledit)
        XCTAssertNil(skin.sheets[.pledit])
        for menu in ClassicPlaylistMenu.allCases {
            let drawing = ClassicPlaylistWindow.menuDrawing(skin, menu, highlighted: nil)
            XCTAssertEqual(drawing.ops.count, 1, "\(menu) records more than its fill")
            XCTAssertEqual(drawing.bitmap.pixels.count, 4 * 25 * drawing.bitmap.height)
            XCTAssertTrue(drawing.bitmap.pixels.allSatisfy { $0 == 0 }, "\(menu) is not clear")
            let renderer = ClassicHDRenderer()
            XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
            XCTAssertEqual(renderer.pixels.count, 4 * 50 * drawing.height * 2)
            XCTAssertTrue(renderer.pixels.allSatisfy { $0 == 0 }, "\(menu) is not transparent at 2")
            let highlighted = ClassicPlaylistWindow.menuDrawing(skin, menu,
                                                                highlighted: menu.items[0])
            XCTAssertTrue(highlighted.bitmap.pixels.allSatisfy { $0 == 0 })
            // With the sheet back, the bar and the items are drawn.
            let withSheet = Self.skin(base, density: 2)
            let drawn = ClassicPlaylistWindow.menuDrawing(withSheet, menu, highlighted: nil)
            XCTAssertFalse(drawn.bitmap.pixels.allSatisfy { $0 == 0 }, "\(menu) draws nothing")
            let replayed = ClassicHDRenderer()
            XCTAssertTrue(replayed.render(drawn, skin: withSheet, identity: 1).full)
            Self.assertSamePixels(replayed.pixels, Self.expanded(drawn.bitmap, by: 2).pixels,
                                  "\(menu) at 2 is not the expansion of its picture")
        }
    }

    /// A8, eighth bullet: a playlist tile far from the origin of its sheet, with a last repeat cut
    /// to the gap that is left of it.
    func testAPlaylistTileFarFromTheSheetOrigin() throws {
        let skin = Self.skin(try Self.positionalSkin(region: false), density: 2)
        let drawing = ClassicPlaylistWindow.drawing(skin, ClassicPlaylistState())
        // At 275 wide the title bar is 100 wide at x = 87, so the strip is tiled from 25 to 87 by
        // 25-wide tiles: 25, 50 and a last one of 12.
        let tile = try XCTUnwrap(ClassicSpriteCatalog.sprite("PLAYLIST_TOP_TILE_SELECTED"))
        XCTAssertEqual(tile.sheet, .pledit)
        XCTAssertEqual(tile.source, ClassicRect(x: 127, y: 0, width: 25, height: 20))
        var cut = [ClassicRect]()
        var placed = [Int]()
        for op in drawing.ops {
            guard case let .copy(sheet, source, x, y) = op else { continue }
            guard sheet == .pledit, y == 0, x >= 25, x < 87 else { continue }
            placed.append(x)
            cut.append(source)
        }
        XCTAssertEqual(placed, [25, 50, 75])
        XCTAssertEqual(cut, [ClassicRect(x: 127, y: 0, width: 25, height: 20),
                             ClassicRect(x: 127, y: 0, width: 25, height: 20),
                             ClassicRect(x: 127, y: 0, width: 12, height: 20)])
        // The tile's source is far from the origin of the sheet: a replay that read from the
        // origin, or that added the offset the repeat had travelled, would read another sprite.
        XCTAssertGreaterThan(tile.source.x, 100)

        let renderer = ClassicHDRenderer()
        XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
        // The cut tile, replayed at 2, is the expansion of the cut patch of the 1× picture.
        let rows = renderer.rows(ClassicRect(x: 75, y: 0, width: 12, height: 20))
        let patch = try XCTUnwrap(drawing.bitmap.cropped(
            ClassicRect(x: 75, y: 0, width: 12, height: 20)))
        XCTAssertEqual(rows, try ClassicHD.expand(patch, by: 2))
        // And the whole frame is the expansion of the whole 1× picture.
        Self.assertSamePixels(renderer.pixels, Self.expanded(drawing.bitmap, by: 2).pixels,
                              "the frame is not the expansion of its picture")

        // A partial replay over that tile: the focus of the window changes the tile's sprite, so
        // every repeat of the strip is replayed.
        var unfocused = ClassicPlaylistState()
        unfocused.focused = false
        let other = ClassicPlaylistWindow.drawing(skin, unfocused)
        XCTAssertNotEqual(drawing.ops, other.ops)
        let update = renderer.render(other, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        Self.assertSamePixels(renderer.pixels, Self.whole(other, skin: skin),
                              "the unfocused frame is not replayed")
        let cutAgain = renderer.rows(ClassicRect(x: 75, y: 0, width: 12, height: 20))
        XCTAssertEqual(cutAgain, try ClassicHD.expand(
            try XCTUnwrap(other.bitmap.cropped(ClassicRect(x: 75, y: 0, width: 12, height: 20))),
            by: 2))
    }

    /// A8, eighth bullet: a MAIN whose 2× picture is a pattern the test knows shows that pattern in
    /// the background at density 2, and the enlarged BMP everywhere else.
    func testAKnownTwiceMainPicture() throws {
        let base = try Self.positionalSkin(region: false)
        let main = try XCTUnwrap(base.sheets[.main])
        XCTAssertEqual(main.width, 275)
        XCTAssertEqual(main.height, 116)
        let pattern = Self.pattern(main.width * 2, main.height * 2, offset: 11)
        let skin = Self.skin(base, density: 2, hdSheets: [.main: pattern])

        // A drawing of the test's own, so that the background is all there is: the fill, then the
        // whole MAIN picture over the whole window.
        let window = ClassicRect(x: 0, y: 0, width: 275, height: 116)
        let background: [ClassicDrawOp] = [
            .fill(window, .opaqueBlack),
            .copy(sheet: .main, source: window, x: 0, y: 0),
        ]
        let plain = ClassicDrawing(width: 275, height: 116, ops: background,
                                   bitmap: Self.composed(base, ops: background))
        let plainRenderer = ClassicHDRenderer()
        XCTAssertTrue(plainRenderer.render(plain, skin: skin, identity: 1).full)
        XCTAssertEqual(plainRenderer.pixels.count, 4 * 550 * 232)
        // Every pixel of the buffer is the pattern's: the background is the MAIN picture at 2, and
        // nothing else lands on it.
        Self.assertSamePixels(plainRenderer.pixels, pattern.pixels,
                              "the background is not the MAIN picture at 2")

        // The same, with two small sprites of other sheets over it: they take the enlargement of
        // their own 1× picture, and the pattern shows everywhere else.
        let digits = try XCTUnwrap(ClassicSpriteCatalog.sprite("DIGIT_3_EX"))
        let options = try XCTUnwrap(ClassicSpriteCatalog.sprite("MAIN_OPTIONS_BUTTON"))
        let placed = [("digits", digits, 100, 60), ("options", options, 20, 90)]
        var withSprites = background
        for (_, sprite, x, y) in placed {
            withSprites.append(.copy(sheet: sprite.sheet, source: sprite.source, x: x, y: y))
        }
        let drawing = ClassicDrawing(width: 275, height: 116, ops: withSprites,
                                     bitmap: Self.composed(base, ops: withSprites))
        let renderer = ClassicHDRenderer()
        let update = renderer.render(drawing, skin: skin, identity: 1)
        XCTAssertTrue(update.full)
        XCTAssertEqual(renderer.pixels.count, 4 * 550 * 232)

        // The picture the two sprites give, and the buffer it belongs to: the pattern, with each
        // sprite's c × c squares of the enlargement of its crop written over it.
        var expected = pattern.pixels
        for (name, sprite, x, y) in placed {
            let rect = ClassicRect(x: x, y: y, width: sprite.source.width,
                                   height: sprite.source.height)
            let rows = renderer.rows(rect)
            XCTAssertEqual(rows.width, sprite.source.width * 2, name)
            XCTAssertEqual(rows.height, sprite.source.height * 2, name)
            let sheet = try XCTUnwrap(base.sheets[sprite.sheet])
            let enlarged = Self.expanded(try XCTUnwrap(sheet.cropped(sprite.source)), by: 2)
            XCTAssertEqual(rows, enlarged, "\(name) is not the enlargement of its crop")
            // The sprite is not the pattern: a pattern of the sprite's own size differs from it.
            XCTAssertNotEqual(rows.pixels,
                              Self.pattern(sprite.source.width * 2, sprite.source.height * 2,
                                           offset: 11).pixels,
                              "\(name) is the pattern")
            for row in 0 ..< sprite.source.height * 2 {
                for column in 0 ..< sprite.source.width * 2 {
                    let at = 4 * ((y * 2 + row) * 550 + x * 2 + column)
                    let from = 4 * (row * enlarged.width + column)
                    expected[at] = enlarged.pixels[from]
                    expected[at + 1] = enlarged.pixels[from + 1]
                    expected[at + 2] = enlarged.pixels[from + 2]
                    expected[at + 3] = enlarged.pixels[from + 3]
                }
            }
        }
        Self.assertSamePixels(renderer.pixels, expected, "a sprite over the background")
        // The buffer is not the enlargement of the record's 1× picture: the background came from
        // the HD picture, not from the BMP.
        Self.assertDifferentPixels(renderer.pixels, Self.expanded(drawing.bitmap, by: 2).pixels,
                                   "the background came from the BMP, not from the HD picture")

        // The real window, with the same skin: the pattern is the background wherever no later
        // operation lands on it, and the enlargement of what `compose` drew everywhere else.
        let state = Self.sampleMainState()
        let real = ClassicMainWindow.drawing(skin, state)
        let realRenderer = ClassicHDRenderer()
        XCTAssertTrue(realRenderer.render(real, skin: skin, identity: 1).full)
        XCTAssertEqual(realRenderer.pixels.count, 4 * 550 * 232)

        // Which operation last covers each skin pixel: the background, a sprite, the visualiser's
        // picture or a point of the clock. `destination` is the rectangle the operation draws over.
        var last = [Int](repeating: -1, count: 275 * 116)
        var backgroundIndex = -1
        for (index, op) in real.ops.enumerated() {
            guard let rect = op.destination else { continue }
            if case let .copy(sheet, source, x, y) = op, sheet == .main, source == window,
                x == 0, y == 0 {
                backgroundIndex = index
            }
            for y in max(0, rect.y) ..< min(116, rect.y + rect.height) {
                for x in max(0, rect.x) ..< min(275, rect.x + rect.width) {
                    last[y * 275 + x] = index
                }
            }
        }
        XCTAssertGreaterThan(backgroundIndex, -1, "the window records no MAIN background")
        var realExpected = Self.expanded(ClassicMainWindow.compose(skin, state), by: 2).pixels
        var backgroundPixels = 0
        for y in 0 ..< 116 {
            for x in 0 ..< 275 where last[y * 275 + x] == backgroundIndex {
                backgroundPixels += 1
                for row in 0 ..< 2 {
                    let square = ((y * 2 + row) * 550 + x * 2) * 4
                    for column in 0 ..< 2 {
                        let at = square + column * 4
                        let from = 4 * ((y * 2 + row) * pattern.width + x * 2 + column)
                        realExpected[at] = pattern.pixels[from]
                        realExpected[at + 1] = pattern.pixels[from + 1]
                        realExpected[at + 2] = pattern.pixels[from + 2]
                        realExpected[at + 3] = pattern.pixels[from + 3]
                    }
                }
            }
        }
        XCTAssertGreaterThan(backgroundPixels, 0, "no pixel of the window is the background")
        Self.assertSamePixels(realRenderer.pixels, realExpected,
                              "the real window over the HD MAIN picture")
    }

    // MARK: - The seeded sequences

    /// One step of one picture: the state changes, the drawing is made again, and the incremental
    /// render is compared with a whole render of a renderer that has never seen the drawing.
    ///
    /// The states are shared by the five pictures and walked in the order the pictures are listed,
    /// so one seed gives the same sequence of states at every density; each picture reads only its
    /// own state, so the five sequences stay independent. A step that changes the state without
    /// changing the picture — the same press twice, the same gain — must touch nothing, and a step
    /// that changes the size of the picture replays all of it and says why.
    private static func runSequences(steps: Int, densities: [Int], seed: UInt64,
                                     label: String) throws {
        var random = SeededRandom(seed: seed)
        for density in densities {
            // Every sheet has an HD picture at the density that is not its expansion, so every
            // `copy` reads the sheet at c, square by square.
            let base = try Self.positionalSkin(region: true)
            var hdSheets = [ClassicSheet: ClassicBitmap]()
            for (index, entry) in base.sheets.sorted(by: { $0.key.rawValue < $1.key.rawValue }).enumerated() {
                hdSheets[entry.key] = Self.pattern(entry.value.width * density,
                                                   entry.value.height * density, offset: 17 * index + 5)
            }
            let skin = Self.skin(base, density: density, hdSheets: hdSheets)
            var states = ClassicTestStates()
            for picture in ClassicTestPicture.allCases {
                let incremental = ClassicHDRenderer()
                let identity = 100 + picture.rawValue
                var before: [ClassicDrawOp]? = nil
                var width = 0
                var height = 0
                var partialChanges = 0
                for step in 0 ..< steps {
                    advance(&random, picture, &states)
                    let drawing = picture.drawing(skin, states)
                    let update = incremental.render(drawing, skin: skin, identity: identity)
                    let grew = drawing.width != width || drawing.height != height
                    width = drawing.width
                    height = drawing.height
                    if grew {
                        XCTAssertTrue(update.full,
                                      "\(label) \(picture) at \(density) step \(step): a new size")
                        XCTAssertEqual(update.fullReason,
                                       step == 0 ? "first render" : "new size")
                    } else {
                        XCTAssertFalse(update.full,
                                       "\(label) \(picture) at \(density) step \(step): a whole replay")
                    }
                    if let previous = before, previous == drawing.ops {
                        XCTAssertFalse(update.changed,
                                       "\(label) \(picture) at \(density) step \(step): the same drawing")
                        XCTAssertTrue(update.dirty.isEmpty,
                                      "\(label) \(picture) at \(density) step \(step): dirty rects")
                    } else {
                        XCTAssertTrue(update.changed,
                                      "\(label) \(picture) at \(density) step \(step): nothing changed")
                        if !update.full { partialChanges += 1 }
                        XCTAssertLessThanOrEqual(update.dirty.count, 16,
                                                 "\(label) \(picture) at \(density) step \(step)")
                    }
                    before = drawing.ops
                    // A renderer that has never seen the drawing replays all of it.
                    let fresh = ClassicHDRenderer()
                    let first = fresh.render(drawing, skin: skin, identity: identity)
                    XCTAssertTrue(first.full, "\(label) \(picture) at \(density) step \(step)")
                    Self.assertSamePixels(incremental.pixels, fresh.pixels,
                                          "\(label) \(picture) at \(density) step \(step)")

                    // Overlays and tiles: one 32 × 32 tile of the grid, its pre-overlay rows with
                    // the window's mask and a focus outline applied at the tile's origin, equals
                    // the same rectangle of the whole picture with the overlays applied to all of
                    // it.
                    var mask = [Bool](repeating: true, count: width * height)
                    for index in mask.indices where (index * 7 + step) % 11 == 0 { mask[index] = false }
                    let focus = ClassicRect(x: random.below(width), y: random.below(height),
                                            width: 1 + random.below(60), height: 1 + random.below(20))
                    let whole = ClassicBitmap(width: width * density, height: height * density,
                                              pixels: fresh.pixels)
                    let overlaid = ClassicFocus.outline(
                        ClassicShape.apply(mask, maskWidth: width, maskHeight: height, to: whole,
                                           density: density),
                        focus, density: density)
                    let tileX = random.below((width + 31) / 32) * 32
                    let tileY = random.below((height + 31) / 32) * 32
                    let tile = ClassicRect(x: tileX, y: tileY, width: min(32, width - tileX),
                                           height: min(32, height - tileY))
                    let rows = incremental.rows(tile)
                    let origin = (x: tile.x, y: tile.y)
                    let tilePicture = ClassicFocus.outline(
                        ClassicShape.apply(mask, maskWidth: width, maskHeight: height, to: rows,
                                           density: density, origin: origin),
                        focus, density: density, origin: origin)
                    let expected = try XCTUnwrap(overlaid.cropped(ClassicRect(
                        x: tile.x * density, y: tile.y * density,
                        width: tile.width * density, height: tile.height * density)))
                    Self.assertSamePixels(tilePicture.pixels, expected.pixels,
                                          "\(label) \(picture) at \(density) step \(step): tile \(tile)")
                }
                // The mutations of each form change what that form draws: most steps are partial
                // replays of a changed drawing, not repeats or whole replays.
                XCTAssertGreaterThan(partialChanges, steps / 3,
                                     "\(label) \(picture) at \(density): too few partial replays")
            }
        }
    }

    // MARK: - Review fixes (Codex, stage 4)

    /// A drawing of 40 × 30 skin pixels: a black background, then one 1 × 1 fill per rectangle.
    private static func fills(_ rects: [ClassicRect], colour: ClassicRGBA) -> ClassicDrawing {
        ClassicDrawing(width: 40, height: 30,
                       ops: [.fill(ClassicRect(x: 0, y: 0, width: 40, height: 30), .opaqueBlack)]
                           + rects.map { .fill($0, colour) },
                       bitmap: ClassicBitmap(width: 40, height: 30,
                                             pixels: [UInt8](repeating: 0, count: 4 * 40 * 30)))
    }

    /// More than 16 rectangles merge into their exact bounding box; 16 stay apart; an operation
    /// that changes but keeps its destination is replayed once.
    func testTheDirtyRectanglesMergeAndAreKeptOnce() throws {
        let skin = Self.skin(ClassicSkin.builtIn, density: 2)
        let red = ClassicRGBA(red: 255, green: 0, blue: 0, alpha: 255)
        let blue = ClassicRGBA(red: 0, green: 0, blue: 255, alpha: 255)
        func dots(_ count: Int) -> [ClassicRect] {
            (0 ..< count).map { ClassicRect(x: 1 + 2 * $0, y: 3 + $0, width: 1, height: 1) }
        }

        // 17 fills change colour: 17 rectangles, each once, merged into one.
        var renderer = ClassicHDRenderer()
        XCTAssertTrue(renderer.render(Self.fills(dots(17), colour: red), skin: skin,
                                      identity: 1).full)
        var next = Self.fills(dots(17), colour: blue)
        var update = renderer.render(next, skin: skin, identity: 1)
        XCTAssertFalse(update.full)
        XCTAssertEqual(update.dirty, [ClassicRect(x: 1, y: 3, width: 33, height: 17)])
        Self.assertSamePixels(renderer.pixels, Self.whole(next, skin: skin), "17 merged")

        // 16 stay apart, in the order of the operations, each once.
        renderer = ClassicHDRenderer()
        XCTAssertTrue(renderer.render(Self.fills(dots(16), colour: red), skin: skin,
                                      identity: 1).full)
        next = Self.fills(dots(16), colour: blue)
        update = renderer.render(next, skin: skin, identity: 1)
        XCTAssertEqual(update.dirty, dots(16))
        Self.assertSamePixels(renderer.pixels, Self.whole(next, skin: skin), "16 apart")
    }

    /// A partial replay gives what a fresh renderer gives even when the drawing does not start by
    /// covering the window: the rectangle is emptied first.
    func testAPartialReplayWithoutABackground() throws {
        let skin = Self.skin(ClassicSkin.builtIn, density: 3)
        let red = ClassicRGBA(red: 255, green: 0, blue: 0, alpha: 255)
        let bitmap = ClassicBitmap(width: 10, height: 10,
                                   pixels: [UInt8](repeating: 0, count: 4 * 100))
        let square = ClassicDrawing(width: 10, height: 10,
                                    ops: [.fill(ClassicRect(x: 2, y: 3, width: 2, height: 2), red)],
                                    bitmap: bitmap)
        let nothing = ClassicDrawing(width: 10, height: 10, ops: [], bitmap: bitmap)
        let renderer = ClassicHDRenderer()
        XCTAssertTrue(renderer.render(square, skin: skin, identity: 1).full)
        let update = renderer.render(nothing, skin: skin, identity: 1)
        XCTAssertTrue(update.changed)
        XCTAssertFalse(update.full)
        XCTAssertEqual(update.dirty, [ClassicRect(x: 2, y: 3, width: 2, height: 2)])
        Self.assertSamePixels(renderer.pixels, Self.whole(nothing, skin: skin),
                              "the red square was left behind")
        XCTAssertTrue(renderer.pixels.allSatisfy { $0 == 0 })
    }

    /// The focus outline over a picture whose c × c squares are not uniform — every sub-pixel its
    /// own colour and alpha — inverts the RGB of each sub-pixel of a chosen square on its own, and
    /// keeps each alpha, at an odd origin, at 2, 3 and 8.
    func testTheFocusOutlineOverADetailedPicture() throws {
        for c in [2, 3, 8] {
            let columns = 23
            let rows = 17
            var pixels = [UInt8]()
            for y in 0 ..< rows * c {
                for x in 0 ..< columns * c {
                    pixels.append(UInt8((x * 37 + y * 11 + 5) % 256))
                    pixels.append(UInt8((x * 7 + y * 53 + 9) % 256))
                    pixels.append(UInt8((x * x + y * 3) % 256))
                    pixels.append(UInt8((x * 13 + y * 29 + 1) % 256))
                }
            }
            let picture = ClassicBitmap(width: columns * c, height: rows * c, pixels: pixels)
            // Not uniform: the first two sub-pixels of the first square differ in every byte.
            XCTAssertNotEqual(Array(pixels[0 ..< 4]), Array(pixels[4 ..< 8]))
            let origin = (x: 5, y: 7)
            // A rect that starts left of the picture and ends inside it.
            let rect = ClassicRect(x: 3, y: 9, width: 14, height: 11)
            var expected = pixels
            for py in 0 ..< rows * c {
                for px in 0 ..< columns * c {
                    let x = origin.x + px / c
                    let y = origin.y + py / c
                    guard x >= rect.x, x < rect.x + rect.width, y >= rect.y,
                          y < rect.y + rect.height else { continue }
                    guard x == rect.x || x == rect.x + rect.width - 1 || y == rect.y
                        || y == rect.y + rect.height - 1 else { continue }
                    guard (x + y) % 2 == 0 else { continue }
                    let at = 4 * (py * columns * c + px)
                    expected[at] = 255 - pixels[at]
                    expected[at + 1] = 255 - pixels[at + 1]
                    expected[at + 2] = 255 - pixels[at + 2]
                }
            }
            XCTAssertNotEqual(expected, pixels, "the rect chose no dot")
            let outlined = ClassicFocus.outline(picture, rect, density: c, origin: origin)
            Self.assertSamePixels(outlined.pixels, expected,
                                  "the outline at \(c) is not each sub-pixel inverted")
        }
    }

    /// Rectangles, origins and sources far out of any picture clip to nothing, or to the part
    /// they share with it, without an overflow.
    func testExtremeRectanglesDoNotOverflow() throws {
        let skin = Self.skin(ClassicSkin.builtIn, density: 2)
        let drawing = ClassicMainWindow.drawing(skin, Self.sampleMainState())
        let renderer = ClassicHDRenderer()
        XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)

        // rows(): wholly outside, then from column 10 to the end of the window.
        XCTAssertTrue(renderer.rows(ClassicRect(x: Int.max, y: 0, width: 1, height: 1))
            .pixels.isEmpty)
        XCTAssertTrue(renderer.rows(ClassicRect(x: Int.min, y: 0, width: 1, height: 1))
            .pixels.isEmpty)
        let tail = renderer.rows(ClassicRect(x: 10, y: 0, width: Int.max, height: Int.max))
        let expectedTail = renderer.rows(ClassicRect(x: 10, y: 0, width: drawing.width - 10,
                                                     height: drawing.height))
        XCTAssertEqual(tail.width, (drawing.width - 10) * 2)
        Self.assertSameBitmaps(tail, expectedTail, "the tail of the window")

        // intersecting and enclosing.
        let window = ClassicRect(x: 0, y: 0, width: 275, height: 116)
        XCTAssertNil(ClassicRect(x: Int.max, y: 0, width: Int.max, height: 1).intersecting(window))
        XCTAssertEqual(ClassicRect(x: 10, y: 5, width: Int.max, height: Int.max)
            .intersecting(window), ClassicRect(x: 10, y: 5, width: 265, height: 111))
        XCTAssertEqual(ClassicRect(x: Int.min, y: 0, width: Int.max, height: 1)
            .enclosing(ClassicRect(x: Int.max - 1, y: 0, width: 1, height: 1)).width, Int.max)

        // A copy whose source or destination is past Int.max draws nothing and traps nothing.
        let far: [ClassicDrawOp] = [
            .copy(sheet: .main, source: ClassicRect(x: Int.max, y: 0, width: 5, height: 5),
                  x: 0, y: 0),
            .copy(sheet: .main, source: ClassicRect(x: 0, y: Int.max - 1, width: 5, height: 5),
                  x: 3, y: 3),
            .copy(sheet: .main, source: ClassicRect(x: 0, y: 0, width: Int.max, height: 2),
                  x: Int.min, y: 0),
            .copy(sheet: .main, source: ClassicRect(x: 0, y: 0, width: 4, height: 4),
                  x: Int.max - 1, y: Int.max - 1),
            .fill(ClassicRect(x: Int.min, y: Int.min, width: Int.max, height: Int.max), .opaqueBlack),
            .points(bounds: ClassicRect(x: Int.max - 2, y: 0, width: Int.max, height: 1),
                    [ClassicDrawPoint(x: Int.max - 1, y: 0, colour: .opaqueBlack)]),
        ]
        let extreme = ClassicDrawing(width: drawing.width, height: drawing.height,
                                     ops: drawing.ops + far, bitmap: drawing.bitmap)
        let update = renderer.render(extreme, skin: skin, identity: 1)
        XCTAssertFalse(update.full)
        Self.assertSamePixels(renderer.pixels, Self.whole(drawing, skin: skin),
                              "an operation out of every picture drew something")
    }

    /// The overlays at extreme origins and sizes clip to nothing or to what they share with the
    /// picture, without an overflow; a mask of the wrong length leaves the picture as it is.
    func testTheOverlaysAtExtremeOriginsDoNotOverflow() throws {
        let picture = ClassicBitmap(width: 4, height: 4, pixels: (0 ..< 64).map { UInt8($0 * 3) })
        // The outline: the picture outside the rect, and a parity whose sum would overflow.
        XCTAssertEqual(ClassicFocus.outline(picture, ClassicRect(x: 0, y: 0, width: 3, height: 3),
                                            density: 2, origin: (Int.max, 0)), picture)
        let parity = ClassicFocus.outline(picture, ClassicRect(x: Int.max - 1, y: 2, width: 1,
                                                               height: 1),
                                          density: 2, origin: (Int.max - 1, 2))
        // (Int.max - 1) + 2 is even: the first square is inverted, alpha kept.
        XCTAssertEqual(parity.pixels[0], 255 - picture.pixels[0])
        XCTAssertEqual(parity.pixels[3], picture.pixels[3])
        XCTAssertEqual(Array(parity.pixels[8 ..< 16]), Array(picture.pixels[8 ..< 16]))
        let wide = ClassicFocus.outline(picture, ClassicRect(x: 1, y: 0, width: Int.max,
                                                             height: Int.max),
                                        density: 1, origin: (0, 0))
        // Its left edge is column 1, its top edge row 0; (1, 0) is odd, (2, 0) is even.
        XCTAssertEqual(wide.pixels[4], picture.pixels[4])
        XCTAssertEqual(wide.pixels[8], 255 - picture.pixels[8])

        // The mask.
        let mask = [Bool](repeating: false, count: 16)
        XCTAssertEqual(ClassicShape.apply(mask, maskWidth: 4, maskHeight: 4, to: picture,
                                          density: 1, origin: (Int.max, 0)), picture)
        XCTAssertEqual(ClassicShape.apply([false, false], maskWidth: Int.max, maskHeight: 3,
                                          to: picture, density: 1, origin: (0, 2)), picture)
        let shifted = ClassicShape.apply(mask, maskWidth: 4, maskHeight: 4, to: picture,
                                         density: 1, origin: (Int.min, Int.min))
        XCTAssertEqual(shifted, picture)
        // A mask shorter than its size leaves the picture as `apply(_:to:)` does.
        let pair = ClassicBitmap(width: 2, height: 1, pixels: [1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(ClassicShape.apply([false], to: pair), pair)
        XCTAssertEqual(ClassicShape.apply([false], maskWidth: 2, maskHeight: 1, to: pair), pair)

        // The visualiser placed past Int.max, or half of it times 2.
        let dot = ClassicBitmap(width: 1, height: 1, pixels: [9, 9, 9, 255])
        XCTAssertEqual(ClassicVisualiser.place(dot, on: picture, x: Int.max / 2 + 1, y: 0,
                                               density: 2), picture)
        XCTAssertEqual(ClassicVisualiser.place(dot, on: picture, x: Int.min, y: Int.min,
                                               density: 2), picture)
        // And a picture that hangs over the last cut skin pixel: a 3 × 3 destination at 2.
        let three = ClassicBitmap(width: 3, height: 3, pixels: [UInt8](repeating: 0, count: 36))
        let placed = ClassicVisualiser.place(dot, on: three, x: 1, y: 1, density: 2)
        XCTAssertEqual(placed.pixels[4 * (2 * 3 + 2)], 9, "the cut last pixel is covered")
    }

    // MARK: - Tiles written where the caller wants them (B2)

    /// rows(_:into:) writes exactly what rows(_:) gives, into the caller's storage, and nothing at
    /// all into storage too small or for a rectangle outside the window; the overlays drawn in
    /// place give exactly what the bitmap ones give.
    func testATileWrittenInPlaceEqualsTheCopy() throws {
        let base = try Self.positionalSkin(region: true)
        var hdSheets = [ClassicSheet: ClassicBitmap]()
        for (index, entry) in base.sheets.sorted(by: { $0.key.rawValue < $1.key.rawValue })
            .enumerated() {
            hdSheets[entry.key] = Self.pattern(entry.value.width * 3, entry.value.height * 3,
                                               offset: 11 * index + 2)
        }
        let skin = Self.skin(base, density: 3, hdSheets: hdSheets)
        let drawing = ClassicMainWindow.drawing(skin, Self.sampleMainState())
        let renderer = ClassicHDRenderer()
        XCTAssertTrue(renderer.render(drawing, skin: skin, identity: 1).full)
        var mask = try XCTUnwrap(ClassicShape.mask(skin, .normal))
        for index in mask.indices where index % 5 == 0 { mask[index] = false }
        let focus = ClassicRect(x: 20, y: 40, width: 50, height: 20)
        let small = ClassicVisualiser.render(skin.visualizer, mode: .spectrum,
                                             bands: (0 ..< 19).map { Float($0) / 19 },
                                             peaks: (0 ..< 19).map { Float($0) / 19 },
                                             samples: (0 ..< 76).map { Float(sin(Double($0))) })

        for tile in [ClassicRect(x: 0, y: 0, width: 32, height: 32),
                     ClassicRect(x: 256, y: 96, width: 32, height: 32),      // cut at the edges
                     ClassicRect(x: 24, y: 43, width: 76, height: 16),       // the visualiser
                     ClassicRect(x: -5, y: 100, width: 20, height: 40)] {
            let copy = renderer.rows(tile)
            let size = try XCTUnwrap(renderer.rowsSize(tile))
            XCTAssertEqual(size.width, copy.width)
            XCTAssertEqual(size.height, copy.height)
            var data = Data(count: 4 * size.width * size.height)
            let written = data.withUnsafeMutableBytes { renderer.rows(tile, into: $0) }
            XCTAssertEqual(written?.width, copy.width)
            XCTAssertEqual(Array(data), copy.pixels, "\(tile): rows(into:) is not rows")

            // withRows reads the same pixels where they lie, row by row at its own stride.
            let read = renderer.withRows(tile) { pixels, rowBytes, size -> [UInt8] in
                var out: [UInt8] = []
                for row in 0 ..< size.height {
                    let start = pixels + row * rowBytes
                    out += UnsafeRawBufferPointer(start: start, count: 4 * size.width)
                }
                XCTAssertGreaterThanOrEqual(rowBytes, 4 * size.width)
                return out
            }
            XCTAssertEqual(read, copy.pixels, "\(tile): withRows is not rows")

            let origin = (x: max(tile.x, 0), y: max(tile.y, 0))
            let expected = ClassicFocus.outline(
                ClassicShape.apply(mask, maskWidth: 275, maskHeight: 116,
                                   to: ClassicVisualiser.place(small, on: copy, x: 0, y: 0,
                                                               density: 3),
                                   density: 3, origin: origin),
                focus, density: 3, origin: origin)
            data.withUnsafeMutableBytes { bytes in
                ClassicVisualiser.place(small, on: bytes, width: size.width, height: size.height,
                                        x: 0, y: 0, density: 3)
                ClassicShape.apply(mask, maskWidth: 275, maskHeight: 116, to: bytes,
                                   width: size.width, height: size.height, density: 3,
                                   origin: origin)
                ClassicFocus.outline(bytes, width: size.width, height: size.height, focus,
                                     density: 3, origin: origin)
            }
            XCTAssertEqual(Array(data), expected.pixels, "\(tile): the overlays in place differ")
        }

        // One allocation for the one size and density; every byte rows copied is counted.
        XCTAssertEqual(renderer.bufferAllocations, 1)
        let copied = renderer.rowsBytes
        _ = renderer.rows(ClassicRect(x: 0, y: 0, width: 2, height: 1))
        XCTAssertEqual(renderer.rowsBytes, copied + 4 * 6 * 3)

        // Storage too small, and a rectangle outside the window: nothing is written.
        var short = Data(repeating: 7, count: 10)
        XCTAssertNil(short.withUnsafeMutableBytes {
            renderer.rows(ClassicRect(x: 0, y: 0, width: 32, height: 32), into: $0)
        })
        XCTAssertEqual(Array(short), [UInt8](repeating: 7, count: 10))
        XCTAssertNil(renderer.rowsSize(ClassicRect(x: 300, y: 0, width: 5, height: 5)))
        var called = false
        XCTAssertNil(renderer.withRows(ClassicRect(x: 300, y: 0, width: 5, height: 5)) { _, _, _ in
            called = true
        })
        XCTAssertFalse(called, "withRows calls nothing for a rectangle outside the window")
        XCTAssertEqual(renderer.rowsBytes, copied + 4 * 6 * 3, "withRows copies nothing")
        short.withUnsafeMutableBytes { bytes in
            ClassicFocus.outline(bytes, width: 32, height: 32, focus, density: 3)
            ClassicShape.apply(mask, maskWidth: 275, maskHeight: 116, to: bytes, width: 32,
                               height: 32, density: 3)
            ClassicVisualiser.place(small, on: bytes, width: 32, height: 32, x: 0, y: 0)
        }
        XCTAssertEqual(Array(short), [UInt8](repeating: 7, count: 10))
    }

    // MARK: - The fixtures (recopied from ClassicReferenceTests, private to that file)

    /// The four skins of the reference tests.
    private static func referenceSkins() throws -> [(String, ClassicSkin)] {
        let positional = try positionalSkin(region: true)
        let short = try shortSkin()
        return [("builtin", ClassicSkin.builtIn), ("positional", positional),
                ("short", short), ("short+standins", short.withStandIns())]
    }

    /// The size of every sheet so that every sprite of the catalogue fits.
    private static let sheetSizes: [(ClassicSheet, width: Int, height: Int)] = [
        (.balance, 47, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 56, 24),
        (.numbers, 90, 13), (.numsEx, 108, 13), (.playpaus, 48, 9), (.pledit, 280, 186),
        (.eqEx, 275, 56), (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 75, 85),
        (.titlebar, 344, 86), (.volume, 68, 433), (.text, 155, 18),
    ]

    /// A sheet whose pixels encode their position and their sheet.
    private static func positionalSheet(_ index: Int, width: Int, height: Int) -> Data {
        var rows = [[UInt8]]()
        for y in 0 ..< height {
            var row = [UInt8]()
            for x in 0 ..< width {
                let blue = UInt8(truncatingIfNeeded: 16 * index + (x >> 8) + 4 * (y >> 8))
                row += [blue, UInt8(truncatingIfNeeded: y), UInt8(truncatingIfNeeded: x)]
            }
            rows.append(row)
        }
        return bmp24(width: width, height: height, rows: rows)
    }

    private static let regionText = """
    [Normal]
    NumPoints=8
    PointList=0,3 3,0 272,0 275,3 275,113 272,116 3,116 0,113
    [WindowShade]
    NumPoints=6
    PointList=1,0 274,0 274,12 270,14 5,14 1,12
    [Equalizer]
    NumPoints=8
    PointList=0,0 275,0 275,100 260,116 15,116 0,100 0,50 0,0
    [EqualizerWS]
    NumPoints=4
    PointList=2,0 273,0 273,14 2,14

    """

    private static func positionalSkin(region: Bool) throws -> ClassicSkin {
        var files = [String: Data]()
        for (index, entry) in sheetSizes.enumerated() {
            files[entry.0.fileName] = positionalSheet(index, width: entry.width, height: entry.height)
        }
        if region { files["REGION.TXT"] = Data(regionText.utf8) }
        return try ClassicSkin.parse(ClassicMemorySource(files: files))
    }

    /// Sheets too short for some sprites (PLAYPAUS 42 × 9, TEXT 155 × 10, CBUTTONS 100 × 36,
    /// PLEDIT 200 × 120, EQMAIN 275 × 200), others missing (NUMS_EX, BALANCE, EQ_EX, SHUFREP).
    private static func shortSkin() throws -> ClassicSkin {
        let short: [ClassicSheet: (Int, Int)] = [
            .playpaus: (42, 9), .text: (155, 10), .cbuttons: (100, 36), .pledit: (200, 120),
            .eqmain: (275, 200),
        ]
        let missing: Set<ClassicSheet> = [.numsEx, .balance, .eqEx, .shufrep]
        var files = [String: Data]()
        for (index, entry) in sheetSizes.enumerated() where !missing.contains(entry.0) {
            let size = short[entry.0] ?? (entry.width, entry.height)
            files[entry.0.fileName] = positionalSheet(index, width: size.0, height: size.1)
        }
        return try ClassicSkin.parse(ClassicMemorySource(files: files))
    }

    /// A 24-bit BMP, rows given top-down as blue, green, red.
    private static func bmp24(width: Int, height: Int, rows: [[UInt8]]) -> Data {
        func u16(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)] }
        func u32(_ value: Int) -> [UInt8] {
            [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF),
             UInt8((value >> 24) & 0xFF)]
        }
        var out = [UInt8]([0x42, 0x4D]) + u32(0) + u32(0) + u32(54)
        out += u32(40) + u32(width) + u32(height) + u16(1) + u16(24) + u32(0) + u32(0)
        out += u32(0) + u32(0) + u32(0) + u32(0)
        let rowBytes = ((24 * width + 31) / 32) * 4
        for row in rows.reversed() {
            out += row
            out += [UInt8](repeating: 0, count: rowBytes - row.count)
        }
        return Data(out)
    }

    private static func mainStates() -> [(String, ClassicMainState)] {
        var stopped = ClassicMainState()
        stopped.ticker = "TuneMender"

        var playing = ClassicMainState()
        playing.transport = .playing
        playing.elapsed = 83.4
        playing.duration = 245
        playing.kbps = 320
        playing.khz = 44
        playing.channels = 2
        playing.volume = 0.6
        playing.balance = -0.3
        playing.shuffle = true
        playing.repeating = true
        playing.equaliserShown = true
        playing.playlistShown = true
        playing.ticker = "Harbour Lights - The Long Evening (Remastered 2026) *** "
        playing.tickerStep = 7

        var pausedShown = playing
        pausedShown.transport = .paused
        pausedShown.tickerStep = 8
        var pausedHidden = playing
        pausedHidden.transport = .paused
        pausedHidden.tickerStep = 4

        var remaining = playing
        remaining.showsRemaining = true
        remaining.channels = 1
        remaining.kbps = 1411
        remaining.khz = 192

        var pressed = playing
        pressed.pressed = .play
        pressed.focused = false

        var titlePressed = playing
        titlePressed.pressed = .close

        var dragging = playing
        dragging.dragging = (control: .volume, value: 0.25)
        var draggingBalance = playing
        draggingBalance.dragging = (control: .balance, value: 0.8)
        var draggingPosition = playing
        draggingPosition.dragging = (control: .position, value: 0.5)

        var unknown = playing
        unknown.duration = nil
        unknown.kbps = nil
        unknown.khz = nil
        unknown.channels = nil
        unknown.ticker = "\u{e9} \u{fc} \u{f1} \u{6771}\u{4eac} \u{266a}"

        return [("stopped", stopped), ("playing", playing), ("paused-shown", pausedShown),
                ("paused-hidden", pausedHidden), ("remaining", remaining), ("pressed", pressed),
                ("title-pressed", titlePressed), ("drag-volume", dragging),
                ("drag-balance", draggingBalance), ("drag-position", draggingPosition),
                ("unknown", unknown)]
    }

    private static func equaliserStates() -> [(String, ClassicEqualiserState)] {
        let plain = ClassicEqualiserState()
        var set = ClassicEqualiserState()
        set.on = true
        set.auto = true
        set.preamp = 0.7
        set.bands = [0, 0.1, 0.3, 0.45, 0.5, 0.55, 0.7, 0.9, 1, 0.65]
        set.pressed = .presets
        var dragging = set
        dragging.pressed = nil
        dragging.dragging = .band(3)
        dragging.focused = false
        var shaded = ClassicEqualiserState()
        shaded.shaded = true
        shaded.volume = 0.4
        shaded.balance = 0.5
        var shadedPressed = shaded
        shadedPressed.pressed = .shade
        shadedPressed.dragging = .shadeVolume
        return [("plain", plain), ("set", set), ("dragging", dragging), ("shaded", shaded),
                ("shadedPressed", shadedPressed)]
    }

    private static func playlistStates() -> [(String, ClassicPlaylistState)] {
        let plain = ClassicPlaylistState()
        var large = ClassicPlaylistState()
        large.size = ClassicPlaylistSize(widthSteps: 3, heightSteps: 5)
        large.scroll = 0.4
        large.pressed = .add
        var unfocused = large
        unfocused.focused = false
        unfocused.pressed = .scrollBar
        unfocused.scroll = 1
        var shaded = ClassicPlaylistState()
        shaded.shaded = true
        shaded.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 0)
        shaded.stripTitle = "12. HARBOUR LIGHTS - THE LONG EVENING"
        shaded.stripTime = "4:05"
        var shadedPressed = shaded
        shadedPressed.pressed = .close
        return [("plain", plain), ("large", large), ("unfocused", unfocused), ("shaded", shaded),
                ("shadedPressed", shadedPressed)]
    }

    private static func bands(_ count: Int) -> [Float] {
        (0 ..< count).map { Float(($0 * 37 + 11) % 100) / 100 }
    }

    private static func samples(_ count: Int) -> [Float] {
        (0 ..< count).map { Float(sin(Double($0) * 0.37)) }
    }

    // MARK: - The fixtures of this file

    /// The main state every test below draws: playing, with the clock, the ticker, both sliders and
    /// the extended digits, so the record holds a sprite of every sheet the window uses.
    private static func sampleMainState() -> ClassicMainState {
        var state = ClassicMainState()
        state.transport = .playing
        state.elapsed = 83.4
        state.duration = 245
        state.kbps = 320
        state.khz = 44
        state.channels = 2
        state.volume = 0.6
        state.balance = -0.3
        state.shuffle = true
        state.repeating = true
        state.equaliserShown = true
        state.playlistShown = true
        state.ticker = "Harbour Lights - The Long Evening (Remastered 2026) *** "
        state.tickerStep = 7
        return state
    }

    /// The same skin at `density`, with the HD pictures `hdSheets` holds. `prepared` (A6) builds a
    /// skin this way; here the test builds it, so it chooses the pictures and the density.
    private static func skin(_ base: ClassicSkin, density: Int,
                             hdSheets: [ClassicSheet: ClassicBitmap] = [:]) -> ClassicSkin {
        ClassicSkin(sheets: base.sheets, playlist: base.playlist, visualizer: base.visualizer,
                    regions: base.regions, report: base.report, hd: base.hd, density: density,
                    hdSheets: hdSheets)
    }

    /// The same, with one sheet left out altogether: a sprite of it is then skipped, as it is in a
    /// skin whose file did not decode.
    private static func skin(_ base: ClassicSkin, density: Int, omitting sheet: ClassicSheet)
        -> ClassicSkin {
        var sheets = base.sheets
        sheets[sheet] = nil
        let reduced = ClassicSkin(sheets: sheets, playlist: base.playlist, visualizer: base.visualizer,
                                  regions: base.regions, report: base.report, hd: base.hd, density: 1,
                                  hdSheets: [:])
        return skin(reduced, density: density)
    }

    /// A skin at `density` whose every sheet has its HD picture: the nearest expansion of the 1×
    /// sheet, which is what a preparation that resampled nothing would hand over.
    private static func everySheetExpanded(_ base: ClassicSkin, _ density: Int) throws
        -> ClassicSkin {
        var hd = [ClassicSheet: ClassicBitmap]()
        for (sheet, bitmap) in base.sheets {
            guard bitmap.width > 0, bitmap.height > 0 else { continue }
            hd[sheet] = try ClassicHD.expand(bitmap, by: density)
        }
        return skin(base, density: density, hdSheets: hd)
    }

    /// One drawing of each of the five pictures the app keeps a renderer for, in states that use
    /// every kind of operation: a sprite, a tile, the curve's points, the small visualiser's
    /// picture.
    private static func sampleDrawings(_ skin: ClassicSkin) -> [(String, ClassicDrawing)] {
        var playlist = ClassicPlaylistState()
        playlist.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 1)
        playlist.scroll = 0.4
        playlist.pressed = .add
        var equaliser = ClassicEqualiserState()
        equaliser.on = true
        equaliser.preamp = 0.7
        equaliser.bands = [0, 0.1, 0.3, 0.45, 0.5, 0.55, 0.7, 0.9, 1, 0.65]
        equaliser.pressed = .presets
        let small = ClassicVisualiser.renderSmall(skin.visualizer, mode: .spectrum,
                                                  bands: bands(19), samples: samples(38))
        return [("main", ClassicMainWindow.drawing(skin, sampleMainState())),
                ("shade", ClassicMainShade.drawing(skin, sampleMainState(), small: small)),
                ("equaliser", ClassicEqualiserWindow.drawing(skin, equaliser)),
                ("playlist", ClassicPlaylistWindow.drawing(skin, playlist)),
                ("menu", ClassicPlaylistWindow.menuDrawing(skin, .remove, highlighted: .crop))]
    }

    /// The picture the operations of `ops` draw over a black window of `width` × `height`, made
    /// here with the canvas of A7 — the same blit, the same clips and the same order as the
    /// composers, so the test is not comparing the renderer with itself.
    private static func composed(_ skin: ClassicSkin, width: Int = 275, height: Int = 116,
                                 ops: [ClassicDrawOp]) -> ClassicBitmap {
        var canvas = ClassicCanvas(width: width, height: height, opaque: true)
        for op in ops {
            switch op {
            case let .fill(rect, colour):
                for y in rect.y ..< rect.y + rect.height {
                    for x in rect.x ..< rect.x + rect.width {
                        canvas.writePixel(x: x, y: y, colour: colour)
                    }
                }
            case let .copy(sheet, source, x, y):
                guard let bitmap = skin.sheets[sheet] else { continue }
                canvas.blit(bitmap, source: source, destinationX: x, destinationY: y)
            case let .picture(picture, x, y):
                for row in 0 ..< picture.height {
                    for column in 0 ..< picture.width {
                        guard let pixel = picture.pixel(x: column, y: row) else { continue }
                        // All four bytes, alpha included: the renderer copies a picture that is not
                        // a sheet as it is, and so does the blit `compose` made.
                        canvas.writePixel(x: x + column, y: y + row,
                                          colour: ClassicRGBA(red: pixel.red, green: pixel.green,
                                                              blue: pixel.blue, alpha: pixel.alpha))
                    }
                }
            case let .points(_, drawn):
                for point in drawn {
                    canvas.writePixel(x: point.x, y: point.y, colour: point.colour)
                }
            }
        }
        return canvas.bitmap()
    }

    /// The nearest expansion, written out here rather than taken from `ClassicHD.expand`: every
    /// pixel of `base` a c × c square.
    private static func expanded(_ base: ClassicBitmap, by c: Int) -> ClassicBitmap {
        precondition((1 ... 8).contains(c))
        var pixels = [UInt8]()
        pixels.reserveCapacity(4 * base.width * c * base.height * c)
        for y in 0 ..< base.height * c {
            for x in 0 ..< base.width * c {
                let from = 4 * ((y / c) * base.width + x / c)
                pixels.append(contentsOf: base.pixels[from ..< from + 4])
            }
        }
        return ClassicBitmap(width: base.width * c, height: base.height * c, pixels: pixels)
    }

    /// A picture of `width × height` whose pixel (x, y) is a pattern of its own: every byte depends
    /// on the pixel and on its place, so a picture that is not the expansion of a BMP is never
    /// mistaken for one. Every value stays within 0…255.
    private static func pattern(_ width: Int, _ height: Int, offset: Int) -> ClassicBitmap {
        var pixels = [UInt8]()
        pixels.reserveCapacity(4 * width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                pixels.append(UInt8(truncatingIfNeeded: (x * 37 + y * 11 + offset) % 251))
                pixels.append(UInt8(truncatingIfNeeded: (x * 7 + y * 53 + offset * 3) % 251))
                pixels.append(UInt8(truncatingIfNeeded: (x * x + y * y + offset) % 251))
                pixels.append(255)
            }
        }
        return ClassicBitmap(width: width, height: height, pixels: pixels)
    }

    /// The picture a renderer that has never seen `drawing` gives: a whole replay, and the bytes of
    /// the buffer.
    private static func whole(_ drawing: ClassicDrawing, skin: ClassicSkin) -> [UInt8] {
        let renderer = ClassicHDRenderer()
        _ = renderer.render(drawing, skin: skin, identity: 999)
        return renderer.pixels
    }

    /// The address of the renderer's buffer, as a number. Read inside one closure: a reference to
    /// `pixels` kept between two renders would let copy-on-write move the buffer, and the test
    /// would compare an address the renderer no longer holds.
    private static func bufferAddress(of renderer: ClassicHDRenderer) -> UInt {
        renderer.pixels.withUnsafeBufferPointer { pointer -> UInt in
            guard let base = pointer.baseAddress else { return 0 }
            return UInt(bitPattern: UnsafeRawPointer(base))
        }
    }

    /// The first byte at which `before` and `after` differ outside every rectangle of `dirty` —
    /// the rectangles are in skin pixels — or nil when they are the same there.
    private static func firstDifferenceOutside(_ before: [UInt8], _ after: [UInt8], width: Int,
                                               height: Int, density c: Int,
                                               dirty: [ClassicRect]) -> Int? {
        precondition(before.count == after.count)
        var kept = [Bool](repeating: false, count: width * height)
        for rect in dirty {
            for y in max(0, rect.y) ..< min(height, rect.y + rect.height) {
                for x in max(0, rect.x) ..< min(width, rect.x + rect.width) {
                    kept[y * width + x] = true
                }
            }
        }
        let stride = width * c
        for y in 0 ..< height {
            for x in 0 ..< width where !kept[y * width + x] {
                for row in 0 ..< c {
                    let base = ((y * c + row) * stride + x * c) * 4
                    for column in 0 ..< c {
                        let at = base + column * 4
                        if before[at] != after[at] || before[at + 1] != after[at + 1]
                            || before[at + 2] != after[at + 2]
                            || before[at + 3] != after[at + 3] {
                            return at
                        }
                    }
                }
            }
        }
        return nil
    }

    /// The first operation of a drawing must clear the whole window, so that a replay of any part
    /// of it starts from the window's own background rather than from what was there before.
    private static func assertClearsTheWholeWindow(_ drawing: ClassicDrawing, opaque: Bool,
                                                   _ message: String) {
        guard let first = drawing.ops.first else {
            XCTFail("\(message) records nothing")
            return
        }
        guard case let .fill(rect, colour) = first else {
            XCTFail("\(message) does not start with a fill")
            return
        }
        XCTAssertEqual(rect, ClassicRect(x: 0, y: 0, width: drawing.width, height: drawing.height),
                       message)
        XCTAssertEqual(colour, opaque ? ClassicRGBA.opaqueBlack : ClassicRGBA.transparent, message)
    }

    /// Two byte buffers are the same, or the first difference is named. `XCTAssertEqual` would
    /// print both buffers on failure — a megabyte of numbers here — so the big comparisons of this
    /// file go through this, and the small ones through `XCTAssertEqual`.
    private static func assertSamePixels(_ left: [UInt8], _ right: [UInt8], _ message: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        if left.count != right.count {
            XCTFail("\(message): \(left.count) bytes against \(right.count)",
                    file: file, line: line)
            return
        }
        // memcmp first: the byte-by-byte walk, slow in a debug build, runs only to name a failure.
        guard !sameBytes(left, right) else { return }
        for index in 0 ..< left.count where left[index] != right[index] {
            XCTFail("\(message): byte \(index) is \(left[index]) against \(right[index])",
                    file: file, line: line)
            return
        }
    }

    private static func sameBytes(_ left: [UInt8], _ right: [UInt8]) -> Bool {
        left.count == right.count && left.withUnsafeBytes { a in
            right.withUnsafeBytes { b in
                a.count == 0 || memcmp(a.baseAddress!, b.baseAddress!, a.count) == 0
            }
        }
    }

    /// Two pictures are the same, or their size and the first differing pixel are named.
    private static func assertSameBitmaps(_ left: ClassicBitmap, _ right: ClassicBitmap,
                                          _ message: String, file: StaticString = #filePath,
                                          line: UInt = #line) {
        if left.width != right.width || left.height != right.height {
            XCTFail("\(message): \(left.width) × \(left.height) against "
                + "\(right.width) × \(right.height)", file: file, line: line)
            return
        }
        assertSamePixels(left.pixels, right.pixels, message, file: file, line: line)
    }

    /// Two byte buffers differ somewhere: at least one byte, or one length.
    private static func assertDifferentPixels(_ left: [UInt8], _ right: [UInt8], _ message: String,
                                              file: StaticString = #filePath,
                                              line: UInt = #line) {
        if !sameBytes(left, right) { return }
        XCTFail(message, file: file, line: line)
    }
}

// MARK: - The seeded generator

/// A deterministic generator, SplitMix64: the same seed gives the same sequence on every run and
/// on every machine, so a failure names a step and not a coin toss.
private struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 … bound − 1.
    mutating func below(_ bound: Int) -> Int {
        precondition(bound > 0)
        return Int(next() % UInt64(bound))
    }

    /// 0 … 1, in two to the fifty-third steps.
    mutating func fraction() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }
}

// MARK: - The five pictures and their states

/// The five pictures the app keeps a renderer for (A7): the main window, its shaded form, the
/// equaliser, the playlist frame and the playlist's menu.
private enum ClassicTestPicture: Int, CaseIterable {
    case main = 0, mainShade, equaliser, equaliserShade, playlist, playlistShade, menu

    /// The state of the picture, changed one step at a time by `advance`. The equaliser and the
    /// playlist have one renderer for both forms, as the app has: `flipped` draws the other form
    /// for one step, a new size and so a whole replay, and the step after it comes back.
    func drawing(_ skin: ClassicSkin, _ states: ClassicTestStates) -> ClassicDrawing {
        switch self {
        case .main: return ClassicMainWindow.drawing(skin, states.main)
        case .mainShade:
            let small = ClassicVisualiser.renderSmall(
                skin.visualizer, mode: states.smallMode, bands: Self.bands(states.bands),
                samples: Self.samples(ClassicVisualiser.smallSize.width))
            return ClassicMainShade.drawing(skin, states.mainShade, small: small)
        case .equaliser:
            var state = states.equaliser
            state.shaded = states.flipped
            return ClassicEqualiserWindow.drawing(skin, state)
        case .equaliserShade:
            var state = states.equaliserShade
            state.shaded = !states.flipped
            return ClassicEqualiserWindow.drawing(skin, state)
        case .playlist:
            var state = states.playlist
            state.shaded = states.flipped
            return ClassicPlaylistWindow.drawing(skin, state)
        case .playlistShade:
            var state = states.playlistShade
            state.shaded = !states.flipped
            return ClassicPlaylistWindow.drawing(skin, state)
        case .menu:
            return ClassicPlaylistWindow.menuDrawing(skin, states.menu,
                                                     highlighted: states.highlighted)
        }
    }

    private static func bands(_ count: Int) -> [Float] {
        (0 ..< count).map { Float(($0 * 37 + 11) % 100) / 100 }
    }

    private static func samples(_ count: Int) -> [Float] {
        (0 ..< count).map { Float(sin(Double($0) * 0.37)) }
    }
}

/// The states the seeded sequences walk through. Every picture has its own, and a step changes
/// only the one the picture reads, so the five sequences are independent.
private struct ClassicTestStates {
    var main = ClassicMainState()
    var mainShade = ClassicMainState()
    var equaliser = ClassicEqualiserState()
    var equaliserShade = ClassicEqualiserState()
    var playlist = ClassicPlaylistState()
    var playlistShade = ClassicPlaylistState()
    /// The equaliser or the playlist drawn in its other form for one step.
    var flipped = false
    var menu = ClassicPlaylistMenu.allCases[0]
    var highlighted: ClassicPlaylistMenuItem? = nil
    var bands = 19
    var smallMode = ClassicVisualiserMode.spectrum

    init() {
        main.transport = .playing
        main.elapsed = 12
        main.duration = 245
        main.kbps = 320
        main.khz = 44
        main.channels = 2
        main.ticker = "Harbour Lights - The Long Evening (Remastered 2026) *** "
        playlist.size = ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
        playlist.scroll = 0.3
        equaliser.on = true
        equaliser.preamp = 0.6
        mainShade = main
        equaliserShade = equaliser
        equaliserShade.volume = 0.7
        equaliserShade.balance = -0.2
        playlistShade = playlist
        playlistShade.stripTitle = "12. HARBOUR LIGHTS"
        playlistShade.stripTime = "4:05"
    }
}

/// One step of one picture: a state change of the kind the app makes — a digit, a slider, a press,
/// a blink, a gain, a menu item under the pointer.
private func advance(_ random: inout SeededRandom, _ picture: ClassicTestPicture,
                     _ states: inout ClassicTestStates) {
    // The controls each form draws pressed or dragged.
    let mainControls = ClassicMainControl.allCases
    let shadeControls: [ClassicMainControl] = [.options, .minimise, .shade, .close, .position,
                                               .previous, .play, .pause, .stop, .next, .eject]
    let equaliserControls: [ClassicEqualiserControl] = [.titleBar, .shade, .close, .on, .auto,
                                                        .presets, .preamp, .band(0), .band(4),
                                                        .band(9)]
    let equaliserShadeControls: [ClassicEqualiserControl] = [.titleBar, .shade, .close,
                                                             .shadeVolume, .shadeBalance]
    let playlistControls: [ClassicPlaylistControl] = [.titleBar, .shade, .close, .scrollBar,
                                                      .resize, .add, .remove, .select, .misc,
                                                      .list, .previous, .play, .pause, .stop,
                                                      .next, .eject, .rows]
    let playlistShadeControls: [ClassicPlaylistControl] = [.titleBar, .shade, .close, .resize]
    func one<T>(_ values: [T]) -> T { values[random.below(values.count)] }
    // About one step in 25 draws the equaliser or the playlist in its other form.
    switch picture {
    case .equaliser, .equaliserShade, .playlist, .playlistShade:
        states.flipped = random.below(25) == 0
    default:
        states.flipped = false
    }

    switch picture {
    case .main:
        switch random.below(9) {
        case 0:
            states.main.elapsed += Double(random.below(3)) + random.fraction()
        case 1:
            states.main.tickerStep = random.below(48)
        case 2:
            states.main.volume = Double(random.below(101)) / 100
        case 3:
            states.main.balance = (Double(random.below(201)) - 100) / 100
        case 4:
            states.main.pressed = random.below(2) == 0 ? nil : one(mainControls)
        case 5:
            states.main.dragging = random.below(2) == 0
                ? nil : (control: one([.position, .volume, .balance]),
                         value: Double(random.below(101)) / 100)
        case 6:
            // The pause blink: the digits come and go with the ticker step.
            states.main.transport = states.main.transport == .paused ? .playing : .paused
        case 7:
            states.main.elapsed = Double(random.below(600))
        default:
            states.main.ticker = random.below(2) == 0
                ? "TuneMender" : "Harbour Lights - The Long Evening"
        }
    case .mainShade:
        // What the shade draws: its buttons, the position, the time and its blink, the small
        // visualiser.
        switch random.below(8) {
        case 0:
            states.mainShade.elapsed += Double(random.below(3)) + random.fraction()
        case 1:
            states.mainShade.tickerStep = random.below(48)
        case 2:
            states.mainShade.transport = one([.playing, .paused, .stopped])
        case 3:
            states.mainShade.pressed = random.below(2) == 0 ? nil : one(shadeControls)
        case 4:
            states.mainShade.dragging = random.below(2) == 0
                ? nil : (control: .position, value: Double(random.below(101)) / 100)
        case 5:
            states.mainShade.focused.toggle()
        case 6:
            states.mainShade.showsRemaining.toggle()
        default:
            if random.below(2) == 0 {
                states.bands = random.below(2) == 0 ? 19 : ClassicVisualiser.thinBars
            } else {
                states.smallMode = one(ClassicVisualiserMode.allCases)
            }
        }
    case .equaliser:
        switch random.below(7) {
        case 0:
            let band = random.below(states.equaliser.bands.count)
            states.equaliser.bands[band] = Double(random.below(101)) / 100
        case 1:
            states.equaliser.preamp = Double(random.below(101)) / 100
        case 2:
            states.equaliser.pressed = random.below(2) == 0 ? nil : one(equaliserControls)
        case 3:
            states.equaliser.dragging = random.below(2) == 0
                ? nil : one([.preamp, .band(random.below(states.equaliser.bands.count))])
        case 4:
            states.equaliser.auto.toggle()
        case 5:
            states.equaliser.focused.toggle()
        default:
            states.equaliser.on.toggle()
        }
    case .equaliserShade:
        // What the shade draws: its volume and balance sliders, its buttons, its focus.
        switch random.below(5) {
        case 0:
            states.equaliserShade.volume = Double(random.below(101)) / 100
        case 1:
            states.equaliserShade.balance = (Double(random.below(201)) - 100) / 100
        case 2:
            states.equaliserShade.pressed = random.below(2) == 0 ? nil
                : one(equaliserShadeControls)
        case 3:
            states.equaliserShade.dragging = random.below(2) == 0 ? nil
                : one([.shadeVolume, .shadeBalance])
        default:
            states.equaliserShade.focused.toggle()
        }
    case .playlist:
        switch random.below(5) {
        case 0:
            states.playlist.scroll = Double(random.below(101)) / 100
        case 1:
            states.playlist.pressed = random.below(2) == 0 ? nil : one(playlistControls)
        case 2:
            states.playlist.size = ClassicPlaylistSize(
                widthSteps: random.below(3), heightSteps: random.below(3))
        case 3:
            states.playlist.focused.toggle()
        default:
            states.playlist.scroll = random.below(2) == 0 ? 0 : 1
        }
    case .playlistShade:
        // What the shade draws: its width, its buttons, its focus, the title and the time.
        switch random.below(5) {
        case 0:
            states.playlistShade.size = ClassicPlaylistSize(
                widthSteps: random.below(3), heightSteps: states.playlistShade.size.heightSteps)
        case 1:
            states.playlistShade.pressed = random.below(2) == 0 ? nil : one(playlistShadeControls)
        case 2:
            states.playlistShade.focused.toggle()
        case 3:
            states.playlistShade.stripTitle = one(["", "12. HARBOUR LIGHTS",
                                                   "3. A TITLE FAR TOO LONG FOR THE SHADE STRIP"])
        default:
            states.playlistShade.stripTime = one(["", "4:05", "12:34", "-0:07"])
        }
    case .menu:
        switch random.below(4) {
        case 0:
            states.menu = ClassicPlaylistMenu.allCases[random.below(ClassicPlaylistMenu.allCases.count)]
            states.highlighted = nil
        case 1:
            let items = states.menu.items
            states.highlighted = random.below(2) == 0 ? nil
                : items[random.below(items.count)]
        case 2:
            states.highlighted = nil
        default:
            let items = states.menu.items
            states.highlighted = items[random.below(items.count)]
        }
    }
}