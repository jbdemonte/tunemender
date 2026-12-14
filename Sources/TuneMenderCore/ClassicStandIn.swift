import Foundation

// The original TuneMender Classic sheets, drawn entirely by code: one palette, no picture file,
// nothing copied from a historical skin. Every sprite of `ClassicSpriteCatalog` is drawn at its
// catalogue rectangle, so `ClassicSpriteCatalog.fits` holds for all of them on the standard-size
// sheet and every sprite of 3 × 3 or more carries at least two colours (so a crop is never a
// single flat colour).

/// An RGB triplet, as the palette holds it.
private typealias RGB = (UInt8, UInt8, UInt8)

/// The palette of the stand-in sheets.
private enum Pal {
    static let face: RGB = (46, 50, 58)
    static let faceLight: RGB = (74, 80, 92)
    static let faceDark: RGB = (22, 24, 28)
    static let panel: RGB = (34, 37, 43)
    static let lcd: RGB = (10, 14, 14)
    static let lcdInk: RGB = (92, 242, 160)
    static let lcdDim: RGB = (30, 70, 52)
    static let accent: RGB = (8, 153, 168)
    static let accentLight: RGB = (120, 214, 222)
    static let ink: RGB = (216, 222, 230)
    static let inkDim: RGB = (120, 128, 140)
}

/// A 4 × 5 pixel font, one pixel of spacing right and below inside the 5 × 6 glyph cell. Five
/// strings of four characters per glyph: `#` lit, `.` dark. The letters are plain capitals — the
/// bitmap text of a Classic player is shown in capitals — and upper- and lower-case Latin letters
/// share a glyph. Å, Ö and Ä are their letter with a pixel above.
private let glyphFont: [Character: [String]] = [
    " ": ["....", "....", "....", "....", "...."],
    "a": [".##.", "#..#", "####", "#..#", "#..#"],
    "b": ["###.", "#..#", "###.", "#..#", "###."],
    "c": [".###", "#...", "#...", "#...", ".###"],
    "d": ["###.", "#..#", "#..#", "#..#", "###."],
    "e": ["####", "#...", "###.", "#...", "####"],
    "f": ["####", "#...", "###.", "#...", "#..."],
    "g": [".###", "#...", "#.##", "#..#", ".###"],
    "h": ["#..#", "#..#", "####", "#..#", "#..#"],
    "i": ["###.", ".#..", ".#..", ".#..", "###."],
    "j": ["...#", "...#", "...#", "#..#", ".##."],
    "k": ["#..#", "#.#.", "##..", "#.#.", "#..#"],
    "l": ["#...", "#...", "#...", "#...", "####"],
    "m": ["#..#", "####", "####", "#..#", "#..#"],
    "n": ["#..#", "##.#", "#.##", "#..#", "#..#"],
    "o": [".##.", "#..#", "#..#", "#..#", ".##."],
    "p": ["###.", "#..#", "###.", "#...", "#..."],
    "q": [".##.", "#..#", "#..#", "#.#.", ".#.#"],
    "r": ["###.", "#..#", "###.", "#.#.", "#..#"],
    "s": [".###", "#...", ".##.", "...#", "###."],
    "t": ["###.", ".#..", ".#..", ".#..", ".#.."],
    "u": ["#..#", "#..#", "#..#", "#..#", ".##."],
    "v": ["#..#", "#..#", "#..#", ".##.", ".##."],
    "w": ["#..#", "#..#", "####", "####", "#..#"],
    "x": ["#..#", ".##.", ".##.", ".##.", "#..#"],
    "y": ["#..#", "#..#", ".###", "...#", ".##."],
    "z": ["####", "..#.", ".#..", "#...", "####"],
    "0": [".##.", "#..#", "#..#", "#..#", ".##."],
    "1": [".#..", "##..", ".#..", ".#..", "###."],
    "2": [".##.", "#..#", "..#.", ".##.", "####"],
    "3": ["####", "...#", ".##.", "...#", "####"],
    "4": ["#..#", "#..#", "####", "...#", "...#"],
    "5": ["####", "#...", "####", "...#", "####"],
    "6": [".###", "#...", "####", "#..#", ".###"],
    "7": ["####", "...#", "..#.", ".##.", ".##."],
    "8": [".###", "#..#", ".###", "#..#", ".###"],
    "9": [".###", "#..#", ".###", "...#", "###."],
    "\"": ["#.#.", "#.#.", "....", "....", "...."],
    "@": [".###", "#..#", "#.##", "#.##", ".###"],
    "…": ["....", "....", "#.#.", "....", "...."],
    ".": ["....", "....", "....", "....", ".##."],
    ":": ["....", ".##.", "....", ".##.", "...."],
    "(": ["..#.", ".##.", ".##.", ".##.", "..#."],
    ")": [".##.", "..#.", "..#.", "..#.", ".##."],
    "-": ["....", "....", "####", "....", "...."],
    "'": [".#..", ".#..", "....", "....", "...."],
    "!": [".#..", ".#..", ".#..", "....", ".#.."],
    "_": ["....", "....", "....", "....", "####"],
    "+": ["....", ".##.", "####", ".##.", "...."],
    "\\": ["#...", ".#.", ".#.", ".#.", "...#"],
    "/": ["...#", "..#.", ".##.", "#...", "...."],
    "[": [".###", ".##.", ".##.", ".##.", ".###"],
    "]": ["###.", "..##", "..##", "..##", "###."],
    "^": [".##.", "####", "#..#", "....", "...."],
    "&": [".##.", "#..#", "####", "#..#", ".###"],
    "%": ["#..#", "...#", "..#.", "#...", "...."],
    ",": ["....", "....", "....", ".##.", ".##."],
    "=": ["....", "####", "....", "####", "...."],
    "$": [".###", "####", ".##.", "####", ".###"],
    "#": ["#..#", "####", "#..#", "####", "#..#"],
    "Å": [".#..", "####", "#..#", "####", "#..#"],
    "Ö": ["#..#", "....", "#..#", "#..#", ".###"],
    "Ä": ["#..#", "....", ".###", "#..#", ".###"],
    "å": [".#..", "....", "####", "#..#", ".##."],
    "ö": ["#..#", "....", "####", "#..#", ".###"],
    "ä": ["#..#", "....", ".###", "#..#", ".##."],
    "?": [".##.", "#..#", "..#.", "....", ".#."],
    "*": ["....", "#.#.", ".###", "#.#.", "...."],
    "<": ["...#", "..#.", ".##.", "..#.", "...#"],
    "{": [".###", ".##.", ".##.", ".##.", ".###"],
    ">": ["#...", ".#..", "..#.", ".#..", "#..."],
    "}": ["###.", "..##", "..##", "..##", "###."],
]

// MARK: - The drawing canvas

