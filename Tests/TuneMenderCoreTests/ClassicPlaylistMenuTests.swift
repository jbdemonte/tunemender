import Foundation
import XCTest
@testable import TuneMenderCore

// The menus of the playlist's bottom buttons (tasks/083, part A1) and the queue's arrange (A2).
// The positional-skin helpers are copied from ClassicPlaylistWindowTests.swift, proven there.

// MARK: - A minimal BMP writer (copied from ClassicPlaylistWindowTests.swift)

/// Builds 24-bit BMP files in memory: BITMAPINFOHEADER (40 bytes), rows stored bottom-up and
/// padded to 4 bytes, pixels blue, green, red in the file — the order the decoder expects, so the
/// red, green and blue given here are the ones that come out.
private struct BMP24 {
    /// `rows` are given top-down, each holding width × 3 bytes (blue, green, red); the builder
    /// stores them bottom-up.
    static func build(width: Int, height: Int, rows: [[UInt8]]) -> Data {
        var out = Data()
        out += Data([0x42, 0x4D])                       // "BM"
        out += u32(0)                                  // file size, ignored
        out += u32(0)                                  // reserved
        out += u32(54)                                 // pixel data starts after the 54-byte header
        // BITMAPINFOHEADER, 40 bytes.
        out += u32(40)                                 // header size
        out += i32(Int32(width))
        out += i32(Int32(height))                      // positive: rows stored bottom-up
        out += u16(1)                                  // planes
        out += u16(24)                                 // bits per pixel
        out += u32(0)                                  // BI_RGB
        out += u32(0)                                  // image size, ignored
        out += i32(0)                                  // x resolution
        out += i32(0)                                  // y resolution
        out += u32(0)                                  // colours used
        out += u32(0)                                  // important colours
        let rowBytes = ((24 * width + 31) / 32) * 4
        for row in rows.reversed() {
            out += Data(row)
            if row.count < rowBytes {
                out += Data([UInt8](repeating: 0, count: rowBytes - row.count))
            }
        }
        return out
    }

    // MARK: Little-endian writers

    static func u16(_ value: UInt16) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)])
    }

    static func i32(_ value: Int32) -> Data { u32(UInt32(bitPattern: value)) }

    static func u32(_ value: UInt32) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
              UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }
}

// MARK: - The sheets (sizes and blues copied from ClassicPlaylistWindowTests.swift)

/// The file sizes of every sheet at the size of its largest sprite extent, so that every sprite
/// fits: the largest x + width and the largest y + height of the sprites of the sheet in
/// ClassicSpriteCatalog. PLEDIT is 280 × 186 because of PLAYLIST_REMOVE_MISC (y 168 + 18); its
/// largest x extent is PLAYLIST_LIST_BAR (250 + 3), so 280 is enough.
private let sheetSizes: [(ClassicSheet, width: Int, height: Int)] = [
    (.balance, 47, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 56, 24),
    (.numbers, 90, 13), (.numsEx, 108, 13), (.playpaus, 48, 9), (.pledit, 280, 186),
    (.eqEx, 275, 56), (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 75, 85),
    (.titlebar, 344, 86), (.volume, 68, 433), (.text, 155, 18),
]

/// The blue constant of each sheet in the positional encoding below. The menus read only
/// PLEDIT (47), so every pixel of a composed menu carries blue 47 wherever a sprite landed, and
/// the other sheets' blues never appear.
private let sheetBlues: [ClassicSheet: UInt8] = [
    .balance: 40, .cbuttons: 41, .main: 42, .monoster: 43, .numbers: 44, .numsEx: 45,
    .playpaus: 46, .pledit: 47, .eqEx: 48, .eqmain: 49, .posbar: 50, .shufrep: 51,
    .titlebar: 52, .volume: 53, .text: 54,
]

