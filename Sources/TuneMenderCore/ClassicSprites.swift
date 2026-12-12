// Classic ("webamp") skin sprite coordinates.
//
// Source: https://github.com/captbaritone/webamp packages/webamp/js/skinSprites.ts
// Revision: 435cc18a0774369168027c556e0e6c79523e318b (tasks/classic-ref/sha.txt)
//
// The MIT License (MIT)
//
// Copyright (c) [2015] [Jordan Eldredge]
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
// GENEX is commented out in the reference; GEN (the generic window frames) waits for a later lot. The glyph table is the
// reference's FONT_LOOKUP. The same data, extracted, is the test fixture
// Tests/TuneMenderCoreTests/Fixtures/classic-sprites.json, which the tests
// check this table against; where the two ever disagree, the fixture wins.

/// A rectangle of a sheet, in pixels from its top-left corner.
public struct ClassicRect: Equatable, Hashable, Sendable {
    public let x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// The bitmap sheets of a Classic skin, named as their files are, without the extension.
public enum ClassicSheet: String, CaseIterable, Sendable {
    case balance = "BALANCE", cbuttons = "CBUTTONS", main = "MAIN", monoster = "MONOSTER",
         numbers = "NUMBERS", numsEx = "NUMS_EX", playpaus = "PLAYPAUS", pledit = "PLEDIT",
         eqEx = "EQ_EX", eqmain = "EQMAIN", posbar = "POSBAR", shufrep = "SHUFREP",
         titlebar = "TITLEBAR", volume = "VOLUME", text = "TEXT"
    /// The file name in the archive: the raw value and ".BMP".
    public var fileName: String { rawValue + ".BMP" }
}

public struct ClassicSprite: Equatable, Sendable {
    public let name: String      // exactly the reference name, e.g. "MAIN_PLAY_BUTTON"
    public let sheet: ClassicSheet
    public let source: ClassicRect