/// An RGBA sheet under construction: every pixel opaque, every primitive clipped to the sheet.
private final class StandInCanvas {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: 4 * width * height)
        for index in 0 ..< width * height {
            pixels[4 * index + 3] = 255
        }
    }

    func contains(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && y >= 0 && x < width && y < height
    }

    func set(_ x: Int, _ y: Int, _ colour: RGB) {
        guard contains(x, y) else { return }
        let at = 4 * (y * width + x)
        pixels[at] = colour.0
        pixels[at + 1] = colour.1
        pixels[at + 2] = colour.2
        pixels[at + 3] = 255
    }

    func fill(_ rect: ClassicRect, _ colour: RGB) {
        let x0 = max(0, rect.x), y0 = max(0, rect.y)
        let x1 = min(width, rect.x + rect.width), y1 = min(height, rect.y + rect.height)
        guard x0 < x1, y0 < y1 else { return }
        for y in y0 ..< y1 {
            for x in x0 ..< x1 {
                set(x, y, colour)
            }
        }
    }

    func frame(_ rect: ClassicRect, _ colour: RGB) {
        let x1 = rect.x + rect.width, y1 = rect.y + rect.height
        for x in rect.x ..< x1 { set(x, rect.y, colour); set(x, y1 - 1, colour) }
        for y in rect.y ..< y1 { set(rect.x, y, colour); set(x1 - 1, y, colour) }
    }

    /// Fills `face`, then a 1-pixel top and left edge in `faceLight` and bottom and right in
    /// `faceDark` when raised, swapped when not.
    func bevel(_ rect: ClassicRect, raised: Bool) {
        fill(rect, Pal.face)
        let light: RGB = raised ? Pal.faceLight : Pal.faceDark
        let dark: RGB = raised ? Pal.faceDark : Pal.faceLight
        let x1 = rect.x + rect.width, y1 = rect.y + rect.height
        for x in rect.x ..< x1 { set(x, rect.y, light); set(x, y1 - 1, dark) }
        for y in rect.y ..< y1 { set(rect.x, y, light); set(x1 - 1, y, dark) }
    }

    /// A word in the 4 × 5 font, centred in `rect`, one pixel of spacing between letters.
    func text(_ word: String, centredIn rect: ClassicRect, _ colour: RGB) {
        let letters = Array(word)
        let totalWidth = letters.count * 5 - 1
        var x = rect.x + (rect.width - totalWidth) / 2
        let y = rect.y + (rect.height - 5) / 2
        for letter in letters {
            drawGlyph(letter, atX: x, atY: y, colour: colour)
            x += 5
        }
    }

    func drawGlyph(_ character: Character, atX x: Int, atY y: Int, colour: RGB) {
        // Upper- and lower-case share a glyph: fall back to the lower-case form.
        var key = character
        if glyphFont[key] == nil, let lowered = character.lowercased().first {
            key = lowered
        }
        guard let rows = glyphFont[key] else { return }
        for (row, pattern) in rows.enumerated() {
            for (column, pixel) in Array(pattern).enumerated() where pixel == "#" {
                set(x + column, y + row, colour)
            }
        }
    }
}

// MARK: - ClassicStandIn

/// The original sheets drawn by code, the playlist style and the visualiser colours of the
/// built-in skin.
public enum ClassicStandIn {
    /// The historical size of each sheet, before the catalogue extent is taken into account.
    private static let historical: [ClassicSheet: (width: Int, height: Int)] = [
        .main: (275, 116), .cbuttons: (136, 36), .titlebar: (344, 87), .shufrep: (92, 85),
        .posbar: (307, 10), .volume: (68, 433), .balance: (68, 433), .monoster: (58, 24),
        .playpaus: (42, 9), .numbers: (99, 13), .numsEx: (108, 13), .text: (155, 18),
        .eqmain: (275, 315), .eqEx: (275, 56), .pledit: (280, 186),
    ]

    /// The size every sheet of a complete skin has: the larger, in each direction, of the
    /// historical size and the extent of the sheet's sprites in the catalogue. TEXT has no sprite:
    /// its size is the `ClassicGlyphs` grid, 31 columns × 3 rows of 5 × 6.
    public static func standardSize(of sheet: ClassicSheet) -> (width: Int, height: Int) {
        let history = historical[sheet] ?? (0, 0)
        if sheet == .text {
            return (ClassicGlyphs.width * 31, ClassicGlyphs.height * 3)
        }
        var extentWidth = 0
        var extentHeight = 0
        for sprite in ClassicSpriteCatalog.sprites(of: sheet) {
            extentWidth = max(extentWidth, sprite.source.x + sprite.source.width)
            extentHeight = max(extentHeight, sprite.source.y + sprite.source.height)
        }
        return (max(history.width, extentWidth), max(history.height, extentHeight))
    }

    /// The original sheet, at its standard size, fully opaque.
    public static func sheet(_ sheet: ClassicSheet) -> ClassicBitmap {
        let size = standardSize(of: sheet)
        let canvas = StandInCanvas(width: size.width, height: size.height)
        canvas.fill(ClassicRect(x: 0, y: 0, width: size.width, height: size.height),
                    sheet == .text || sheet == .numbers || sheet == .numsEx
                        || sheet == .monoster || sheet == .playpaus ? Pal.lcd : Pal.panel)
        if sheet == .text {
            textGrid(in: canvas)
        }
        for sprite in ClassicSpriteCatalog.sprites(of: sheet) {
            draw(sprite, in: canvas)
        }
        return ClassicBitmap(width: size.width, height: size.height, pixels: canvas.pixels)
    }

    /// The playlist style of the original skin.
    public static let playlist: ClassicPlaylistStyle = {
        var style = ClassicPlaylistStyle()
        style.normal = ClassicColor(red: Pal.lcdInk.0, green: Pal.lcdInk.1, blue: Pal.lcdInk.2)
        style.current = ClassicColor(red: Pal.ink.0, green: Pal.ink.1, blue: Pal.ink.2)
        style.normalBackground = ClassicColor(red: Pal.lcd.0, green: Pal.lcd.1, blue: Pal.lcd.2)
        style.selectedBackground = ClassicColor(red: 20, green: 60, blue: 70)
        style.font = nil
        return style
    }()

    /// The 24 visualiser colours of the original skin: 0 background, 1 grid dots, 2…17 the
    /// analyser rows top to bottom, 18…22 the oscilloscope, 23 the peaks.
    public static let visualizer: [ClassicColor] = {
        var colours = [ClassicColor]()
        colours.append(ClassicColor(red: Pal.lcd.0, green: Pal.lcd.1, blue: Pal.lcd.2))
        colours.append(ClassicColor(red: Pal.lcdDim.0, green: Pal.lcdDim.1, blue: Pal.lcdDim.2))
        // 2…17: a ramp from 120 240 200 (row 2, top) to 8 120 110 (row 17), 16 steps.
        for step in 0 ..< 16 {
            let t = Double(step) / 15.0
            colours.append(ClassicColor(
                red: UInt8(Double(120) + (Double(8) - Double(120)) * t),
                green: UInt8(Double(240) + (Double(120) - Double(240)) * t),
                blue: UInt8(Double(200) + (Double(110) - Double(200)) * t)))
        }
        // 18…22: accentLight to accent, 5 steps.
        for step in 0 ..< 5 {
            let t = Double(step) / 4.0
            colours.append(ClassicColor(
                red: UInt8(Double(Pal.accentLight.0) + (Double(Pal.accent.0) - Double(Pal.accentLight.0)) * t),
                green: UInt8(Double(Pal.accentLight.1) + (Double(Pal.accent.1) - Double(Pal.accentLight.1)) * t),
                blue: UInt8(Double(Pal.accentLight.2) + (Double(Pal.accent.2) - Double(Pal.accentLight.2)) * t)))
        }
        // 23: the peaks.
        colours.append(ClassicColor(red: Pal.ink.0, green: Pal.ink.1, blue: Pal.ink.2))
        return colours
    }()

    // MARK: The glyph grid (TEXT)