/// A sheet whose pixels encode their own position: a pixel read back from a source (x, y) of the
/// sheet is then (x, y, blue, 255), which tells exactly which sheet and which source pixel landed
/// at a destination. Remember the wrap: red = x & 0xFF and green = y & 0xFF, so a source y of 300
/// reads as 44.
private func positionalSheet(_ sheet: ClassicSheet) throws -> Data {
    let entry = try XCTUnwrap(sheetSizes.first(where: { $0.0 == sheet }), "no size for \(sheet)")
    let blue = try XCTUnwrap(sheetBlues[sheet], "no blue for \(sheet)")
    return BMP24.build(width: entry.width, height: entry.height,
                       rows: positionalRows(width: entry.width, height: entry.height, blue: blue))
}

/// Every sheet positional, except `overrides` (replaced by the data given) and `missing`
/// (removed). `overrides` may also carry a sheet of a different size.
private func positionalSkin(overrides: [(ClassicSheet, Data)] = [],
                            missing: [ClassicSheet] = []) throws -> ClassicSkin {
    var files = [String: Data]()
    for entry in sheetSizes {
        files[entry.0.fileName] = try positionalSheet(entry.0)
    }
    for (sheet, data) in overrides {
        files[sheet.fileName] = data
    }
    for sheet in missing {
        files[sheet.fileName] = nil
    }
    return try ClassicSkin.parse(ClassicMemorySource(files: files))
}

/// The rows of a positional sheet, top-down: blue = the constant, green = y & 0xFF, red =
/// x & 0xFF (the file stores blue, green, red).
private func positionalRows(width: Int, height: Int, blue: UInt8) -> [[UInt8]] {
    var rows = [[UInt8]]()
    rows.reserveCapacity(height)
    for y in 0 ..< height {
        var row = [UInt8](repeating: 0, count: 3 * width)
        for x in 0 ..< width {
            row[3 * x] = blue
            row[3 * x + 1] = UInt8(y & 0xFF)
            row[3 * x + 2] = UInt8(x & 0xFF)
        }
        rows.append(row)
    }
    return rows
}

/// The pixel of a bitmap as Ints: (red, green, blue, alpha).
private func pixel(_ bmp: ClassicBitmap, _ x: Int, _ y: Int) throws -> [Int] {
    let p = try XCTUnwrap(bmp.pixel(x: x, y: y), "no pixel at (\(x), \(y))")
    return [Int(p.red), Int(p.green), Int(p.blue), Int(p.alpha)]
}

/// The default playlist state, with the pieces a test wants changed.
private func playlistState(_ configure: (inout ClassicPlaylistState) -> Void = { _ in })
    -> ClassicPlaylistState {
    var s = ClassicPlaylistState()
    configure(&s)
    return s
}

final class ClassicPlaylistMenuTests: XCTestCase {

    // MARK: The item lists (A1)

    func testMenuItemsInOrder() {
        // The order of the reference, webamp revision 435cc18, top to bottom.
        XCTAssertEqual(ClassicPlaylistMenu.add.items, [.addURL, .addDirectory, .addFile])
        XCTAssertEqual(ClassicPlaylistMenu.remove.items,
                       [.removeMisc, .removeAll, .crop, .removeSelected])
        XCTAssertEqual(ClassicPlaylistMenu.select.items,
                       [.invertSelection, .selectZero, .selectAll])
        XCTAssertEqual(ClassicPlaylistMenu.misc.items, [.sortList, .fileInfo, .miscOptions])
        XCTAssertEqual(ClassicPlaylistMenu.list.items, [.newList, .saveList, .loadList])
        // The five menus hold every item exactly once.
        let menus = Set(ClassicPlaylistMenu.allCases)
        XCTAssertEqual(menus.count, ClassicPlaylistMenu.allCases.count)
        var seen = Set<ClassicPlaylistMenuItem>()
        for menu in ClassicPlaylistMenu.allCases {
            for item in menu.items {
                XCTAssertFalse(seen.contains(item), "\(item) is in two menus")
                seen.insert(item)
            }
        }
        XCTAssertEqual(seen, Set(ClassicPlaylistMenuItem.allCases))
    }

