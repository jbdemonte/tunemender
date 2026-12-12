import Foundation
import XCTest
@testable import TuneMenderCore

/// Tests for `ClassicJSON`, the reader of task 084's A2. Every document is written as the bytes
/// the grammar asks for; the expected values are hand-computed from those bytes, and the escapes
/// are written the way a JSON file writes them (a backslash, then the letter or the hex digits),
/// so `"\\n"` here is the four document bytes 22 5C 6E 22.
final class ClassicJSONTests: XCTestCase {
    // MARK: Helpers

    private func expect(_ data: Data, _ error: ClassicJSONError, maxBytes: Int = 256 * 1024,
                        maxDepth: Int = 32, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ClassicJSON.parse(data, maxBytes: maxBytes, maxDepth: maxDepth),
                             file: file, line: line) { thrown in
            XCTAssertEqual(thrown as? ClassicJSONError, error, file: file, line: line)
        }
    }

    // MARK: Values

    func testScalars() throws {
        XCTAssertEqual(try ClassicJSON.parse(Data("null".utf8)), .null)
        XCTAssertEqual(try ClassicJSON.parse(Data("true".utf8)), .bool(true))
        XCTAssertEqual(try ClassicJSON.parse(Data("false".utf8)), .bool(false))
        XCTAssertEqual(try ClassicJSON.parse(Data("0".utf8)), .number("0"))
        XCTAssertEqual(try ClassicJSON.parse(Data("-0".utf8)), .number("-0"))
        XCTAssertEqual(try ClassicJSON.parse(Data("42".utf8)), .number("42"))
        XCTAssertEqual(try ClassicJSON.parse(Data("\"hi\"".utf8)), .string("hi"))
    }

    func testObjectKeepsTheFileOrder() throws {
        let value = try ClassicJSON.parse(Data("{\"b\": 1, \"a\": [true, null], \"c\": {}}".utf8))
        guard case .object(let entries) = value else { return XCTFail("expected an object") }
        XCTAssertEqual(entries.map(\.key), ["b", "a", "c"])
        XCTAssertEqual(entries[0].value, .number("1"))
        guard case .array(let items) = entries[1].value else { return XCTFail("expected an array") }
        XCTAssertEqual(items, [.bool(true), .null])
        XCTAssertEqual(entries[2].value, .object([]))
    }

    func testEmptyContainersAndWhitespace() throws {
        XCTAssertEqual(try ClassicJSON.parse(Data("{}".utf8)), .object([]))
        XCTAssertEqual(try ClassicJSON.parse(Data("[]".utf8)), .array([]))
        XCTAssertEqual(try ClassicJSON.parse(Data("{ }".utf8)), .object([]))
        XCTAssertEqual(try ClassicJSON.parse(Data("[ ]".utf8)), .array([]))
        XCTAssertEqual(try ClassicJSON.parse(Data("\t\r\n { \"a\" :\t1 ,\"b\" :\n2 } ".utf8)),
                       .object([(key: "a", value: .number("1")),
                                (key: "b", value: .number("2"))]))
    }

    // MARK: Strings and escapes

    func testStringEscapesDecode() throws {
        // The one-letter escapes: a quote, a backslash, a slash, and the control characters
        // their letters name (backspace, form feed, line feed, carriage return, tab).
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\\"\\\\\\/\\b\\f\"".utf8)),
                       .string("\"\\/\u{8}\u{0C}"))
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\n\\r\\t\"".utf8)), .string("\n\r\t"))
        // The unicode escapes, including the ones the grammar would otherwise refuse raw.
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\n\"".utf8)), .string("\n"))
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\u0000\"".utf8)), .string("\u{0}"))
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\u0001\"".utf8)), .string("\u{1}"))
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\u001F\"".utf8)), .string("\u{1F}"))
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\u00e9\"".utf8)), .string("\u{e9}"))
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\u00E9\"".utf8)), .string("\u{e9}"))
    }

    func testRawControlCharactersAreRefused() {
        // A control character raw inside the string: refused, while the escaped ones decode
        // (the test above). U+0000, U+000A and U+001F, written as the bytes the file would hold.
        expect(Data([0x22, 0x00, 0x22]), .malformed)
        expect(Data([0x22, 0x0A, 0x22]), .malformed)
        expect(Data([0x22, 0x1F, 0x22]), .malformed)
        // The same three escaped: decoded.
        XCTAssertEqual(try? ClassicJSON.parse(Data([0x22, 0x5C, 0x6E, 0x22])), .string("\n"))
        XCTAssertEqual(try? ClassicJSON.parse(Data([0x22, 0x5C, 0x75, 0x30, 0x30, 0x30, 0x30, 0x22])),
                       .string("\u{0}"))
    }

    func testSurrogates() throws {
        // A valid pair: U+1F600 is D83D DE00, and the pair encodes as the four UTF-8 bytes of
        // the code point.
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\ud83d\\ude00\"".utf8)),
                       .string("\u{1F600}"))
        // A pair written in lower-case hex digits is the same code point.
        XCTAssertEqual(try ClassicJSON.parse(Data("\"\\ud83d\\ude00\"".utf8)),
                       .string("\u{1F600}"))
        // A lone high surrogate, and a high one whose second escape is not a low surrogate.
        expect(Data("\"\\ud83d\"".utf8), .malformed)
        expect(Data("\"\\ud83d\\u0041\"".utf8), .malformed)
        expect(Data("\"\\ud83dx\"".utf8), .malformed)
        // A lone low surrogate.
        expect(Data("\"\\ude00\"".utf8), .malformed)
        // A truncated escape.
        expect(Data("\"\\ud83".utf8), .malformed)
        expect(Data("\"\\u00".utf8), .malformed)
    }

    // MARK: Numbers

    func testNumbersKeepTheirLexemes() throws {
        XCTAssertEqual(try ClassicJSON.parse(Data("2".utf8)), .number("2"))
        XCTAssertEqual(try ClassicJSON.parse(Data("-3".utf8)), .number("-3"))
        XCTAssertEqual(try ClassicJSON.parse(Data("2.0".utf8)), .number("2.0"))
        XCTAssertEqual(try ClassicJSON.parse(Data("2e0".utf8)), .number("2e0"))
        XCTAssertEqual(try ClassicJSON.parse(Data("1E+10".utf8)), .number("1E+10"))
        XCTAssertEqual(try ClassicJSON.parse(Data("-1.5e-3".utf8)), .number("-1.5e-3"))
        XCTAssertEqual(try ClassicJSON.parse(Data("0.0".utf8)), .number("0.0"))
        XCTAssertEqual(try ClassicJSON.parse(Data("1234567890".utf8)), .number("1234567890"))
    }

    func testIntegerReadsOnlyPlainIntegers() throws {
        XCTAssertEqual(ClassicJSONValue.number("2").integer, 2)
        XCTAssertEqual(ClassicJSONValue.number("-3").integer, -3)
        XCTAssertEqual(ClassicJSONValue.number("0").integer, 0)
        XCTAssertEqual(ClassicJSONValue.number("123456789").integer, 123_456_789)
        // Nine digits is the most the property reads; a tenth is not an Int lexeme here.
        XCTAssertNil(ClassicJSONValue.number("1234567890").integer)
        // No fraction, no exponent: "2.0" and "2e0" are not integers.
        XCTAssertNil(ClassicJSONValue.number("2.0").integer)
        XCTAssertNil(ClassicJSONValue.number("2e0").integer)
        XCTAssertNil(ClassicJSONValue.number("-2.5").integer)
        // The grammar refuses these, and the property must not trap on them either.
        XCTAssertNil(ClassicJSONValue.number("").integer)
        XCTAssertNil(ClassicJSONValue.number("-").integer)
        // "01" is refused by the grammar (testMalformedTokens below), so the reader never
        // produces it; the property itself reads any 1 to 9 digits, leading zero included.
        XCTAssertEqual(ClassicJSONValue.number("01").integer, 1)
        // Not a number at all.
        XCTAssertNil(ClassicJSONValue.string("2").integer)
        XCTAssertNil(ClassicJSONValue.null.integer)
        XCTAssertNil(ClassicJSONValue.bool(true).integer)
        // A 400-digit number: far over nine digits, nil, and never a trap.
        let fourHundred = String(repeating: "9", count: 400)
        XCTAssertNil(ClassicJSONValue.number(fourHundred).integer)
        let parsed = try ClassicJSON.parse(Data(fourHundred.utf8))
        XCTAssertEqual(parsed, .number(fourHundred))
        XCTAssertNil(parsed.integer)
    }

    // MARK: Depth

    func testDepthCountsContainers() throws {
        // A scalar at the root is depth 0, so any maxDepth admits it — even none.
        XCTAssertEqual(try ClassicJSON.parse(Data("1".utf8), maxDepth: 0), .number("1"))
        // The root object or array is depth 1.
        XCTAssertEqual(try ClassicJSON.parse(Data("[1]".utf8), maxDepth: 1), .array([.number("1")]))
        // Thirty-two nested containers, the default: accepted.
        let nested = String(repeating: "[", count: 32) + "1" + String(repeating: "]", count: 32)
        let value = try ClassicJSON.parse(Data(nested.utf8))
        var depth = 0
        var current = value
        while case .array(let items) = current {
            depth += 1
            current = items[0]
        }
        XCTAssertEqual(depth, 32)
        XCTAssertEqual(current, .number("1"))
        // Thirty-three: one too deep.
        let tooDeep = String(repeating: "[", count: 33) + "1" + String(repeating: "]", count: 33)
        expect(Data(tooDeep.utf8), .tooDeep)
        // The same document at maxDepth 33: accepted.
        XCTAssertNoThrow(try ClassicJSON.parse(Data(tooDeep.utf8), maxDepth: 33))
        // A scalar nested inside containers counts its container, not itself: thirty-two arrays
        // around a scalar are depth 32.
        XCTAssertEqual(try ClassicJSON.parse(Data(nested.utf8), maxDepth: 32), value)
        expect(Data(tooDeep.utf8), .tooDeep)
    }

    func testMaxDepthZeroRefusesContainers() {
        expect(Data("[]".utf8), .tooDeep, maxDepth: 0)
        expect(Data("{}".utf8), .tooDeep, maxDepth: 0)
        expect(Data("[[]]".utf8), .tooDeep, maxDepth: 0)
        // A scalar at the root is not a container, so maxDepth 0 still admits it.
        XCTAssertEqual(try? ClassicJSON.parse(Data("1".utf8), maxDepth: 0), .number("1"))
    }

    // MARK: Size, duplicates, trailing bytes, UTF-8, BOM

    func testSizeLimit() throws {
        // "[1, 2, 3]" is nine bytes.
        let document = Data("[1, 2, 3]".utf8)
        XCTAssertEqual(document.count, 9)
        // Exactly maxBytes is admitted; one byte short of that is tooLarge.
        XCTAssertEqual(try ClassicJSON.parse(document, maxBytes: 9),
                       .array([.number("1"), .number("2"), .number("3")]))
        expect(document, .tooLarge, maxBytes: 8)
        // The default bound is 256 KiB: a document of exactly that size parses (spaces around
        // the value are whitespace), one byte over is refused.
        let exactly = Data(repeating: 0x20, count: 256 * 1024 - 1) + Data("1".utf8)
        XCTAssertEqual(try ClassicJSON.parse(exactly).integer, 1)
        expect(exactly + Data([0x20]), .tooLarge)
    }

    func testDuplicateKeys() throws {
        expect(Data("{\"a\": 1, \"a\": 2}".utf8), .duplicateKey("a"))
        // At any depth: inside an array, inside an object inside an object.
        expect(Data("{\"b\": [{\"a\": 1, \"a\": 2}]}".utf8), .duplicateKey("a"))
        expect(Data("{\"b\": {\"c\": {\"a\": 1, \"a\": 2}}}".utf8), .duplicateKey("a"))
        // Through an escape: a letter and its unicode escape are the same key, and the report
        // names the key.
        expect(Data("{\"a\": 1, \"\\u0061\": 2}".utf8), .duplicateKey("a"))
        // Two different objects may hold the same key; one object may not.
        XCTAssertEqual(try ClassicJSON.parse(Data("{\"x\": {\"a\": 1}, \"y\": {\"a\": 2}}".utf8)),
                       .object([(key: "x", value: .object([(key: "a", value: .number("1"))])),
                                (key: "y", value: .object([(key: "a", value: .number("2"))]))]))
    }

    func testTrailingGarbage() {
        expect(Data("1 2".utf8), .malformed)
        expect(Data("[] x".utf8), .malformed)
        expect(Data("{}{}".utf8), .malformed)
        expect(Data("tru".utf8), .malformed)
        expect(Data("truex".utf8), .malformed)
        expect(Data("".utf8), .malformed)
        expect(Data("   ".utf8), .malformed)
        // Whitespace after the value is fine.
        XCTAssertEqual(try? ClassicJSON.parse(Data("1  \t ".utf8)), .number("1"))
    }

    func testMalformedTokens() {
        // Numbers the grammar refuses.
        expect(Data("-".utf8), .malformed)
        expect(Data("-a".utf8), .malformed)
        expect(Data("01".utf8), .malformed)
        expect(Data("1.".utf8), .malformed)
        expect(Data(".5".utf8), .malformed)
        expect(Data("1e".utf8), .malformed)
        expect(Data("1e+".utf8), .malformed)
        expect(Data("+1".utf8), .malformed)
        // Strings the grammar refuses.
        expect(Data("\"unterminated".utf8), .malformed)
        expect(Data("\"\\q\"".utf8), .malformed)
        expect(Data("\"\\u00zz\"".utf8), .malformed)
        expect(Data("[1,]".utf8), .malformed)
        expect(Data("[1 2]".utf8), .malformed)
        expect(Data("{\"a\" 1}".utf8), .malformed)
        expect(Data("{\"a\": }".utf8), .malformed)
        expect(Data("{a: 1}".utf8), .malformed)
        expect(Data("[1]]".utf8), .malformed)
        // Literals must be exact.
        expect(Data("nulll".utf8), .malformed)
        expect(Data("True".utf8), .malformed)
        expect(Data("n".utf8), .malformed)
    }

    func testInvalidUTF8() {
        // A continuation byte with no lead, an over-long encoding, a two-byte sequence cut in
        // half, and a four-byte sequence over the range: all malformed, inside a string.
        expect(Data([0x22, 0x80, 0x22]), .malformed)
        expect(Data([0x22, 0xC0, 0x80, 0x22]), .malformed)
        expect(Data([0x22, 0xC3, 0x22]), .malformed)
        expect(Data([0x22, 0xF4, 0x90, 0x80, 0x80, 0x22]), .malformed)
        // Valid UTF-8 next to the escapes decodes.
        XCTAssertEqual(try? ClassicJSON.parse(Data([0x22, 0xC3, 0xA9, 0x22])), .string("\u{e9}"))
        // A BOM followed by invalid UTF-8 is still malformed.
        expect(Data([0xEF, 0xBB, 0xBF, 0x22, 0xFF, 0x22]), .malformed)
    }

    func testDepthAskedOverTheCeilingIsCapped() throws {
        // The parser is recursive: whatever depth is asked, more than 256 nested containers is
        // too deep, and 256 is still read.
        let deep = Data(String(repeating: "[", count: 300).utf8) + Data("0".utf8)
            + Data(String(repeating: "]", count: 300).utf8)
        XCTAssertThrowsError(try ClassicJSON.parse(deep, maxDepth: 100_000)) { thrown in
            XCTAssertEqual(thrown as? ClassicJSONError, .tooDeep)
        }
        let ceiling = Data(String(repeating: "[", count: 256).utf8) + Data("0".utf8)
            + Data(String(repeating: "]", count: 256).utf8)
        XCTAssertNoThrow(try ClassicJSON.parse(ceiling, maxDepth: 100_000))
    }

    func testBOMIsSkipped() throws {
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        XCTAssertEqual(try ClassicJSON.parse(Data(bom + Array("{\"a\": 1}".utf8))),
                       .object([(key: "a", value: .number("1"))]))
        XCTAssertEqual(try ClassicJSON.parse(Data(bom + Array("1".utf8))), .number("1"))
        // A document that is only a BOM: no value, malformed.
        expect(Data(bom), .malformed)
        // EF BB BF is also valid UTF-8 for U+FEFF; only a leading one is skipped, and a BOM in
        // the middle of a string is just the character.
        XCTAssertEqual(try? ClassicJSON.parse(Data([0x22, 0xEF, 0xBB, 0xBF, 0x22])),
                       .string("\u{FEFF}"))
    }
}