    private static func textGrid(in canvas: StandInCanvas) {
        for entry in glyphCells {
            guard let rows = glyphFont[entry.character] else { continue }
            let x = entry.column * ClassicGlyphs.width
            let y = entry.row * ClassicGlyphs.height
            for (row, pattern) in rows.enumerated() {
                for (column, pixel) in Array(pattern).enumerated() where pixel == "#" {
                    canvas.set(x + column, y + row, Pal.lcdInk)
                }
            }
        }
    }

    /// The characters the glyph table maps, one entry per distinct cell, probed through
    /// `ClassicGlyphs.cell(for:)` because the table itself is private. Two characters can share a
    /// cell (`<` and `{`, `>` and `}`); the first probed for a cell is the one drawn there.
    private static let glyphCells: [(character: Character, row: Int, column: Int)] = {
        var seen = Set<Int>()
        var result = [(character: Character, row: Int, column: Int)]()
        for character in probedCharacters {
            guard let cell = ClassicGlyphs.cell(for: character) else { continue }
            let key = cell.row * 100 + cell.column
            if seen.contains(key) { continue }
            seen.insert(key)
            result.append((character: character, row: cell.row, column: cell.column))
        }
        return result
    }()

    private static let probedCharacters: [Character] = {
        var characters = [Character]()
        for letter in "abcdefghijklmnopqrstuvwxyz" { characters.append(letter) }
        for digit in "0123456789" { characters.append(digit) }
        for symbol in Array("\"@….:()-'!_+\\/^[]^&%,$#=??*") { characters.append(symbol) }
        characters.append(contentsOf: Array("ÅÖÄåöä<{}>"))
        return characters
    }()

    // MARK: Sprites

    /// Whether a sprite is drawn pressed: its name ends in `_ACTIVE`, `_SELECTED`, `_DEPRESSED`
    /// or `_PRESSED`. The suffixes are matched exactly, never with `contains`: a name that merely
    /// carries one of these words inside it (a menu item such as `SELECT_ALL`, or `PLAYLIST_TOP_LEFT_SELECTED`'s
    /// frame neighbour) is not a pressed state.
    private static func isPressed(_ name: String) -> Bool {
        name.hasSuffix("_ACTIVE") || name.hasSuffix("_SELECTED")
            || name.hasSuffix("_DEPRESSED") || name.hasSuffix("_PRESSED")
    }

    /// Whether a sprite is an "on" toggle state: its name ends in `_SELECTED`. Not `contains`:
    /// `SELECT_ALL` and the like carry the word without being an "on" state.
    private static func isOn(_ name: String) -> Bool {
        name.hasSuffix("_SELECTED")
    }

    private static func draw(_ sprite: ClassicSprite, in canvas: StandInCanvas) {
        let rect = sprite.source
        let name = sprite.name
        let pressed = isPressed(name)
        let on = isOn(name)

        switch sprite.sheet {
        case .main:
            mainWindow(in: canvas)
        case .titlebar:
            titlebar(sprite, rect: rect, pressed: pressed, in: canvas)
        case .cbuttons:
            cbuttons(sprite, rect: rect, pressed: pressed, in: canvas)
        case .shufrep:
            shufrep(sprite, rect: rect, pressed: pressed, on: on, in: canvas)
        case .posbar:
            posbar(sprite, rect: rect, pressed: pressed, in: canvas)
        case .volume, .balance:
            volumeBalance(sprite, rect: rect, pressed: pressed, sheet: sprite.sheet, in: canvas)
        case .monoster:
            monoster(sprite, rect: rect, on: on, in: canvas)
        case .playpaus:
            playpaus(sprite, rect: rect, in: canvas)
        case .numbers, .numsEx:
            numbers(sprite, rect: rect, in: canvas)
        case .text:
            break // TEXT has no catalogue sprite; the grid is drawn by textGrid.
        case .eqmain:
            eqmain(sprite, rect: rect, pressed: pressed, in: canvas)
        case .eqEx:
            eqEx(sprite, rect: rect, pressed: pressed, in: canvas)
        case .pledit:
            pledit(sprite, rect: rect, pressed: pressed, in: canvas)
        }
    }

    // MARK: MAIN

    private static func mainWindow(in canvas: StandInCanvas) {
        // The title bar row is left `face` (TITLEBAR draws over it).
        canvas.fill(ClassicRect(x: 0, y: 0, width: 275, height: 14), Pal.face)
        // The display: a sunken bevel with an lcd interior.
        let display = ClassicRect(x: 9, y: 22, width: 98, height: 38)
        canvas.bevel(display, raised: false)
        canvas.fill(ClassicRect(x: display.x + 1, y: display.y + 1,
                                width: display.width - 2, height: display.height - 2), Pal.lcd)
        // The ticker, kbps and kHz boxes.
        canvas.fill(ClassicRect(x: 109, y: 24, width: 157, height: 12), Pal.lcd)
        canvas.fill(ClassicRect(x: 110, y: 41, width: 16, height: 9), Pal.lcd)
        canvas.fill(ClassicRect(x: 155, y: 41, width: 11, height: 9), Pal.lcd)
        // The slider row, framed by a 1-pixel faceDark line.
        canvas.fill(ClassicRect(x: 107, y: 55, width: 161, height: 1), Pal.faceDark)
    }

    // MARK: TITLEBAR

    private static func titlebar(_ sprite: ClassicSprite, rect: ClassicRect, pressed: Bool,
                                 in canvas: StandInCanvas) {
        let name = sprite.name
        if name.contains("TITLE_BAR") || name.contains("SHADE_BACKGROUND") {
            // The frame pictures carry their window buttons inside them; the composers draw a
            // button's own sprite only while it is pressed. The shade background's shade button
            // shows the restore mark.
            let shade = name.contains("SHADE_BACKGROUND")
            titleBar(rect: rect, focused: isOn(name), restore: shade,
                     buttons: titleBarButtons(name), in: canvas)
            if shade {
                // The MAIN shade background also carries the six small transport icons, over the
                // stripe; the full form's transport buttons have their own pictures (CBUTTONS).
                transportIn("previous", origin: rect, x: 169, y: 2, width: 7, height: 10, in: canvas)
                transportIn("play", origin: rect, x: 176, y: 2, width: 10, height: 10, in: canvas)
                transportIn("pause", origin: rect, x: 186, y: 2, width: 9, height: 10, in: canvas)
                transportIn("stop", origin: rect, x: 195, y: 2, width: 9, height: 10, in: canvas)
                transportIn("next", origin: rect, x: 204, y: 2, width: 10, height: 10, in: canvas)
                transportIn("eject", origin: rect, x: 215, y: 2, width: 10, height: 10, in: canvas)
            }
        } else if name.contains("CLUTTER_BAR_BACKGROUND") {
            canvas.bevel(rect, raised: !name.contains("DISABLED"))
        } else if name.contains("CLUTTER_BAR_BUTTON") {
            canvas.bevel(rect, raised: false)
            canvas.fill(ClassicRect(x: rect.x + 2, y: rect.y + 2,
                                    width: max(1, rect.width - 4), height: max(1, rect.height - 4)),
                        Pal.accent)
        } else if name.contains("SHADE_POSITION_BACKGROUND") {
            canvas.fill(rect, Pal.lcd)
            canvas.frame(rect, Pal.faceDark)
        } else if name.contains("SHADE_POSITION_THUMB") {
            // A 3 × 7 accent thumb; a 1-pixel faceDark edge keeps it off a single flat colour.
            canvas.fill(rect, Pal.accent)
            canvas.frame(rect, Pal.faceDark)
        } else if name.contains("BUTTON") {
            windowButton(rect: rect, kind: buttonKind(name), pressed: pressed, in: canvas)
        }
    }