    func testMenuControlRoundTrip() {
        let expected: [(ClassicPlaylistMenu, ClassicPlaylistControl)] = [
            (.add, .add), (.remove, .remove), (.select, .select), (.misc, .misc), (.list, .list),
        ]
        for (menu, control) in expected {
            XCTAssertEqual(menu.control, control)
            XCTAssertEqual(ClassicPlaylistMenu(control: control), menu)
        }
        // Every other control has no menu.
        let others: [ClassicPlaylistControl] = [
            .titleBar, .shade, .close, .scrollBar, .resize,
            .previous, .play, .pause, .stop, .next, .eject, .rows,
        ]
        for control in others {
            XCTAssertNil(ClassicPlaylistMenu(control: control), "\(control) should have no menu")
        }
    }

    func testBarSprites() {
        XCTAssertEqual(ClassicPlaylistMenu.add.barSprite, "PLAYLIST_ADD_MENU_BAR")
        XCTAssertEqual(ClassicPlaylistMenu.remove.barSprite, "PLAYLIST_REMOVE_MENU_BAR")
        XCTAssertEqual(ClassicPlaylistMenu.select.barSprite, "PLAYLIST_SELECT_MENU_BAR")
        XCTAssertEqual(ClassicPlaylistMenu.misc.barSprite, "PLAYLIST_MISC_MENU_BAR")
        XCTAssertEqual(ClassicPlaylistMenu.list.barSprite, "PLAYLIST_LIST_BAR")
        // The five bars are five different sprites.
        let bars = Set(ClassicPlaylistMenu.allCases.map(\.barSprite))
        XCTAssertEqual(bars.count, ClassicPlaylistMenu.allCases.count)
    }

    // MARK: The sprite names (every one checked against the catalogue)

    func testEverySpriteNameExistsInTheCatalogue() {
        for menu in ClassicPlaylistMenu.allCases {
            XCTAssertNotNil(ClassicSpriteCatalog.sprite(menu.barSprite),
                            "no catalogue entry for \(menu.barSprite)")
            for item in menu.items {
                XCTAssertNotNil(ClassicSpriteCatalog.sprite(item.sprite),
                                "no catalogue entry for \(item.sprite)")
                XCTAssertNotNil(ClassicSpriteCatalog.sprite(item.selectedSprite),
                                "no catalogue entry for \(item.selectedSprite)")
            }
        }
        // The selected picture is the resting one plus the suffix, for every item.
        for item in ClassicPlaylistMenuItem.allCases {
            XCTAssertTrue(item.selectedSprite.hasSuffix("_SELECTED"))
            XCTAssertEqual(String(item.selectedSprite.dropLast("_SELECTED".count)), item.sprite)
        }
    }

    // MARK: The frames (A1)

    /// The five left edges at a width: add 14, remove 43, select 72, misc 101, list W − 44.
    private func menuLefts(_ width: Int) -> [ClassicPlaylistMenu: Int] {
        [.add: 14, .remove: 43, .select: 72, .misc: 101, .list: width - 44]
    }