    public init(name: String, sheet: ClassicSheet, source: ClassicRect) {
        self.name = name
        self.sheet = sheet
        self.source = source
    }
}

public enum ClassicSpriteCatalog {
    /// Every sprite of the reference, in the reference's order.
    public static let all: [ClassicSprite] = [
        // MARK: BALANCE
        ClassicSprite(name: "MAIN_BALANCE_BACKGROUND", sheet: .balance, source: ClassicRect(x: 9, y: 0, width: 38, height: 420)),
        ClassicSprite(name: "MAIN_BALANCE_THUMB", sheet: .balance, source: ClassicRect(x: 15, y: 422, width: 14, height: 11)),
        ClassicSprite(name: "MAIN_BALANCE_THUMB_ACTIVE", sheet: .balance, source: ClassicRect(x: 0, y: 422, width: 14, height: 11)),
        // MARK: CBUTTONS
        ClassicSprite(name: "MAIN_PREVIOUS_BUTTON", sheet: .cbuttons, source: ClassicRect(x: 0, y: 0, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_PREVIOUS_BUTTON_ACTIVE", sheet: .cbuttons, source: ClassicRect(x: 0, y: 18, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_PLAY_BUTTON", sheet: .cbuttons, source: ClassicRect(x: 23, y: 0, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_PLAY_BUTTON_ACTIVE", sheet: .cbuttons, source: ClassicRect(x: 23, y: 18, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_PAUSE_BUTTON", sheet: .cbuttons, source: ClassicRect(x: 46, y: 0, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_PAUSE_BUTTON_ACTIVE", sheet: .cbuttons, source: ClassicRect(x: 46, y: 18, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_STOP_BUTTON", sheet: .cbuttons, source: ClassicRect(x: 69, y: 0, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_STOP_BUTTON_ACTIVE", sheet: .cbuttons, source: ClassicRect(x: 69, y: 18, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_NEXT_BUTTON", sheet: .cbuttons, source: ClassicRect(x: 92, y: 0, width: 23, height: 18)),
        ClassicSprite(name: "MAIN_NEXT_BUTTON_ACTIVE", sheet: .cbuttons, source: ClassicRect(x: 92, y: 18, width: 22, height: 18)),
        ClassicSprite(name: "MAIN_EJECT_BUTTON", sheet: .cbuttons, source: ClassicRect(x: 114, y: 0, width: 22, height: 16)),
        ClassicSprite(name: "MAIN_EJECT_BUTTON_ACTIVE", sheet: .cbuttons, source: ClassicRect(x: 114, y: 16, width: 22, height: 16)),
        // MARK: MAIN
        ClassicSprite(name: "MAIN_WINDOW_BACKGROUND", sheet: .main, source: ClassicRect(x: 0, y: 0, width: 275, height: 116)),
        // MARK: MONOSTER
        ClassicSprite(name: "MAIN_STEREO", sheet: .monoster, source: ClassicRect(x: 0, y: 12, width: 29, height: 12)),
        ClassicSprite(name: "MAIN_STEREO_SELECTED", sheet: .monoster, source: ClassicRect(x: 0, y: 0, width: 29, height: 12)),
        ClassicSprite(name: "MAIN_MONO", sheet: .monoster, source: ClassicRect(x: 29, y: 12, width: 27, height: 12)),
        ClassicSprite(name: "MAIN_MONO_SELECTED", sheet: .monoster, source: ClassicRect(x: 29, y: 0, width: 27, height: 12)),
        // MARK: NUMBERS
        ClassicSprite(name: "NO_MINUS_SIGN", sheet: .numbers, source: ClassicRect(x: 9, y: 6, width: 5, height: 1)),
        ClassicSprite(name: "MINUS_SIGN", sheet: .numbers, source: ClassicRect(x: 20, y: 6, width: 5, height: 1)),
        ClassicSprite(name: "DIGIT_0", sheet: .numbers, source: ClassicRect(x: 0, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_1", sheet: .numbers, source: ClassicRect(x: 9, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_2", sheet: .numbers, source: ClassicRect(x: 18, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_3", sheet: .numbers, source: ClassicRect(x: 27, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_4", sheet: .numbers, source: ClassicRect(x: 36, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_5", sheet: .numbers, source: ClassicRect(x: 45, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_6", sheet: .numbers, source: ClassicRect(x: 54, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_7", sheet: .numbers, source: ClassicRect(x: 63, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_8", sheet: .numbers, source: ClassicRect(x: 72, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_9", sheet: .numbers, source: ClassicRect(x: 81, y: 0, width: 9, height: 13)),
        // MARK: NUMS_EX
        ClassicSprite(name: "NO_MINUS_SIGN_EX", sheet: .numsEx, source: ClassicRect(x: 90, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "MINUS_SIGN_EX", sheet: .numsEx, source: ClassicRect(x: 99, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_0_EX", sheet: .numsEx, source: ClassicRect(x: 0, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_1_EX", sheet: .numsEx, source: ClassicRect(x: 9, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_2_EX", sheet: .numsEx, source: ClassicRect(x: 18, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_3_EX", sheet: .numsEx, source: ClassicRect(x: 27, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_4_EX", sheet: .numsEx, source: ClassicRect(x: 36, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_5_EX", sheet: .numsEx, source: ClassicRect(x: 45, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_6_EX", sheet: .numsEx, source: ClassicRect(x: 54, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_7_EX", sheet: .numsEx, source: ClassicRect(x: 63, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_8_EX", sheet: .numsEx, source: ClassicRect(x: 72, y: 0, width: 9, height: 13)),
        ClassicSprite(name: "DIGIT_9_EX", sheet: .numsEx, source: ClassicRect(x: 81, y: 0, width: 9, height: 13)),
        // MARK: PLAYPAUS
        ClassicSprite(name: "MAIN_PLAYING_INDICATOR", sheet: .playpaus, source: ClassicRect(x: 0, y: 0, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_PAUSED_INDICATOR", sheet: .playpaus, source: ClassicRect(x: 9, y: 0, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_STOPPED_INDICATOR", sheet: .playpaus, source: ClassicRect(x: 18, y: 0, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_NOT_WORKING_INDICATOR", sheet: .playpaus, source: ClassicRect(x: 36, y: 0, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_WORKING_INDICATOR", sheet: .playpaus, source: ClassicRect(x: 39, y: 0, width: 9, height: 9)),
        // MARK: PLEDIT
        ClassicSprite(name: "PLAYLIST_TOP_TILE", sheet: .pledit, source: ClassicRect(x: 127, y: 21, width: 25, height: 20)),
        ClassicSprite(name: "PLAYLIST_TOP_LEFT_CORNER", sheet: .pledit, source: ClassicRect(x: 0, y: 21, width: 25, height: 20)),
        ClassicSprite(name: "PLAYLIST_TITLE_BAR", sheet: .pledit, source: ClassicRect(x: 26, y: 21, width: 100, height: 20)),
        ClassicSprite(name: "PLAYLIST_TOP_RIGHT_CORNER", sheet: .pledit, source: ClassicRect(x: 153, y: 21, width: 25, height: 20)),
        ClassicSprite(name: "PLAYLIST_TOP_TILE_SELECTED", sheet: .pledit, source: ClassicRect(x: 127, y: 0, width: 25, height: 20)),
        ClassicSprite(name: "PLAYLIST_TOP_LEFT_SELECTED", sheet: .pledit, source: ClassicRect(x: 0, y: 0, width: 25, height: 20)),
        ClassicSprite(name: "PLAYLIST_TITLE_BAR_SELECTED", sheet: .pledit, source: ClassicRect(x: 26, y: 0, width: 100, height: 20)),
        ClassicSprite(name: "PLAYLIST_TOP_RIGHT_CORNER_SELECTED", sheet: .pledit, source: ClassicRect(x: 153, y: 0, width: 25, height: 20)),
        ClassicSprite(name: "PLAYLIST_LEFT_TILE", sheet: .pledit, source: ClassicRect(x: 0, y: 42, width: 12, height: 29)),
        ClassicSprite(name: "PLAYLIST_RIGHT_TILE", sheet: .pledit, source: ClassicRect(x: 31, y: 42, width: 20, height: 29)),
        ClassicSprite(name: "PLAYLIST_BOTTOM_TILE", sheet: .pledit, source: ClassicRect(x: 179, y: 0, width: 25, height: 38)),
        ClassicSprite(name: "PLAYLIST_BOTTOM_LEFT_CORNER", sheet: .pledit, source: ClassicRect(x: 0, y: 72, width: 125, height: 38)),
        ClassicSprite(name: "PLAYLIST_BOTTOM_RIGHT_CORNER", sheet: .pledit, source: ClassicRect(x: 126, y: 72, width: 150, height: 38)),
        ClassicSprite(name: "PLAYLIST_VISUALIZER_BACKGROUND", sheet: .pledit, source: ClassicRect(x: 205, y: 0, width: 75, height: 38)),
        ClassicSprite(name: "PLAYLIST_SHADE_BACKGROUND", sheet: .pledit, source: ClassicRect(x: 72, y: 57, width: 25, height: 14)),
        ClassicSprite(name: "PLAYLIST_SHADE_BACKGROUND_LEFT", sheet: .pledit, source: ClassicRect(x: 72, y: 42, width: 25, height: 14)),
        ClassicSprite(name: "PLAYLIST_SHADE_BACKGROUND_RIGHT", sheet: .pledit, source: ClassicRect(x: 99, y: 57, width: 50, height: 14)),
        ClassicSprite(name: "PLAYLIST_SHADE_BACKGROUND_RIGHT_SELECTED", sheet: .pledit, source: ClassicRect(x: 99, y: 42, width: 50, height: 14)),
        ClassicSprite(name: "PLAYLIST_SCROLL_HANDLE_SELECTED", sheet: .pledit, source: ClassicRect(x: 61, y: 53, width: 8, height: 18)),
        ClassicSprite(name: "PLAYLIST_SCROLL_HANDLE", sheet: .pledit, source: ClassicRect(x: 52, y: 53, width: 8, height: 18)),
        ClassicSprite(name: "PLAYLIST_ADD_URL", sheet: .pledit, source: ClassicRect(x: 0, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_ADD_URL_SELECTED", sheet: .pledit, source: ClassicRect(x: 23, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_ADD_DIR", sheet: .pledit, source: ClassicRect(x: 0, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_ADD_DIR_SELECTED", sheet: .pledit, source: ClassicRect(x: 23, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_ADD_FILE", sheet: .pledit, source: ClassicRect(x: 0, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_ADD_FILE_SELECTED", sheet: .pledit, source: ClassicRect(x: 23, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_REMOVE_ALL", sheet: .pledit, source: ClassicRect(x: 54, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_REMOVE_ALL_SELECTED", sheet: .pledit, source: ClassicRect(x: 77, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_CROP", sheet: .pledit, source: ClassicRect(x: 54, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_CROP_SELECTED", sheet: .pledit, source: ClassicRect(x: 77, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_REMOVE_SELECTED", sheet: .pledit, source: ClassicRect(x: 54, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_REMOVE_SELECTED_SELECTED", sheet: .pledit, source: ClassicRect(x: 77, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_REMOVE_MISC", sheet: .pledit, source: ClassicRect(x: 54, y: 168, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_REMOVE_MISC_SELECTED", sheet: .pledit, source: ClassicRect(x: 77, y: 168, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_INVERT_SELECTION", sheet: .pledit, source: ClassicRect(x: 104, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_INVERT_SELECTION_SELECTED", sheet: .pledit, source: ClassicRect(x: 127, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_SELECT_ZERO", sheet: .pledit, source: ClassicRect(x: 104, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_SELECT_ZERO_SELECTED", sheet: .pledit, source: ClassicRect(x: 127, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_SELECT_ALL", sheet: .pledit, source: ClassicRect(x: 104, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_SELECT_ALL_SELECTED", sheet: .pledit, source: ClassicRect(x: 127, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_SORT_LIST", sheet: .pledit, source: ClassicRect(x: 154, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_SORT_LIST_SELECTED", sheet: .pledit, source: ClassicRect(x: 177, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_FILE_INFO", sheet: .pledit, source: ClassicRect(x: 154, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_FILE_INFO_SELECTED", sheet: .pledit, source: ClassicRect(x: 177, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_MISC_OPTIONS", sheet: .pledit, source: ClassicRect(x: 154, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_MISC_OPTIONS_SELECTED", sheet: .pledit, source: ClassicRect(x: 177, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_NEW_LIST", sheet: .pledit, source: ClassicRect(x: 204, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_NEW_LIST_SELECTED", sheet: .pledit, source: ClassicRect(x: 227, y: 111, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_SAVE_LIST", sheet: .pledit, source: ClassicRect(x: 204, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_SAVE_LIST_SELECTED", sheet: .pledit, source: ClassicRect(x: 227, y: 130, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_LOAD_LIST", sheet: .pledit, source: ClassicRect(x: 204, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_LOAD_LIST_SELECTED", sheet: .pledit, source: ClassicRect(x: 227, y: 149, width: 22, height: 18)),
        ClassicSprite(name: "PLAYLIST_ADD_MENU_BAR", sheet: .pledit, source: ClassicRect(x: 48, y: 111, width: 3, height: 54)),
        ClassicSprite(name: "PLAYLIST_REMOVE_MENU_BAR", sheet: .pledit, source: ClassicRect(x: 100, y: 111, width: 3, height: 72)),
        ClassicSprite(name: "PLAYLIST_SELECT_MENU_BAR", sheet: .pledit, source: ClassicRect(x: 150, y: 111, width: 3, height: 54)),
        ClassicSprite(name: "PLAYLIST_MISC_MENU_BAR", sheet: .pledit, source: ClassicRect(x: 200, y: 111, width: 3, height: 54)),
        ClassicSprite(name: "PLAYLIST_LIST_BAR", sheet: .pledit, source: ClassicRect(x: 250, y: 111, width: 3, height: 54)),
        ClassicSprite(name: "PLAYLIST_CLOSE_SELECTED", sheet: .pledit, source: ClassicRect(x: 52, y: 42, width: 9, height: 9)),
        ClassicSprite(name: "PLAYLIST_COLLAPSE_SELECTED", sheet: .pledit, source: ClassicRect(x: 62, y: 42, width: 9, height: 9)),
        ClassicSprite(name: "PLAYLIST_EXPAND_SELECTED", sheet: .pledit, source: ClassicRect(x: 150, y: 42, width: 9, height: 9)),
        // MARK: EQ_EX
        ClassicSprite(name: "EQ_SHADE_BACKGROUND_SELECTED", sheet: .eqEx, source: ClassicRect(x: 0, y: 0, width: 275, height: 14)),
        ClassicSprite(name: "EQ_SHADE_BACKGROUND", sheet: .eqEx, source: ClassicRect(x: 0, y: 15, width: 275, height: 14)),
        ClassicSprite(name: "EQ_SHADE_VOLUME_SLIDER_LEFT", sheet: .eqEx, source: ClassicRect(x: 1, y: 30, width: 3, height: 7)),
        ClassicSprite(name: "EQ_SHADE_VOLUME_SLIDER_CENTER", sheet: .eqEx, source: ClassicRect(x: 4, y: 30, width: 3, height: 7)),
        ClassicSprite(name: "EQ_SHADE_VOLUME_SLIDER_RIGHT", sheet: .eqEx, source: ClassicRect(x: 7, y: 30, width: 3, height: 7)),
        ClassicSprite(name: "EQ_SHADE_BALANCE_SLIDER_LEFT", sheet: .eqEx, source: ClassicRect(x: 11, y: 30, width: 3, height: 7)),
        ClassicSprite(name: "EQ_SHADE_BALANCE_SLIDER_CENTER", sheet: .eqEx, source: ClassicRect(x: 14, y: 30, width: 3, height: 7)),
        ClassicSprite(name: "EQ_SHADE_BALANCE_SLIDER_RIGHT", sheet: .eqEx, source: ClassicRect(x: 17, y: 30, width: 3, height: 7)),
        ClassicSprite(name: "EQ_MAXIMIZE_BUTTON_ACTIVE", sheet: .eqEx, source: ClassicRect(x: 1, y: 38, width: 9, height: 9)),
        ClassicSprite(name: "EQ_MINIMIZE_BUTTON_ACTIVE", sheet: .eqEx, source: ClassicRect(x: 1, y: 47, width: 9, height: 9)),
        ClassicSprite(name: "EQ_SHADE_CLOSE_BUTTON", sheet: .eqEx, source: ClassicRect(x: 11, y: 38, width: 9, height: 9)),
        ClassicSprite(name: "EQ_SHADE_CLOSE_BUTTON_ACTIVE", sheet: .eqEx, source: ClassicRect(x: 11, y: 47, width: 9, height: 9)),
        // MARK: EQMAIN
        ClassicSprite(name: "EQ_WINDOW_BACKGROUND", sheet: .eqmain, source: ClassicRect(x: 0, y: 0, width: 275, height: 116)),
        ClassicSprite(name: "EQ_TITLE_BAR", sheet: .eqmain, source: ClassicRect(x: 0, y: 149, width: 275, height: 14)),
        ClassicSprite(name: "EQ_TITLE_BAR_SELECTED", sheet: .eqmain, source: ClassicRect(x: 0, y: 134, width: 275, height: 14)),
        ClassicSprite(name: "EQ_SLIDER_BACKGROUND", sheet: .eqmain, source: ClassicRect(x: 13, y: 164, width: 209, height: 129)),
        ClassicSprite(name: "EQ_SLIDER_THUMB", sheet: .eqmain, source: ClassicRect(x: 0, y: 164, width: 11, height: 11)),
        ClassicSprite(name: "EQ_SLIDER_THUMB_SELECTED", sheet: .eqmain, source: ClassicRect(x: 0, y: 176, width: 11, height: 11)),
        ClassicSprite(name: "EQ_CLOSE_BUTTON", sheet: .eqmain, source: ClassicRect(x: 0, y: 116, width: 9, height: 9)),
        ClassicSprite(name: "EQ_CLOSE_BUTTON_ACTIVE", sheet: .eqmain, source: ClassicRect(x: 0, y: 125, width: 9, height: 9)),
        // Technically part of the background, not a sprite; a fallback for
        // EQ_MAXIMIZE_BUTTON_ACTIVE when a skin has no eq_ex.bmp (as upstream).
        ClassicSprite(name: "EQ_MAXIMIZE_BUTTON_ACTIVE_FALLBACK", sheet: .eqmain, source: ClassicRect(x: 254, y: 152, width: 9, height: 9)),
        ClassicSprite(name: "EQ_ON_BUTTON", sheet: .eqmain, source: ClassicRect(x: 10, y: 119, width: 26, height: 12)),
        ClassicSprite(name: "EQ_ON_BUTTON_DEPRESSED", sheet: .eqmain, source: ClassicRect(x: 128, y: 119, width: 26, height: 12)),
        ClassicSprite(name: "EQ_ON_BUTTON_SELECTED", sheet: .eqmain, source: ClassicRect(x: 69, y: 119, width: 26, height: 12)),
        ClassicSprite(name: "EQ_ON_BUTTON_SELECTED_DEPRESSED", sheet: .eqmain, source: ClassicRect(x: 187, y: 119, width: 26, height: 12)),
        ClassicSprite(name: "EQ_AUTO_BUTTON", sheet: .eqmain, source: ClassicRect(x: 36, y: 119, width: 32, height: 12)),
        ClassicSprite(name: "EQ_AUTO_BUTTON_DEPRESSED", sheet: .eqmain, source: ClassicRect(x: 154, y: 119, width: 32, height: 12)),
        ClassicSprite(name: "EQ_AUTO_BUTTON_SELECTED", sheet: .eqmain, source: ClassicRect(x: 95, y: 119, width: 32, height: 12)),
        ClassicSprite(name: "EQ_AUTO_BUTTON_SELECTED_DEPRESSED", sheet: .eqmain, source: ClassicRect(x: 213, y: 119, width: 32, height: 12)),
        ClassicSprite(name: "EQ_GRAPH_BACKGROUND", sheet: .eqmain, source: ClassicRect(x: 0, y: 294, width: 113, height: 19)),
        ClassicSprite(name: "EQ_GRAPH_LINE_COLORS", sheet: .eqmain, source: ClassicRect(x: 115, y: 294, width: 1, height: 19)),
        ClassicSprite(name: "EQ_PRESETS_BUTTON", sheet: .eqmain, source: ClassicRect(x: 224, y: 164, width: 44, height: 12)),
        ClassicSprite(name: "EQ_PRESETS_BUTTON_SELECTED", sheet: .eqmain, source: ClassicRect(x: 224, y: 176, width: 44, height: 12)),
        ClassicSprite(name: "EQ_PREAMP_LINE", sheet: .eqmain, source: ClassicRect(x: 0, y: 314, width: 113, height: 1)),
        // MARK: POSBAR
        ClassicSprite(name: "MAIN_POSITION_SLIDER_BACKGROUND", sheet: .posbar, source: ClassicRect(x: 0, y: 0, width: 248, height: 10)),
        ClassicSprite(name: "MAIN_POSITION_SLIDER_THUMB", sheet: .posbar, source: ClassicRect(x: 248, y: 0, width: 29, height: 10)),
        ClassicSprite(name: "MAIN_POSITION_SLIDER_THUMB_SELECTED", sheet: .posbar, source: ClassicRect(x: 278, y: 0, width: 29, height: 10)),
        // MARK: SHUFREP
        ClassicSprite(name: "MAIN_SHUFFLE_BUTTON", sheet: .shufrep, source: ClassicRect(x: 28, y: 0, width: 47, height: 15)),
        ClassicSprite(name: "MAIN_SHUFFLE_BUTTON_DEPRESSED", sheet: .shufrep, source: ClassicRect(x: 28, y: 15, width: 47, height: 15)),
        ClassicSprite(name: "MAIN_SHUFFLE_BUTTON_SELECTED", sheet: .shufrep, source: ClassicRect(x: 28, y: 30, width: 47, height: 15)),
        ClassicSprite(name: "MAIN_SHUFFLE_BUTTON_SELECTED_DEPRESSED", sheet: .shufrep, source: ClassicRect(x: 28, y: 45, width: 47, height: 15)),
        ClassicSprite(name: "MAIN_REPEAT_BUTTON", sheet: .shufrep, source: ClassicRect(x: 0, y: 0, width: 28, height: 15)),
        ClassicSprite(name: "MAIN_REPEAT_BUTTON_DEPRESSED", sheet: .shufrep, source: ClassicRect(x: 0, y: 15, width: 28, height: 15)),
        ClassicSprite(name: "MAIN_REPEAT_BUTTON_SELECTED", sheet: .shufrep, source: ClassicRect(x: 0, y: 30, width: 28, height: 15)),
        ClassicSprite(name: "MAIN_REPEAT_BUTTON_SELECTED_DEPRESSED", sheet: .shufrep, source: ClassicRect(x: 0, y: 45, width: 28, height: 15)),
        ClassicSprite(name: "MAIN_EQ_BUTTON", sheet: .shufrep, source: ClassicRect(x: 0, y: 61, width: 23, height: 12)),
        ClassicSprite(name: "MAIN_EQ_BUTTON_SELECTED", sheet: .shufrep, source: ClassicRect(x: 0, y: 73, width: 23, height: 12)),
        ClassicSprite(name: "MAIN_EQ_BUTTON_DEPRESSED", sheet: .shufrep, source: ClassicRect(x: 46, y: 61, width: 23, height: 12)),
        ClassicSprite(name: "MAIN_EQ_BUTTON_DEPRESSED_SELECTED", sheet: .shufrep, source: ClassicRect(x: 46, y: 73, width: 23, height: 12)),
        ClassicSprite(name: "MAIN_PLAYLIST_BUTTON", sheet: .shufrep, source: ClassicRect(x: 23, y: 61, width: 23, height: 12)),
        ClassicSprite(name: "MAIN_PLAYLIST_BUTTON_SELECTED", sheet: .shufrep, source: ClassicRect(x: 23, y: 73, width: 23, height: 12)),
        ClassicSprite(name: "MAIN_PLAYLIST_BUTTON_DEPRESSED", sheet: .shufrep, source: ClassicRect(x: 69, y: 61, width: 23, height: 12)),
        ClassicSprite(name: "MAIN_PLAYLIST_BUTTON_DEPRESSED_SELECTED", sheet: .shufrep, source: ClassicRect(x: 69, y: 73, width: 23, height: 12)),
        // MARK: TITLEBAR
        ClassicSprite(name: "MAIN_TITLE_BAR", sheet: .titlebar, source: ClassicRect(x: 27, y: 15, width: 275, height: 14)),
        ClassicSprite(name: "MAIN_TITLE_BAR_SELECTED", sheet: .titlebar, source: ClassicRect(x: 27, y: 0, width: 275, height: 14)),
        ClassicSprite(name: "MAIN_EASTER_EGG_TITLE_BAR", sheet: .titlebar, source: ClassicRect(x: 27, y: 72, width: 275, height: 14)),
        ClassicSprite(name: "MAIN_EASTER_EGG_TITLE_BAR_SELECTED", sheet: .titlebar, source: ClassicRect(x: 27, y: 57, width: 275, height: 14)),
        ClassicSprite(name: "MAIN_OPTIONS_BUTTON", sheet: .titlebar, source: ClassicRect(x: 0, y: 0, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_OPTIONS_BUTTON_DEPRESSED", sheet: .titlebar, source: ClassicRect(x: 0, y: 9, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_MINIMIZE_BUTTON", sheet: .titlebar, source: ClassicRect(x: 9, y: 0, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_MINIMIZE_BUTTON_DEPRESSED", sheet: .titlebar, source: ClassicRect(x: 9, y: 9, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_SHADE_BUTTON", sheet: .titlebar, source: ClassicRect(x: 0, y: 18, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_SHADE_BUTTON_DEPRESSED", sheet: .titlebar, source: ClassicRect(x: 9, y: 18, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_CLOSE_BUTTON", sheet: .titlebar, source: ClassicRect(x: 18, y: 0, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_CLOSE_BUTTON_DEPRESSED", sheet: .titlebar, source: ClassicRect(x: 18, y: 9, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_CLUTTER_BAR_BACKGROUND", sheet: .titlebar, source: ClassicRect(x: 304, y: 0, width: 8, height: 43)),
        ClassicSprite(name: "MAIN_CLUTTER_BAR_BACKGROUND_DISABLED", sheet: .titlebar, source: ClassicRect(x: 312, y: 0, width: 8, height: 43)),
        ClassicSprite(name: "MAIN_CLUTTER_BAR_BUTTON_O_SELECTED", sheet: .titlebar, source: ClassicRect(x: 304, y: 47, width: 8, height: 8)),
        ClassicSprite(name: "MAIN_CLUTTER_BAR_BUTTON_A_SELECTED", sheet: .titlebar, source: ClassicRect(x: 312, y: 55, width: 8, height: 7)),
        ClassicSprite(name: "MAIN_CLUTTER_BAR_BUTTON_I_SELECTED", sheet: .titlebar, source: ClassicRect(x: 320, y: 62, width: 8, height: 7)),
        ClassicSprite(name: "MAIN_CLUTTER_BAR_BUTTON_D_SELECTED", sheet: .titlebar, source: ClassicRect(x: 328, y: 69, width: 8, height: 8)),
        ClassicSprite(name: "MAIN_CLUTTER_BAR_BUTTON_V_SELECTED", sheet: .titlebar, source: ClassicRect(x: 336, y: 77, width: 8, height: 7)),
        ClassicSprite(name: "MAIN_SHADE_BACKGROUND", sheet: .titlebar, source: ClassicRect(x: 27, y: 42, width: 275, height: 14)),
        ClassicSprite(name: "MAIN_SHADE_BACKGROUND_SELECTED", sheet: .titlebar, source: ClassicRect(x: 27, y: 29, width: 275, height: 14)),
        ClassicSprite(name: "MAIN_SHADE_BUTTON_SELECTED", sheet: .titlebar, source: ClassicRect(x: 0, y: 27, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_SHADE_BUTTON_SELECTED_DEPRESSED", sheet: .titlebar, source: ClassicRect(x: 9, y: 27, width: 9, height: 9)),
        ClassicSprite(name: "MAIN_SHADE_POSITION_BACKGROUND", sheet: .titlebar, source: ClassicRect(x: 0, y: 36, width: 17, height: 7)),
        ClassicSprite(name: "MAIN_SHADE_POSITION_THUMB", sheet: .titlebar, source: ClassicRect(x: 20, y: 36, width: 3, height: 7)),
        ClassicSprite(name: "MAIN_SHADE_POSITION_THUMB_LEFT", sheet: .titlebar, source: ClassicRect(x: 17, y: 36, width: 3, height: 7)),
        ClassicSprite(name: "MAIN_SHADE_POSITION_THUMB_RIGHT", sheet: .titlebar, source: ClassicRect(x: 23, y: 36, width: 3, height: 7)),
        // MARK: VOLUME
        ClassicSprite(name: "MAIN_VOLUME_BACKGROUND", sheet: .volume, source: ClassicRect(x: 0, y: 0, width: 68, height: 420)),
        ClassicSprite(name: "MAIN_VOLUME_THUMB", sheet: .volume, source: ClassicRect(x: 15, y: 422, width: 14, height: 11)),
        ClassicSprite(name: "MAIN_VOLUME_THUMB_SELECTED", sheet: .volume, source: ClassicRect(x: 0, y: 422, width: 14, height: 11)),
    ]

    /// By name; nil for a name the catalogue does not hold.
    public static func sprite(_ name: String) -> ClassicSprite? {
        byName[name]
    }

    /// The sprites of one sheet, in the reference's order.
    public static func sprites(of sheet: ClassicSheet) -> [ClassicSprite] {
        all.filter { $0.sheet == sheet }
    }

    /// Whether a sprite lies entirely inside a sheet of this size (a short sheet loses only the
    /// sprites that do not fit, not the others).
    public static func fits(_ sprite: ClassicSprite, sheetWidth: Int, sheetHeight: Int) -> Bool {
        let r = sprite.source
        guard r.x >= 0, r.y >= 0, r.width > 0, r.height > 0 else { return false }
        return r.x + r.width <= sheetWidth && r.y + r.height <= sheetHeight
    }

    /// Built once from `all`, so `sprite(_:)` is a dictionary lookup, not a search.
    private static let byName: [String: ClassicSprite] = {
        var table: [String: ClassicSprite] = [:]
        for sprite in all { table[sprite.name] = sprite }
        return table
    }()
}

/// The glyph table of TEXT.BMP: a grid of cells 5 pixels wide and 6 pixels high.
public enum ClassicGlyphs {
    public static let width = 5, height = 6

    /// Every entry of the reference's FONT_LOOKUP. Upper- and lower-case Latin letters share a
    /// glyph, so only the lower-case letter is a key; Å, Ö and Ä are looked up as they are, and
    /// their lower-case forms give the same cells. The reference's UTF8_ELLIPSIS is "…" (U+2026).
    /// "<" and "{" share the cell of "[", ">" and "}" that of "]".
    private static let table: [Character: (row: Int, column: Int)] = [
        "a": (0, 0), "b": (0, 1), "c": (0, 2), "d": (0, 3), "e": (0, 4), "f": (0, 5),
        "g": (0, 6), "h": (0, 7), "i": (0, 8), "j": (0, 9), "k": (0, 10), "l": (0, 11),
        "m": (0, 12), "n": (0, 13), "o": (0, 14), "p": (0, 15), "q": (0, 16), "r": (0, 17),
        "s": (0, 18), "t": (0, 19), "u": (0, 20), "v": (0, 21), "w": (0, 22), "x": (0, 23),
        "y": (0, 24), "z": (0, 25), "\"": (0, 26), "@": (0, 27), " ": (0, 30),
        "0": (1, 0), "1": (1, 1), "2": (1, 2), "3": (1, 3), "4": (1, 4), "5": (1, 5),
        "6": (1, 6), "7": (1, 7), "8": (1, 8), "9": (1, 9), "…": (1, 10), ".": (1, 11),
        ":": (1, 12), "(": (1, 13), ")": (1, 14), "-": (1, 15), "'": (1, 16), "!": (1, 17),
        "_": (1, 18), "+": (1, 19), "\\": (1, 20), "/": (1, 21), "[": (1, 22), "]": (1, 23),
        "^": (1, 24), "&": (1, 25), "%": (1, 26), ",": (1, 27), "=": (1, 28), "$": (1, 29),
        "#": (1, 30),
        "Å": (2, 0), "Ö": (2, 1), "Ä": (2, 2), "?": (2, 3), "*": (2, 4),
        "å": (2, 0), "ö": (2, 1), "ä": (2, 2),
        "<": (1, 22), "{": (1, 22), ">": (1, 23), "}": (1, 23),
    ]

    /// The cell of a character in TEXT.BMP, or nil when the sheet has no glyph for it. Lower-case
    /// and upper-case Latin letters share a glyph.
    public static func cell(for character: Character) -> (row: Int, column: Int)? {
        if let cell = table[character] { return cell }
        // "A" gives the cell of "a"; Å, Ö, Ä are looked up as they are, and their lower-case
        // forms are keys of the table too.
        let lowered = character.lowercased()
        if lowered.count == 1, let only = lowered.first, let cell = table[only] { return cell }
        return nil
    }

    /// The rectangle of that cell: x = column × 5, y = row × 6.
    public static func source(for character: Character) -> ClassicRect? {
        guard let (row, column) = cell(for: character) else { return nil }
        return ClassicRect(x: column * width, y: row * height, width: width, height: height)
    }

    // MARK: Folded text

    /// The six characters `fold` keeps as they are: they have glyphs of their own (row 2 of the
    /// table), so their accents must not be dropped.
    private static let keptCharacters: Set<Character> = ["Å", "Ö", "Ä", "å", "ö", "ä"]

    /// The characters `fold` replaces outright, after per-character accent folding: the ligatures
    /// and strokes the table has no key for, and the curly quotes and the dashes. "…" is not here
    /// — it keeps its glyph — and the spaces are caught before this table, by the tab check and
    /// by the Unicode category.
    private static let replacements: [Character: String] = [
        "\u{00DF}": "ss", "\u{00C6}": "AE", "\u{00E6}": "AE", "\u{0152}": "OE", "\u{0153}": "OE",
        "\u{00D8}": "O", "\u{00F8}": "O", "\u{0141}": "L", "\u{0142}": "L",
        // ‘ ’ ‚ ′ and “ ” „ ″, written as escapes so that no editor straightens them.
        "\u{2018}": "'", "\u{2019}": "'", "\u{201A}": "'", "\u{2032}": "'",
        "\u{201C}": "\"", "\u{201D}": "\"", "\u{201E}": "\"", "\u{2033}": "\"",
        // – — ‒ −
        "\u{2013}": "-", "\u{2014}": "-", "\u{2012}": "-", "\u{2212}": "-",
    ]

    /// The text as TEXT.BMP can show it: every character folded to a glyph the sheet holds, or
    /// dropped to the closest character that has one. The six characters with glyphs of their own
    /// (Å, Ö, Ä and their lower-case forms) are kept; each other character is folded with
    /// `[.diacriticInsensitive, .widthInsensitive]` ("é" → "e", "Ｂ" → "B"), then looked up in the
    /// replacement table ("ß" → "ss", curly quotes and dashes → their plain forms, every space —
    /// tab, non-breaking, the Unicode spaces — → " "). "…" is kept. The character count is kept
    /// where possible: only the replacements that grow (ß, Æ, Œ) add one.
    public static func fold(_ text: String) -> String {
        var folded = String()
        for character in text {
            folded += foldedCharacter(character)
        }
        return folded
    }

    /// One character of `fold`: the kept set first, then the tab, the non-breaking space and the
    /// other Unicode spaces, then the replacement table, then the accent folding itself.
    private static func foldedCharacter(_ character: Character) -> String {
        if keptCharacters.contains(character) { return String(character) }
        if character == "\t" { return " " }
        // The spaces: the tab and the non-breaking space above, and every character of the
        // Unicode category .space — the ogham space mark, the various-width spaces, the narrow
        // no-break space, the mathematical and ideographic spaces. The other control characters
        // are not spaces and stay as they are; a character without a glyph draws a space anyway.
        if character.unicodeScalars.count == 1,
           character.unicodeScalars.first?.properties.generalCategory == .spaceSeparator {
            return " "
        }
        if let replacement = replacements[character] { return replacement }
        let folded = String(character).folding(options: [.diacriticInsensitive, .widthInsensitive],
                                               locale: nil)
        return folded.isEmpty ? String(character) : folded
    }

    /// Whether every character of `fold(text)` has a glyph, so the sheet can show the text as it
    /// is. The empty text is covered.
    public static func covers(_ text: String) -> Bool {
        for character in fold(text) where cell(for: character) == nil {
            return false
        }
        return true
    }

    // MARK: Colours

    /// The two colours TEXT.BMP is drawn in: `paper`, the background, read as the top-left pixel
    /// of the cell of " " (row 0, column 30); `ink`, the most frequent colour of the pixels of
    /// the cells of "a"…"z" that is not the paper (a tie goes to the colour met first, row by
    /// row). Nil when the skin has no TEXT.BMP, when the sheet is too short for those cells
    /// (155 × 6 pixels at least), or when every pixel of "a"…"z" is the paper.
    public static func colours(_ skin: ClassicSkin) -> (ink: ClassicColor, paper: ClassicColor)? {
        guard let sheet = skin.sheets[.text],
              sheet.width >= 155, sheet.height >= 6 else { return nil }
        let paperStart = 4 * (0 * sheet.width + 150)
        let paper = ClassicColor(red: sheet.pixels[paperStart], green: sheet.pixels[paperStart + 1],
                                 blue: sheet.pixels[paperStart + 2])
        // ClassicColor is Equatable but not Hashable, so the colours are counted under their
        // packed RGB: red × 65536 + green × 256 + blue.
        let paperKey = Int(paper.red) << 16 | Int(paper.green) << 8 | Int(paper.blue)
        // The cells of "a"…"z": row 0, columns 0…25, x 0…129, row by row. The colours counted,
        // in the order they are met; a colour already counted only gets its count raised.
        var counted = [Int: Int]()
        var order = [(key: Int, colour: ClassicColor)]()
        for y in 0 ..< 6 {
            for x in 0 ..< 130 {
                let at = 4 * (y * sheet.width + x)
                let colour = ClassicColor(red: sheet.pixels[at], green: sheet.pixels[at + 1],
                                          blue: sheet.pixels[at + 2])
                let key = Int(colour.red) << 16 | Int(colour.green) << 8 | Int(colour.blue)
                guard key != paperKey else { continue }
                if let count = counted[key] {
                    counted[key] = count + 1
                } else {
                    counted[key] = 1
                    order.append((key: key, colour: colour))
                }
            }
        }
        // The most frequent non-paper colour; `max(by:)` keeps the first of equally maximum
        // elements, and `order` is in the order the colours were met, row by row.
        guard let ink = order.max(by: { (counted[$0.key] ?? 0) < (counted[$1.key] ?? 0) })?.colour
        else {
            return nil
        }
        return (ink: ink, paper: paper)
    }
}