    private enum ButtonKind { case options, minimise, shade, close }

    private static func buttonKind(_ name: String) -> ButtonKind {
        if name.contains("OPTIONS") { return .options }
        if name.contains("MINIMIZE") { return .minimise }
        if name.contains("SHADE") { return .shade }
        return .close
    }

    /// The window buttons a frame picture carries inside it, at their places relative to the
    /// picture's top-left. Each is a 9 × 9 raised bevel drawn exactly as `windowButton` draws it.
    private static func titleBarButtons(_ name: String) -> [(x: Int, y: Int, kind: ButtonKind)] {
        if name.contains("TITLE_BAR") {
            // MAIN_TITLE_BAR and its selected form, and the MAIN_EASTER_EGG pair: all four.
            // EQ_TITLE_BAR and its selected form: shade and close only.
            if name.hasPrefix("EQ_") {
                return [(254, 3, .shade), (264, 3, .close)]
            }
            return [(6, 3, .options), (244, 3, .minimise), (254, 3, .shade), (264, 3, .close)]
        }
        // The MAIN_SHADE_BACKGROUND pair carries the same four buttons; the EQ_SHADE_BACKGROUND
        // pair (drawn by eqEx) carries only shade and close.
        return [(6, 3, .options), (244, 3, .minimise), (254, 3, .shade), (264, 3, .close)]
    }

    /// A title bar: `face`, a 3-pixel `accent` stripe across the middle when focused (otherwise
    /// `inkDim`), and the word TUNEMENDER centred in `ink`. The stripe stops 3 pixels short of
    /// the word on each side, so it does not run through it. `restore` marks the shade button as
    /// the restore button, and `buttons` are the window buttons the frame carries inside it.
    private static func titleBar(rect: ClassicRect, focused: Bool, restore: Bool,
                                 buttons: [(x: Int, y: Int, kind: ButtonKind)],
                                 in canvas: StandInCanvas) {
        canvas.fill(rect, Pal.face)
        let wordWidth = 10 * 5 - 1 // TUNEMENDER: ten letters, one pixel of spacing between them.
        let wordX = rect.x + (rect.width - wordWidth) / 2
        let stripe = focused ? Pal.accent : Pal.inkDim
        let midY = rect.y + rect.height / 2
        if wordX - 3 > rect.x {
            canvas.fill(ClassicRect(x: rect.x, y: midY - 1, width: wordX - 3 - rect.x, height: 3),
                        stripe)
        }
        let stripeRight = wordX + wordWidth + 3
        if stripeRight < rect.x + rect.width {
            canvas.fill(ClassicRect(x: stripeRight, y: midY - 1,
                                    width: rect.x + rect.width - stripeRight, height: 3), stripe)
        }
        canvas.text("TUNEMENDER", centredIn: rect, Pal.ink)
        for button in buttons {
            inFrameButton(rect: rect, at: button, restore: restore && button.kind == .shade,
                          in: canvas)
        }
    }

    /// A 9 × 9 window button inside a frame picture, `offset` pixels from the picture's top-left:
    /// the bevel and mark `windowButton` draws, raised and never shifted.
    private static func inFrameButton(rect: ClassicRect, at offset: (x: Int, y: Int, kind: ButtonKind),
                                      restore: Bool, in canvas: StandInCanvas) {
        let buttonRect = ClassicRect(x: rect.x + offset.x, y: rect.y + offset.y, width: 9, height: 9)
        canvas.bevel(buttonRect, raised: true)
        let x = buttonRect.x + buttonRect.width / 2
        let y = buttonRect.y + buttonRect.height / 2
        buttonMark(kind: offset.kind, restore: restore, x: x, y: y, in: canvas)
    }

    /// A 9 × 9 window button: a bevel with a 1-pixel `ink` mark (a dot, a low bar, a small
    /// square, an ×), shifted 1 pixel right and down when pressed.
    private static func windowButton(rect: ClassicRect, kind: ButtonKind, pressed: Bool,
                                     in canvas: StandInCanvas) {
        canvas.bevel(rect, raised: !pressed)
        let ox = pressed ? 1 : 0
        let x = rect.x + rect.width / 2 + ox
        let y = rect.y + rect.height / 2 + ox
        buttonMark(kind: kind, restore: false, x: x, y: y, in: canvas)
    }

    /// The `ink` mark of a window button, centred on (`x`, `y`): a dot, a low bar, a small square
    /// (an upward triangle when `restore`: the window comes back out of the shade), an ×.
    private static func buttonMark(kind: ButtonKind, restore: Bool, x: Int, y: Int,
                                   in canvas: StandInCanvas) {
        switch kind {
        case .options:
            canvas.set(x, y, Pal.ink) // a dot
        case .minimise:
            canvas.set(x - 1, y + 2, Pal.ink) // a low bar
            canvas.set(x, y + 2, Pal.ink)
            canvas.set(x + 1, y + 2, Pal.ink)
        case .shade:
            if restore {
                canvas.set(x, y - 2, Pal.ink)
                canvas.set(x - 1, y - 1, Pal.ink) // an upward triangle
                canvas.set(x, y - 1, Pal.ink)
                canvas.set(x + 1, y - 1, Pal.ink)
            } else {
                canvas.set(x - 1, y - 1, Pal.ink) // a small square
                canvas.set(x, y - 1, Pal.ink)
                canvas.set(x - 1, y, Pal.ink)
                canvas.set(x, y, Pal.ink)
            }
        case .close:
            canvas.set(x - 1, y - 1, Pal.ink) // an ×
            canvas.set(x, y, Pal.ink)
            canvas.set(x + 1, y + 1, Pal.ink)
            canvas.set(x + 1, y - 1, Pal.ink)
            canvas.set(x - 1, y + 1, Pal.ink)
        }
    }

    /// A small transport icon in `ink`, drawn exactly as `transport` draws it, in the 9 × 10 (or
    /// the given) cell at (`x`, `y`) relative to `origin`, over `face`.
    private static func transportIn(_ kind: String, origin: ClassicRect, x: Int, y: Int,
                                    width: Int, height: Int, in canvas: StandInCanvas) {
        canvas.fill(ClassicRect(x: origin.x + x, y: origin.y + y, width: width, height: height),
                    Pal.face)
        transport(kind, in: ClassicRect(x: origin.x + x, y: origin.y + y, width: width,
                                        height: height),
                  colour: Pal.ink, in: canvas)
    }

    /// A small resize mark: three diagonal `ink` pixels at the bottom right of the 9 × 9 cell at
    /// (`x`, `y`) relative to `origin`.
    private static func resizeMark(origin: ClassicRect, x: Int, y: Int, in canvas: StandInCanvas) {
        canvas.set(origin.x + x + 5, origin.y + y + 3, Pal.ink)
        canvas.set(origin.x + x + 4, origin.y + y + 4, Pal.ink)
        canvas.set(origin.x + x + 3, origin.y + y + 5, Pal.ink)
    }

    // MARK: CBUTTONS

    private static func cbuttons(_ sprite: ClassicSprite, rect: ClassicRect, pressed: Bool,
                                 in canvas: StandInCanvas) {
        canvas.bevel(rect, raised: !pressed)
        let icon = ClassicRect(x: rect.x + (pressed ? 1 : 0), y: rect.y + (pressed ? 1 : 0),
                               width: rect.width, height: rect.height)
        let name = sprite.name
        if name.contains("PREVIOUS") {
            transport("previous", in: icon, colour: Pal.ink, in: canvas)
        } else if name.contains("PLAY") {
            transport("play", in: icon, colour: Pal.ink, in: canvas)
        } else if name.contains("PAUSE") {
            transport("pause", in: icon, colour: Pal.ink, in: canvas)
        } else if name.contains("STOP") {
            transport("stop", in: icon, colour: Pal.ink, in: canvas)
        } else if name.contains("NEXT") {
            transport("next", in: icon, colour: Pal.ink, in: canvas)
        } else if name.contains("EJECT") {
            transport("eject", in: icon, colour: Pal.ink, in: canvas)
        }
    }