    func testMenuFramesAtTheDefaultSize() throws {
        let state = playlistState()
        XCTAssertEqual(state.size.width, 275)
        XCTAssertEqual(state.size.height, 116)
        let lefts = menuLefts(275)
        for menu in ClassicPlaylistMenu.allCases {
            let left = try XCTUnwrap(lefts[menu])
            let count = menu.items.count
            // The whole menu: (L − 3, H − 12 − 18 n, 25, 18 n).
            XCTAssertEqual(ClassicPlaylistWindow.menuFrame(menu, state),
                           ClassicRect(x: left - 3, y: 116 - 12 - 18 * count,
                                       width: 25, height: 18 * count),
                           "menu frame of \(menu)")
            // Item i (0 = top): (L, H − 30 − (n − 1 − i) × 18, 22, 18).
            for (index, item) in menu.items.enumerated() {
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(item, in: menu, state),
                               ClassicRect(x: left, y: 116 - 30 - (count - 1 - index) * 18,
                                           width: 22, height: 18),
                               "item frame of \(item) in \(menu)")
            }
            // The frames named by hand, not only by the formula: the add menu (n = 3) sits at
            // x 11…35, y 50…104; its items at y 50, 68 and 86; the bar column at x 11…13.
            if menu == .add {
                XCTAssertEqual(ClassicPlaylistWindow.menuFrame(menu, state),
                               ClassicRect(x: 11, y: 50, width: 25, height: 54))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.addURL, in: menu, state),
                               ClassicRect(x: 14, y: 50, width: 22, height: 18))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.addDirectory, in: menu, state),
                               ClassicRect(x: 14, y: 68, width: 22, height: 18))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.addFile, in: menu, state),
                               ClassicRect(x: 14, y: 86, width: 22, height: 18))
            }
            // The remove menu has four items (n = 4): y 32, 50, 68 and 86 at x 43, the whole menu
            // at (40, 32, 25, 72).
            if menu == .remove {
                XCTAssertEqual(ClassicPlaylistWindow.menuFrame(menu, state),
                               ClassicRect(x: 40, y: 32, width: 25, height: 72))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.removeMisc, in: menu, state),
                               ClassicRect(x: 43, y: 32, width: 22, height: 18))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.removeAll, in: menu, state),
                               ClassicRect(x: 43, y: 50, width: 22, height: 18))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.crop, in: menu, state),
                               ClassicRect(x: 43, y: 68, width: 22, height: 18))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.removeSelected, in: menu, state),
                               ClassicRect(x: 43, y: 86, width: 22, height: 18))
            }
            // The list menu's left edge is W − 44 = 231: the whole menu at (228, 50, 25, 54),
            // its items at x 231.
            if menu == .list {
                XCTAssertEqual(ClassicPlaylistWindow.menuFrame(menu, state),
                               ClassicRect(x: 228, y: 50, width: 25, height: 54))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.newList, in: menu, state),
                               ClassicRect(x: 231, y: 50, width: 22, height: 18))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.saveList, in: menu, state),
                               ClassicRect(x: 231, y: 68, width: 22, height: 18))
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.loadList, in: menu, state),
                               ClassicRect(x: 231, y: 86, width: 22, height: 18))
            }
        }
        // An item of another menu has no frame.
        XCTAssertNil(ClassicPlaylistWindow.itemFrame(.addURL, in: .remove, state))
        XCTAssertNil(ClassicPlaylistWindow.itemFrame(.removeMisc, in: .add, state))
        XCTAssertNil(ClassicPlaylistWindow.itemFrame(.newList, in: .select, state))
    }

    func testMenuFramesAtWidthSteps2HeightSteps1() throws {
        // W = 275 + 50 = 325, H = 116 + 29 = 145.
        let state = playlistState { $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 1) }
        XCTAssertEqual(state.size.width, 325)
        XCTAssertEqual(state.size.height, 145)
        let lefts = menuLefts(325)
        for menu in ClassicPlaylistMenu.allCases {
            let left = try XCTUnwrap(lefts[menu])
            let count = menu.items.count
            XCTAssertEqual(ClassicPlaylistWindow.menuFrame(menu, state),
                           ClassicRect(x: left - 3, y: 145 - 12 - 18 * count,
                                       width: 25, height: 18 * count),
                           "menu frame of \(menu)")
            for (index, item) in menu.items.enumerated() {
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(item, in: menu, state),
                               ClassicRect(x: left, y: 145 - 30 - (count - 1 - index) * 18,
                                           width: 22, height: 18),
                               "item frame of \(item) in \(menu)")
            }
        }
        // The list menu's left edge moved with the width: 325 − 44 = 281, the whole menu at
        // (278, 145 − 12 − 54 = 79, 25, 54).
        XCTAssertEqual(ClassicPlaylistWindow.menuFrame(.list, state),
                       ClassicRect(x: 278, y: 79, width: 25, height: 54))
        XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.newList, in: .list, state),
                       ClassicRect(x: 281, y: 79, width: 22, height: 18))
        // The add menu did not: (11, 145 − 66 = 79, 25, 54), items at x 14, y 79, 97, 115.
        XCTAssertEqual(ClassicPlaylistWindow.menuFrame(.add, state),
                       ClassicRect(x: 11, y: 79, width: 25, height: 54))
        XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.addFile, in: .add, state),
                       ClassicRect(x: 14, y: 115, width: 22, height: 18))
        // The remove menu: (40, 145 − 12 − 72 = 61, 25, 72), items at x 43, y 61, 79, 97, 115.
        XCTAssertEqual(ClassicPlaylistWindow.menuFrame(.remove, state),
                       ClassicRect(x: 40, y: 61, width: 25, height: 72))
        XCTAssertEqual(ClassicPlaylistWindow.itemFrame(.removeSelected, in: .remove, state),
                       ClassicRect(x: 43, y: 115, width: 22, height: 18))
    }

    func testBottomItemIsTheButton() throws {
        // The last item of every menu lies exactly over its button, at both sizes.
        let sizes = [ClassicPlaylistSize(widthSteps: 0, heightSteps: 0),
                     ClassicPlaylistSize(widthSteps: 2, heightSteps: 1),
                     ClassicPlaylistSize(widthSteps: 7, heightSteps: 3)]
        for size in sizes {
            let state = playlistState { $0.size = size }
            for menu in ClassicPlaylistMenu.allCases {
                let last = try XCTUnwrap(menu.items.last)
                XCTAssertEqual(ClassicPlaylistWindow.itemFrame(last, in: menu, state),
                               ClassicPlaylistWindow.frame(of: menu.control, state),
                               "\(menu) bottom item vs its button at \(size.width) × \(size.height)")
                // The button's own frame: (L, H − 30, 22, 18).
                XCTAssertEqual(ClassicPlaylistWindow.frame(of: menu.control, state),
                               ClassicRect(x: menuLefts(size.width)[menu] ?? 0,
                                           y: size.height - 30, width: 22, height: 18))
            }
        }
    }

    func testMenusNilWhenShaded() throws {
        let state = playlistState { $0.shaded = true }
        for menu in ClassicPlaylistMenu.allCases {
            XCTAssertNil(ClassicPlaylistWindow.menuFrame(menu, state), "menuFrame of \(menu)")
            for item in menu.items {
                XCTAssertNil(ClassicPlaylistWindow.itemFrame(item, in: menu, state),
                             "itemFrame of \(item)")
            }
            // A point where the menu would be is nothing.
            let left = menuLefts(275)[menu] ?? 0
            XCTAssertNil(ClassicPlaylistWindow.menuItem(at: left + 5, 116 - 40, in: menu, state))
        }
    }

    // MARK: The hit test

    func testMenuItemAt() throws {
        let state = playlistState()
        for menu in ClassicPlaylistMenu.allCases {
            let left = try XCTUnwrap(menuLefts(275)[menu])
            let count = menu.items.count
            // A point in the middle of every item is that item.
            for (index, item) in menu.items.enumerated() {
                let x = left + 10
                let y = 116 - 30 - (count - 1 - index) * 18 + 9
                XCTAssertEqual(ClassicPlaylistWindow.menuItem(at: x, y, in: menu, state), item,
                               "point (\(x), \(y)) in \(menu)")
                // The item's own four corners are the item too.
                let top = 116 - 30 - (count - 1 - index) * 18
                for (px, py) in [(left, top), (left + 21, top), (left, top + 17), (left + 21, top + 17)] {
                    XCTAssertEqual(ClassicPlaylistWindow.menuItem(at: px, py, in: menu, state),
                                   item, "corner (\(px), \(py)) of \(item)")
                }
            }
            // The bar (x L − 3 … L − 1) is not an item, at any of its rows.
            for dy in [0, 9, 18 * count - 1] {
                XCTAssertNil(ClassicPlaylistWindow.menuItem(at: left - 3, 116 - 12 - 18 * count + dy,
                                                            in: menu, state),
                             "bar pixel of \(menu)")
                XCTAssertNil(ClassicPlaylistWindow.menuItem(at: left - 1, 116 - 12 - 18 * count + dy,
                                                            in: menu, state),
                             "bar pixel of \(menu)")
            }
            // Outside the menu: left of the bar, right of the items, above and below it.
            XCTAssertNil(ClassicPlaylistWindow.menuItem(at: left - 4, 116 - 40, in: menu, state))
            XCTAssertNil(ClassicPlaylistWindow.menuItem(at: left + 22, 116 - 40, in: menu, state))
            XCTAssertNil(ClassicPlaylistWindow.menuItem(at: left + 5, 116 - 12 - 18 * count - 1,
                                                        in: menu, state))
            XCTAssertNil(ClassicPlaylistWindow.menuItem(at: left + 5, 116 - 11, in: menu, state))
            // A point far from any menu is nothing.
            XCTAssertNil(ClassicPlaylistWindow.menuItem(at: 5, 5, in: menu, state))
            // The same in a wider frame, where only the list menu moved: its items are at
            // x 281 (W = 325, H = 145), the add menu still at x 14.
            let wide = playlistState { $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 1) }
            // y 90 is in the top item (y 79 … 96: H − 30 − 2 × 18).
            XCTAssertEqual(ClassicPlaylistWindow.menuItem(at: 290, 90, in: .list, wide), .newList)
            XCTAssertEqual(ClassicPlaylistWindow.menuItem(at: 20, 90, in: .add, wide), .addURL)
            XCTAssertEqual(ClassicPlaylistWindow.menuItem(at: 20, 100, in: .add, wide), .addDirectory)
            XCTAssertNil(ClassicPlaylistWindow.menuItem(at: 270, 90, in: .list, wide))
        }
    }

    // MARK: The composed menu

    func testComposeMenuSizeAndPixels() throws {
        let skin = try positionalSkin()
        // The add menu: 25 × 54. The bar PLAYLIST_ADD_MENU_BAR (48, 111) at (0, 0): (0, 0) reads
        // source (48, 111), (2, 53) its last pixel, source (50, 164).
        let add = ClassicPlaylistWindow.composeMenu(skin, .add, highlighted: nil)
        XCTAssertEqual(add.width, 25)
        XCTAssertEqual(add.height, 54)
        XCTAssertEqual(try pixel(add, 0, 0), [48, 111, 47, 255])
        XCTAssertEqual(try pixel(add, 2, 53), [50, 164, 47, 255])
        // Item 0, addURL (0, 111) at (3, 0): (3, 0) reads source (0, 111); (24, 17) its last
        // pixel, source (0 + 21, 111 + 17) = (21, 128).
        XCTAssertEqual(try pixel(add, 3, 0), [0, 111, 47, 255])
        XCTAssertEqual(try pixel(add, 24, 17), [21, 128, 47, 255])
        // Item 1, addDirectory (0, 130) at (3, 18): (3, 18) reads source (0, 130).
        XCTAssertEqual(try pixel(add, 3, 18), [0, 130, 47, 255])
        // Item 2, addFile (0, 149) at (3, 36): (3, 36) reads source (0, 149).
        XCTAssertEqual(try pixel(add, 3, 36), [0, 149, 47, 255])
        // Nothing was highlighted: the resting pictures, so the middle of item 0 is the resting
        // sprite's, not the selected one's.
        XCTAssertEqual(try pixel(add, 10, 5), [7, 116, 47, 255])

        // The remove menu: four items, 25 × 72. The bar PLAYLIST_REMOVE_MENU_BAR (100, 111) at
        // (0, 0): (0, 71) reads source (100, 182). Item 0, removeMisc (54, 168) at (3, 0):
        // (3, 0) reads source (54, 168); item 3, removeSelected (54, 149) at (3, 54): (3, 54)
        // reads source (54, 149).
        let remove = ClassicPlaylistWindow.composeMenu(skin, .remove, highlighted: nil)
        XCTAssertEqual(remove.width, 25)
        XCTAssertEqual(remove.height, 72)
        XCTAssertEqual(try pixel(remove, 0, 0), [100, 111, 47, 255])
        XCTAssertEqual(try pixel(remove, 2, 71), [102, 182, 47, 255])
        XCTAssertEqual(try pixel(remove, 3, 0), [54, 168, 47, 255])
        XCTAssertEqual(try pixel(remove, 3, 18), [54, 111, 47, 255])   // removeAll (54, 111)
        XCTAssertEqual(try pixel(remove, 3, 36), [54, 130, 47, 255])   // crop (54, 130)
        XCTAssertEqual(try pixel(remove, 3, 54), [54, 149, 47, 255])   // removeSelected (54, 149)

        // The list menu's bar is PLAYLIST_LIST_BAR (250, 111): (0, 0) reads source (250, 111).
        let list = ClassicPlaylistWindow.composeMenu(skin, .list, highlighted: nil)
        XCTAssertEqual(try pixel(list, 0, 0), [250, 111, 47, 255])
        // The select and misc bars: (150, 111) and (200, 111).
        let select = ClassicPlaylistWindow.composeMenu(skin, .select, highlighted: nil)
        XCTAssertEqual(try pixel(select, 0, 0), [150, 111, 47, 255])
        let misc = ClassicPlaylistWindow.composeMenu(skin, .misc, highlighted: nil)
        XCTAssertEqual(try pixel(misc, 0, 0), [200, 111, 47, 255])
    }

    func testComposeMenuHighlightedItem() throws {
        let skin = try positionalSkin()
        let add = ClassicPlaylistWindow.composeMenu(skin, .add, highlighted: .addDirectory)
        // The highlighted item is drawn in its `_SELECTED` picture: addDirectory's selected
        // sprite is PLAYLIST_ADD_DIR_SELECTED (23, 130) at (3, 18): (3, 18) reads source (23, 130),
        // (24, 35) its last pixel, source (23 + 21, 130 + 17) = (44, 147).
        XCTAssertEqual(try pixel(add, 3, 18), [23, 130, 47, 255])
        XCTAssertEqual(try pixel(add, 24, 35), [44, 147, 47, 255])
        // The other items keep their resting pictures: addURL (0, 111) at (3, 0) and addFile
        // (0, 149) at (3, 36).
        XCTAssertEqual(try pixel(add, 3, 0), [0, 111, 47, 255])
        XCTAssertEqual(try pixel(add, 3, 36), [0, 149, 47, 255])
        // The bar is unchanged.
        XCTAssertEqual(try pixel(add, 0, 0), [48, 111, 47, 255])
        // Highlighting an item of another menu changes nothing.
        let other = ClassicPlaylistWindow.composeMenu(skin, .add, highlighted: .newList)
        XCTAssertEqual(try pixel(other, 3, 18), [0, 130, 47, 255])
        // The highlighted item's own menu, highlighted in the remove menu: removeSelected's
        // selected sprite is PLAYLIST_REMOVE_SELECTED_SELECTED (77, 149) at (3, 54).
        let remove = ClassicPlaylistWindow.composeMenu(skin, .remove, highlighted: .removeSelected)
        XCTAssertEqual(try pixel(remove, 3, 54), [77, 149, 47, 255])
    }

    func testComposeMenuWithoutPledit() throws {
        // A skin without PLEDIT.BMP: every sprite is missing, so the whole menu is transparent,
        // at the right size.
        let skin = try positionalSkin(missing: [.pledit])
        for menu in ClassicPlaylistMenu.allCases {
            let bmp = ClassicPlaylistWindow.composeMenu(skin, menu, highlighted: menu.items.first)
            XCTAssertEqual(bmp.width, 25, "width of \(menu)")
            XCTAssertEqual(bmp.height, 18 * menu.items.count, "height of \(menu)")
            for y in 0 ..< bmp.height {
                for x in 0 ..< 25 {
                    let p = try XCTUnwrap(bmp.pixel(x: x, y: y), "no pixel at (\(x), \(y))")
                    XCTAssertEqual([Int(p.red), Int(p.green), Int(p.blue), Int(p.alpha)],
                                   [0, 0, 0, 0], "transparent pixel (\(x), \(y)) of \(menu)")
                }
            }
        }
    }

    func testComposeMenuWithAShortPleditSheet() throws {
        // A PLEDIT sheet too short for the menu sprites: the sprites that do not fit leave their
        // place transparent, the ones that fit still land. The sheet is 280 × 120: PLAYLIST_ADD_URL
        // (0, 111, 22, 18) does not fit (111 + 18 > 120), so the whole add menu is transparent;
        // the bar at y 111 + 54 does not fit either.
        let short = BMP24.build(width: 280, height: 120,
                                rows: positionalRows(width: 280, height: 120, blue: 47))
        let skin = try positionalSkin(overrides: [(.pledit, short)])
        let add = ClassicPlaylistWindow.composeMenu(skin, .add, highlighted: nil)
        XCTAssertEqual(add.width, 25)
        XCTAssertEqual(add.height, 54)
        for y in 0 ..< 54 {
            for x in 0 ..< 25 {
                let p = try XCTUnwrap(add.pixel(x: x, y: y), "no pixel at (\(x), \(y))")
                XCTAssertEqual([Int(p.red), Int(p.green), Int(p.blue), Int(p.alpha)],
                               [0, 0, 0, 0], "transparent pixel (\(x), \(y))")
            }
        }
        // A taller sheet, 280 × 150: the add bar (y 111 + 54 = 165) still does not fit, but
        // addURL (0, 111, 22, 18 → 129) and addDirectory (0, 130 → 148) do, and addFile
        // (0, 149 → 167) does not. So the bar is transparent, the first two items land, the last
        // is transparent.
        let taller = BMP24.build(width: 280, height: 150,
                                 rows: positionalRows(width: 280, height: 150, blue: 47))
        let skin2 = try positionalSkin(overrides: [(.pledit, taller)])
        let menu = ClassicPlaylistWindow.composeMenu(skin2, .add, highlighted: nil)
        XCTAssertEqual(try pixel(menu, 0, 0), [0, 0, 0, 0])          // the bar, y 111 + 54 > 150
        XCTAssertEqual(try pixel(menu, 3, 0), [0, 111, 47, 255])     // addURL (0, 111)
        XCTAssertEqual(try pixel(menu, 3, 18), [0, 130, 47, 255])    // addDirectory (0, 130)
        XCTAssertEqual(try pixel(menu, 3, 36), [0, 0, 0, 0])         // addFile, 149 + 18 > 150
    }

    // MARK: The built-in skin's menu items (stand-ins)

    /// Each item has its own word, the lit picture is the `_SELECTED` one, and
    /// PLAYLIST_REMOVE_SELECTED is a resting picture whatever its name ends with.
    func testStandInMenuWords() {
        for menu in ClassicPlaylistMenu.allCases {
            var words: [String] = []
            for item in menu.items {
                let resting = ClassicStandIn.menuItem(item.sprite)
                let lit = ClassicStandIn.menuItem(item.selectedSprite)
                XCTAssertEqual(resting?.lit, false, item.sprite)
                XCTAssertEqual(lit?.lit, true, item.selectedSprite)
                XCTAssertEqual(resting?.word, lit?.word, item.sprite)
                XCTAssertLessThanOrEqual(resting?.word.count ?? 99, 4, item.sprite)
                words.append(resting?.word ?? "")
            }
            XCTAssertEqual(Set(words).count, words.count, "words of \(menu): \(words)")
        }
        XCTAssertEqual(ClassicStandIn.menuItem("PLAYLIST_REMOVE_SELECTED")?.lit, false)
        for frame in ["PLAYLIST_TOP_LEFT_SELECTED", "PLAYLIST_ADD_MENU_BAR", "PLAYLIST_LIST_BAR",
                      "PLAYLIST_CLOSE_SELECTED", "PLAYLIST_TITLE_BAR_SELECTED"] {
            XCTAssertNil(ClassicStandIn.menuItem(frame), frame)
        }
    }

    /// In the built-in skin, the items of a menu are different pictures, and the lit one differs
    /// from its resting picture.
    func testStandInMenuItemsDiffer() {
        let skin = ClassicSkin.builtIn
        for menu in ClassicPlaylistMenu.allCases {
            let pictures: [[UInt8]] = menu.items.compactMap { item -> [UInt8]? in
                skin.bitmap(for: item.sprite)?.pixels
            }
            XCTAssertEqual(pictures.count, menu.items.count, "\(menu)")
            XCTAssertEqual(Set(pictures).count, pictures.count, "items of \(menu) look alike")
            for item in menu.items {
                XCTAssertNotEqual(skin.bitmap(for: item.sprite)?.pixels,
                                  skin.bitmap(for: item.selectedSprite)?.pixels, item.sprite)
            }
        }
    }
}