    /// A transport icon, drawn with straight pixel rows (a triangle is rows of decreasing width),
    /// centred in `rect`, written to `canvas`.
    private static func transport(_ kind: String, in rect: ClassicRect, colour: RGB,
                                  in canvas: StandInCanvas) {
        let cx = rect.x + rect.width / 2
        let cy = rect.y + rect.height / 2
        switch kind {
        case "play":
            // A right-pointing triangle: rows of increasing then decreasing width.
            for row in -3 ... 3 {
                let halfWidth = 3 - abs(row)
                for column in 0 ... max(0, halfWidth) {
                    canvas.set(cx + column, cy + row, colour)
                }
            }
        case "pause":
            for row in -3 ... 3 {
                canvas.set(cx - 2, cy + row, colour)
                canvas.set(cx + 1, cy + row, colour)
            }
        case "stop":
            canvas.fill(ClassicRect(x: cx - 3, y: cy - 3, width: 7, height: 7), colour)
        case "previous":
            for row in -3 ... 3 {
                let halfWidth = 3 - abs(row)
                canvas.set(cx - 3, cy + row, colour) // the bar
                for column in 0 ... max(0, halfWidth) {
                    canvas.set(cx + halfWidth - column, cy + row, colour) // the ◀
                }
            }
        case "next":
            for row in -3 ... 3 {
                let halfWidth = 3 - abs(row)
                for column in 0 ... max(0, halfWidth) {
                    canvas.set(cx - halfWidth + column, cy + row, colour) // the ▶
                }
                canvas.set(cx + 3, cy + row, colour) // the bar
            }
        case "eject":
            // A ▲ over a bar.
            for row in -4 ... -1 {
                let halfWidth = 3 + row
                for column in 0 ... max(0, halfWidth) {
                    canvas.set(cx + column, cy + row, colour)
                    canvas.set(cx - column, cy + row, colour)
                }
            }
            canvas.fill(ClassicRect(x: cx - 3, y: cy + 1, width: 7, height: 2), colour)
        default:
            break
        }
    }

    // MARK: SHUFREP

    private static func shufrep(_ sprite: ClassicSprite, rect: ClassicRect, pressed: Bool, on: Bool,
                                in canvas: StandInCanvas) {
        canvas.bevel(rect, raised: !pressed)
        let name = sprite.name
        let wordColour: RGB = on ? Pal.accent : Pal.ink
        if name.contains("SHUFFLE") || name.contains("REPEAT") {
            canvas.text(name.contains("SHUFFLE") ? "SHUF" : "REPT", centredIn: rect, wordColour)
        } else if name.contains("EQ") {
            canvas.text("EQ", centredIn: rect, wordColour)
        } else if name.contains("PLAYLIST") {
            canvas.text("PL", centredIn: rect, wordColour)
        }
    }

    // MARK: POSBAR

    private static func posbar(_ sprite: ClassicSprite, rect: ClassicRect, pressed: Bool,
                               in canvas: StandInCanvas) {
        let name = sprite.name
        if name.contains("BACKGROUND") {
            canvas.fill(rect, Pal.lcd)
            canvas.frame(rect, Pal.faceDark)
        } else {
            canvas.bevel(rect, raised: !pressed)
            if pressed {
                canvas.fill(ClassicRect(x: rect.x + 2, y: rect.y + 2,
                                        width: max(1, rect.width - 4), height: max(1, rect.height - 4)),
                            Pal.accent)
            }
        }
    }

    // MARK: VOLUME and BALANCE

    private static func volumeBalance(_ sprite: ClassicSprite, rect: ClassicRect, pressed: Bool,
                                      sheet: ClassicSheet, in canvas: StandInCanvas) {
        let name = sprite.name
        if name.contains("THUMB") {
            canvas.bevel(rect, raised: !pressed)
            return
        }
        // The background: 28 frames of 13 pixels, 15 apart, each an lcd bar whose filled part
        // grows with the frame index. Volume fills left to right; balance from the centre out.
        let isBalance = sheet == .balance
        let frameWidth = isBalance ? 38 : 68
        let frameX = isBalance ? 9 : 0
        for frame in 0 ..< 28 {
            let frameRect = ClassicRect(x: frameX, y: frame * 15, width: frameWidth, height: 13)
            canvas.fill(frameRect, Pal.lcd)
            let filled = frame + 1
            if isBalance {
                // From the centre to each side: half the filled width on each side of the centre.
                let centre = frameX + frameWidth / 2
                let half = (filled * frameWidth / 2) / 28
                canvas.fill(ClassicRect(x: centre - half, y: frame * 15, width: half * 2, height: 13),
                            Pal.lcdInk)
            } else {
                let barWidth = (filled * frameWidth) / 28
                canvas.fill(ClassicRect(x: frameX, y: frame * 15, width: barWidth, height: 13),
                            Pal.lcdInk)
            }
            canvas.frame(frameRect, Pal.faceDark)
        }
    }

    // MARK: MONOSTER

    private static func monoster(_ sprite: ClassicSprite, rect: ClassicRect, on: Bool, in canvas: StandInCanvas) {
        canvas.fill(rect, Pal.lcd)
        let word = sprite.name.contains("STEREO") ? "STEREO" : "MONO"
        canvas.text(word, centredIn: rect, on ? Pal.lcdInk : Pal.lcdDim)
    }

    // MARK: PLAYPAUS

    private static func playpaus(_ sprite: ClassicSprite, rect: ClassicRect, in canvas: StandInCanvas) {
        canvas.fill(rect, Pal.lcd)
        let name = sprite.name
        if name.contains("PLAYING") {
            transport("play", in: rect, colour: Pal.lcdInk, in: canvas)
        } else if name.contains("PAUSED") {
            transport("pause", in: rect, colour: Pal.lcdInk, in: canvas)
        } else if name.contains("STOPPED") {
            transport("stop", in: rect, colour: Pal.lcdInk, in: canvas)
        } else {
            // The working indicators: a single lcdInk pixel column.
            let x = rect.x + rect.width / 2
            for y in rect.y ..< rect.y + rect.height {
                canvas.set(x, y, Pal.lcdInk)
            }
        }
    }

    // MARK: NUMBERS and NUMS_EX

    private static func numbers(_ sprite: ClassicSprite, rect: ClassicRect, in canvas: StandInCanvas) {
        let name = sprite.name
        if name.contains("NO_MINUS") {
            // NO_MINUS_SIGN: a blank lcd cell. A 1-pixel faceDark edge keeps the cell from being
            // a single flat colour; the NUMBERS one is 5 × 1 and so exempt anyway.
            canvas.fill(rect, Pal.lcd)
            canvas.frame(rect, Pal.faceDark)
        } else if name.contains("MINUS") {
            canvas.fill(rect, Pal.lcd)
            // The minus is a middle segment: a horizontal lcdInk bar.
            canvas.fill(ClassicRect(x: rect.x, y: rect.y + rect.height / 2,
                                    width: rect.width, height: 2), Pal.lcdInk)
        } else if let digit = name.first(where: { $0.isNumber }), name.hasPrefix("DIGIT") {
            canvas.fill(rect, Pal.lcd)
            digit7(Int(String(digit)) ?? 0, in: rect, colour: Pal.lcdInk, dim: false, on: canvas)
        } else {
            canvas.fill(rect, Pal.lcd)
            canvas.frame(rect, Pal.faceDark)
        }
    }

    /// A seven-segment digit: segments 2 pixels thick inside the cell. `dim` uses `lcdDim` for
    /// the off segments' place; here the off segments are simply not lit.
    private static func digit7(_ digit: Int, in rect: ClassicRect, colour: RGB, dim: Bool,
                               on canvas: StandInCanvas) {
        let x = rect.x
        let y = rect.y
        let w = rect.width
        let h = rect.height
        let ink = dim ? Pal.lcdDim : colour
        // Segments: top, top-right, bottom-right, bottom, bottom-left, top-left, middle.
        let top = ClassicRect(x: x + 2, y: y, width: w - 4, height: 2)
        let middle = ClassicRect(x: x + 2, y: y + h / 2 - 1, width: w - 4, height: 2)
        let bottom = ClassicRect(x: x + 2, y: y + h - 2, width: w - 4, height: 2)
        let topLeft = ClassicRect(x: x, y: y + 2, width: 2, height: h / 2 - 2)
        let topRight = ClassicRect(x: x + w - 2, y: y + 2, width: 2, height: h / 2 - 2)
        let bottomLeft = ClassicRect(x: x, y: y + h / 2, width: 2, height: h / 2 - 2)
        let bottomRight = ClassicRect(x: x + w - 2, y: y + h / 2, width: 2, height: h / 2 - 2)
        // Which segments are lit for each digit.
        let lit: Set<Int>
        switch digit {
        case 0: lit = [0, 1, 2, 3, 4, 5]
        case 1: lit = [1, 2]
        case 2: lit = [0, 1, 6, 4, 3]
        case 3: lit = [0, 1, 2, 3, 6]
        case 4: lit = [5, 6, 1, 2]
        case 5: lit = [0, 5, 6, 2, 3]
        case 6: lit = [0, 5, 4, 3, 2, 6]
        case 7: lit = [0, 1, 2]
        case 8: lit = [0, 1, 2, 3, 4, 5, 6]
        default: lit = [0, 1, 2, 3, 5, 6] // 9
        }
        let segments = [top, topRight, bottomRight, bottom, bottomLeft, topLeft, middle]
        for (index, segment) in segments.enumerated() where lit.contains(index) {
            canvas.fill(segment, ink)
        }
    }

    // MARK: EQMAIN

    private static func eqmain(_ sprite: ClassicSprite, rect: ClassicRect, pressed: Bool,
                               in canvas: StandInCanvas) {
        let name = sprite.name
        // The fallback of the pressed shade button is a piece of the title bar itself, as in the
        // skins of the time: the title bar draws it, nothing is drawn over it.
        if name.hasSuffix("_FALLBACK") { return }
        if name.contains("WINDOW_BACKGROUND") {
            canvas.fill(rect, Pal.panel)
            canvas.fill(ClassicRect(x: rect.x, y: rect.y, width: rect.width, height: 14), Pal.face)
            // The lcd graph box at the graph's place.
            canvas.fill(ClassicRect(x: 86, y: 17, width: 113, height: 19), Pal.lcd)
            canvas.frame(ClassicRect(x: 86, y: 17, width: 113, height: 19), Pal.faceDark)
        } else if name.contains("TITLE_BAR") {
            // The EQ title bars carry only the shade and close buttons; their own sprites are
            // drawn by the composers while pressed.
            titleBar(rect: rect, focused: isOn(name), restore: false,
                     buttons: titleBarButtons(name), in: canvas)
        } else if name.contains("SLIDER_BACKGROUND") {
            // The 28 slider pictures: a lcd track with an lcdInk bar whose height follows the
            // frame index, 14 × 63 frames laid out 14 columns × 2 rows.
            for frame in 0 ..< 28 {
                let frameRect = ClassicRect(x: 13 + (frame % 14) * 15, y: 164 + (frame / 14) * 65,
                                            width: 14, height: 63)
                canvas.fill(frameRect, Pal.lcd)
                let barHeight = max(2, (frame + 1) * 63 / 28)
                canvas.fill(ClassicRect(x: frameRect.x + 2, y: frameRect.y + 63 - barHeight,
                                        width: frameRect.width - 4, height: barHeight), Pal.lcdInk)
                canvas.frame(frameRect, Pal.faceDark)
            }
        } else if name.contains("SLIDER_THUMB") {
            canvas.bevel(rect, raised: !pressed)
        } else if name.contains("CLOSE_BUTTON") || name.contains("MAXIMIZE_BUTTON")
                    || name.contains("MINIMIZE_BUTTON") {
            windowButton(rect: rect, kind: name.contains("CLOSE") ? .close
                         : name.contains("MAXIMIZE") ? .options : .minimise,
                         pressed: pressed, in: canvas)
        } else if name.contains("ON_BUTTON") {
            canvas.bevel(rect, raised: !pressed)
            canvas.text("ON", centredIn: rect, pressed || isOn(name) ? Pal.accent : Pal.ink)
        } else if name.contains("AUTO_BUTTON") {
            canvas.bevel(rect, raised: !pressed)
            canvas.text("AUTO", centredIn: rect, pressed || isOn(name) ? Pal.accent : Pal.ink)
        } else if name.contains("PRESETS_BUTTON") {
            canvas.bevel(rect, raised: !pressed)
            canvas.text("PRESETS", centredIn: rect, isOn(name) ? Pal.accent : Pal.ink)
        } else if name.contains("GRAPH_BACKGROUND") {
            canvas.fill(rect, Pal.lcd)
            canvas.frame(rect, Pal.faceDark)
        } else if name.contains("GRAPH_LINE_COLORS") {
            // 19 rows from accentLight (top) to accent (bottom).
            for row in 0 ..< 19 {
                let t = Double(row) / 18.0
                let colour: RGB = (
                    UInt8(Double(Pal.accentLight.0) + (Double(Pal.accent.0) - Double(Pal.accentLight.0)) * t),
                    UInt8(Double(Pal.accentLight.1) + (Double(Pal.accent.1) - Double(Pal.accentLight.1)) * t),
                    UInt8(Double(Pal.accentLight.2) + (Double(Pal.accent.2) - Double(Pal.accentLight.2)) * t))
                canvas.set(rect.x, rect.y + row, colour)
            }
        } else if name.contains("PREAMP_LINE") {
            canvas.fill(rect, Pal.inkDim)
        }
    }

    // MARK: EQ_EX

    private static func eqEx(_ sprite: ClassicSprite, rect: ClassicRect, pressed: Bool,
                             in canvas: StandInCanvas) {
        let name = sprite.name
        if name.contains("SHADE_BACKGROUND") {
            // The EQ shade strip: the volume and balance slider wells (the thumbs slide over
            // them), then the shade (restore) and close buttons the frame carries inside it.
            titleBar(rect: rect, focused: isOn(name), restore: true,
                     buttons: [(254, 3, ButtonKind.shade), (264, 3, ButtonKind.close)],
                     in: canvas)
            canvas.fill(ClassicRect(x: rect.x + 61, y: rect.y + 4, width: 97, height: 6), Pal.lcd)
            canvas.fill(ClassicRect(x: rect.x + 164, y: rect.y + 4, width: 43, height: 6), Pal.lcd)
        } else if name.contains("SLIDER_LEFT") || name.contains("SLIDER_RIGHT") {
            // A 3 × 7 accent slider piece; a 1-pixel faceDark edge keeps it off one flat colour.
            canvas.fill(rect, Pal.accent)
            canvas.frame(rect, Pal.faceDark)
        } else if name.contains("SLIDER_CENTER") {
            canvas.fill(rect, Pal.lcd)
            canvas.frame(rect, Pal.faceDark)
        } else if name.contains("BUTTON") {
            windowButton(rect: rect, kind: name.contains("CLOSE") ? .close
                         : name.contains("MAXIMIZE") ? .options : .minimise,
                         pressed: pressed, in: canvas)
        }
    }

    // MARK: PLEDIT

    private static func pledit(_ sprite: ClassicSprite, rect: ClassicRect, pressed: Bool,
                               in canvas: StandInCanvas) {
        let name = sprite.name
        // The menu items first, by exact name: a loose `contains` would read the state word of a
        // frame (PLAYLIST_TOP_LEFT_SELECTED) as a menu item, and the menu bars carry the words
        // ADD, REMOVE, SELECT, MISC and LIST without being buttons.
        if let item = menuItem(name) {
            // A menu item: a bevel with its own word, sunk and lit under the pointer. Not
            // `pressed` / `isOn`: PLAYLIST_REMOVE_SELECTED is the resting picture, whatever its
            // name ends with.
            canvas.bevel(rect, raised: !item.lit)
            canvas.text(item.word, centredIn: rect, item.lit ? Pal.accent : Pal.ink)
            return
        }
        if name == "PLAYLIST_TOP_RIGHT_CORNER" || name == "PLAYLIST_TOP_RIGHT_CORNER_SELECTED" {
            // The top right corner carries the shade and close buttons inside it.
            canvas.fill(rect, Pal.face)
            if isOn(name) {
                let midY = rect.y + rect.height / 2
                canvas.fill(ClassicRect(x: rect.x, y: midY - 1, width: rect.width, height: 3), Pal.accent)
            }
            for button in [(4, 3, ButtonKind.shade), (14, 3, ButtonKind.close)] {
                inFrameButton(rect: rect, at: button, restore: false, in: canvas)
            }
        } else if name == "PLAYLIST_BOTTOM_LEFT_CORNER" {
            // The bottom left corner carries the four menu bevels ADD, REM, SEL and MISC.
            canvas.fill(rect, Pal.face)
            for (x, word) in [(14, "ADD"), (43, "REM"), (72, "SEL"), (101, "MISC")] {
                let bevelRect = ClassicRect(x: rect.x + x, y: rect.y + 8, width: 22, height: 18)
                canvas.bevel(bevelRect, raised: true)
                canvas.text(word, centredIn: bevelRect, Pal.ink)
            }
        } else if name == "PLAYLIST_BOTTOM_RIGHT_CORNER" {
            // The bottom right corner: the LIST bevel, the six transport icons and the lcd box
            // where the time goes.
            canvas.fill(rect, Pal.face)
            let listRect = ClassicRect(x: rect.x + 106, y: rect.y + 8, width: 22, height: 18)
            canvas.bevel(listRect, raised: true)
            canvas.text("LIST", centredIn: listRect, Pal.ink)
            let kinds = ["previous", "play", "pause", "stop", "next", "eject"]
            for (index, kind) in kinds.enumerated() {
                transportIn(kind, origin: rect, x: 3 + 10 * index, y: 22, width: 10, height: 10,
                            in: canvas)
            }
            canvas.fill(ClassicRect(x: rect.x + 7, y: rect.y + 10, width: 60, height: 8), Pal.lcd)
        } else if name == "PLAYLIST_SHADE_BACKGROUND_RIGHT"
                    || name == "PLAYLIST_SHADE_BACKGROUND_RIGHT_SELECTED" {
            // The right piece of the shaded form: the resize mark, the shade (restore) and close
            // buttons it carries inside it.
            canvas.fill(rect, Pal.face)
            if isOn(name) {
                let midY = rect.y + rect.height / 2
                canvas.fill(ClassicRect(x: rect.x, y: midY - 1, width: rect.width, height: 3), Pal.accent)
            }
            resizeMark(origin: rect, x: 21, y: 3, in: canvas)
            for button in [(29, 3, ButtonKind.shade), (39, 3, ButtonKind.close)] {
                inFrameButton(rect: rect, at: button, restore: button.2 == .shade, in: canvas)
            }
        } else if name.contains("CLOSE") || name.contains("COLLAPSE") || name.contains("EXPAND") {
            canvas.bevel(rect, raised: false)
            canvas.set(rect.x + rect.width / 2, rect.y + rect.height / 2, Pal.ink)
        } else if name.contains("SCROLL_HANDLE") {
            canvas.bevel(rect, raised: !pressed)
        } else if name.contains("TITLE_BAR") {
            canvas.fill(rect, Pal.face)
            canvas.text("PLAYLIST", centredIn: rect, Pal.ink)
        } else if name.contains("TOP_TILE") || name.contains("CORNER") || name.contains("LEFT_TILE")
                    || name.contains("RIGHT_TILE") || name.contains("BOTTOM_TILE") {
            canvas.fill(rect, Pal.face)
            if isOn(name) {
                let midY = rect.y + rect.height / 2
                canvas.fill(ClassicRect(x: rect.x, y: midY - 1, width: rect.width, height: 3), Pal.accent)
            } else {
                canvas.fill(ClassicRect(x: rect.x, y: rect.y + rect.height - 1,
                                        width: rect.width, height: 1), Pal.faceDark)
                canvas.fill(ClassicRect(x: rect.x, y: rect.y, width: rect.width, height: 1), Pal.faceLight)
            }
        } else if name.contains("VISUALIZER_BACKGROUND") {
            canvas.fill(rect, Pal.lcd)
            canvas.frame(rect, Pal.faceDark)
        } else if name.contains("MENU_BAR") || name.contains("LIST_BAR") {
            // A 3-pixel separator: faceDark with a 1-pixel faceLight edge, so it is not one flat
            // colour.
            canvas.fill(rect, Pal.faceDark)
            canvas.fill(ClassicRect(x: rect.x, y: rect.y, width: 1, height: rect.height), Pal.faceLight)
        } else {
            // Any other tile (a frame corner, a side tile): `face` with a light top and dark
            // bottom edge, or an accent stripe when selected.
            canvas.fill(rect, Pal.face)
            if isOn(name) {
                let midY = rect.y + rect.height / 2
                canvas.fill(ClassicRect(x: rect.x, y: midY - 1, width: rect.width, height: 3), Pal.accent)
            } else {
                canvas.fill(ClassicRect(x: rect.x, y: rect.y, width: rect.width, height: 1), Pal.faceLight)
                canvas.fill(ClassicRect(x: rect.x, y: rect.y + rect.height - 1,
                                        width: rect.width, height: 1), Pal.faceDark)
            }
        }
    }

    /// The word of each menu item, by the exact name of its resting picture: four letters at
    /// most (an item is 22 pixels wide), one per item so that the items of a menu differ.
    private static let menuWords: [String: String] = [
        "PLAYLIST_ADD_URL": "URL", "PLAYLIST_ADD_DIR": "DIR", "PLAYLIST_ADD_FILE": "FILE",
        "PLAYLIST_REMOVE_MISC": "MISC", "PLAYLIST_REMOVE_ALL": "ALL", "PLAYLIST_CROP": "CROP",
        "PLAYLIST_REMOVE_SELECTED": "SEL",
        "PLAYLIST_INVERT_SELECTION": "INV", "PLAYLIST_SELECT_ZERO": "NONE",
        "PLAYLIST_SELECT_ALL": "ALL",
        "PLAYLIST_SORT_LIST": "SORT", "PLAYLIST_FILE_INFO": "INFO", "PLAYLIST_MISC_OPTIONS": "OPTS",
        "PLAYLIST_NEW_LIST": "NEW", "PLAYLIST_SAVE_LIST": "SAVE", "PLAYLIST_LOAD_LIST": "LOAD",
    ]

    /// The menu item a sprite draws, and whether it is the lit picture (its name plus
    /// `_SELECTED`), or nil for every other sprite: the frame, the menu bars, the buttons.
    static func menuItem(_ name: String) -> (word: String, lit: Bool)? {
        if let word = menuWords[name] { return (word, false) }
        let suffix = "_SELECTED"
        if name.hasSuffix(suffix), let word = menuWords[String(name.dropLast(suffix.count))] {
            return (word, true)
        }
        return nil
    }
}

// MARK: - Filling a skin's gaps

extension ClassicSkin {
    /// The same skin with every sprite it cannot show taken from the stand-ins. A sheet that is
    /// missing becomes the stand-in sheet; a sheet that is present but too short for some of its
    /// sprites becomes the stand-in sheet with the skin's own sheet drawn over its top-left corner.
    /// NUMBERS / NUMS_EX: when one is present the other is not filled. BALANCE missing: the skin's
    /// own VOLUME sheet when it is present, else the stand-in. The playlist style, the visualiser
    /// colours, the regions and the report are kept as they are.
    ///
    /// The HD pictures follow the sheets (A5): a sheet replaced by the stand-in has no candidate
    /// (it had none: no BMP); a completed sheet keeps its candidates; BALANCE taken from VOLUME
    /// (as is, or completed) gets VOLUME's candidates, under the same rule; NUMBERS / NUMS_EX keep
    /// their own. When no candidate is left, `hd` becomes nil.
    public func withStandIns() -> ClassicSkin {
        var sheets = self.sheets
        let digitsPresent = sheets[.numbers] != nil || sheets[.numsEx] != nil
        // The HD candidates that follow the sheets, by sheet (never empty arrays).
        var kept = self.hd?.candidates ?? [:]

        for sheet in ClassicSheet.allCases {
            if sheet == .balance {
                // Historical behaviour: a skin without BALANCE shows its VOLUME sheet. Either may
                // be too short for the balance's sprites (a VOLUME without thumbs, a narrow
                // BALANCE): the stand-in fills what it lacks, as for any other short sheet.
                if let own = self.sheets[.balance] {
                    // Its own sheet: completed or as it was, it keeps its own candidates.
                    sheets[.balance] = isTooShort(own, of: .balance)
                        ? overlaid(standIn: ClassicStandIn.sheet(.balance), over: own) : own
                } else if let volume = self.sheets[.volume] {
                    // BALANCE taken from VOLUME (as is, or completed) gets VOLUME's candidates,
                    // under the same rule: they cover the sheet they came with.
                    sheets[.balance] = isTooShort(volume, of: .balance)
                        ? overlaid(standIn: ClassicStandIn.sheet(.balance), over: volume) : volume
                    if let volumeCandidates = kept[.volume] {
                        kept[.balance] = volumeCandidates
                    }
                } else {
                    // A pure stand-in: no BMP, no candidates.
                    sheets[.balance] = ClassicStandIn.sheet(.balance)
                    kept[.balance] = nil
                }
                continue
            }
            if sheet == .numbers || sheet == .numsEx {
                if digitsPresent { continue }
                sheets[sheet] = ClassicStandIn.sheet(sheet)
                // A pure stand-in: it had no BMP, so it has no candidates (and never had any).
                kept[sheet] = nil
                continue
            }
            if let existing = sheets[sheet] {
                if isTooShort(existing, of: sheet) {
                    sheets[sheet] = overlaid(standIn: ClassicStandIn.sheet(sheet), over: existing)
                }
                // Completed or as it was: the sheet keeps its candidates.
                continue
            }
            sheets[sheet] = ClassicStandIn.sheet(sheet)
            // Replaced by the stand-in: no candidate (it had none: no BMP).
            kept[sheet] = nil
        }

        // The sheets with at least one candidate; none → nil.
        kept = kept.filter { !$0.value.isEmpty }
        let hd = kept.isEmpty ? nil : ClassicHDPictures(version: self.hd?.version ?? 1, candidates: kept)

        return ClassicSkin(sheets: sheets, playlist: playlist, visualizer: visualizer,
                           regions: regions, report: report,
                           hd: hd, density: density, hdSheets: hdSheets, frames: frames, cursors: cursors)
    }

    /// The original skin alone: every sheet a stand-in, `ClassicStandIn.playlist`,
    /// `ClassicStandIn.visualizer`, no regions, a report whose lines all say `provided` with the
    /// detail "built in" and the status `.compatible`.
    public static var builtIn: ClassicSkin {
        builtInSkin
    }

    private static let builtInSkin: ClassicSkin = {
        var sheets = [ClassicSheet: ClassicBitmap]()
        for sheet in ClassicSheet.allCases {
            sheets[sheet] = ClassicStandIn.sheet(sheet)
        }
        var lines = [ClassicSkinReport.Line]()
        for sheet in ClassicSheet.allCases {
            lines.append(ClassicSkinReport.Line(resource: sheet.fileName, status: .provided,
                                                detail: "built in", shownDetail: L("built into TuneMender")))
        }
        for name in ["PLEDIT.TXT", "VISCOLOR.TXT"] {
            lines.append(ClassicSkinReport.Line(resource: name, status: .provided, detail: "built in",
                                                shownDetail: L("built into TuneMender")))
        }
        return ClassicSkin(sheets: sheets, playlist: ClassicStandIn.playlist,
                           visualizer: ClassicStandIn.visualizer, regions: [:],
                           report: ClassicSkinReport(lines: lines, status: .compatible))
    }()

    /// Whether a sheet is too short for some of its sprites: one of the sheet's sprites does not
    /// fit the sheet's size.
    private func isTooShort(_ bitmap: ClassicBitmap, of catalogue: ClassicSheet) -> Bool {
        for sprite in ClassicSpriteCatalog.sprites(of: catalogue) {
            if !ClassicSpriteCatalog.fits(sprite, sheetWidth: bitmap.width, sheetHeight: bitmap.height) {
                return true
            }
        }
        return false
    }

    /// The stand-in sheet with `other` drawn over its top-left corner, clipped to the stand-in.
    private func overlaid(standIn: ClassicBitmap, over other: ClassicBitmap) -> ClassicBitmap {
        var pixels = standIn.pixels
        let width = standIn.width
        let height = standIn.height
        let copyWidth = min(width, other.width)
        let copyHeight = min(height, other.height)
        for y in 0 ..< copyHeight {
            for x in 0 ..< copyWidth {
                let source = 4 * (y * other.width + x)
                let destination = 4 * (y * width + x)
                pixels[destination] = other.pixels[source]
                pixels[destination + 1] = other.pixels[source + 1]
                pixels[destination + 2] = other.pixels[source + 2]
                pixels[destination + 3] = other.pixels[source + 3]
            }
        }
        return ClassicBitmap(width: width, height: height, pixels: pixels)
    }
}