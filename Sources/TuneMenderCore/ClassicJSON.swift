import Foundation

/// Why an untrusted JSON document was refused. Each case says what went wrong.
public enum ClassicJSONError: Error, Equatable {
    /// The document is over the caller's `maxBytes`.
    case tooLarge
    /// Containers are nested deeper than the caller's `maxDepth`.
    case tooDeep
    /// Not RFC 8259 JSON: a bad token, a bad string, a bad number, invalid UTF-8, or bytes
    /// after the value.
    case malformed
    /// The same key appeared twice in one object. The key is carried, unescaped, so the report
    /// can name it.
    case duplicateKey(String)
}

/// A parsed JSON document. Objects keep their keys in the file's order (dictionaries lose it,
/// and the manifests read order in several places). Numbers keep their lexeme as written:
/// `integer` reads the plain ones and everything else — fractions, exponents, huge values —
/// stays a string, so nothing is lost and nothing traps.
public indirect enum ClassicJSONValue: Sendable {
    /// Key–value pairs in the file's order.
    case object([(key: String, value: ClassicJSONValue)])
    /// Values in order.
    case array([ClassicJSONValue])
    /// A string with every escape decoded, `\uXXXX` and surrogate pairs included.
    case string(String)
    case bool(Bool)
    case null
    /// A number as the lexeme the file wrote.
    case number(String)
}

/// The bounded JSON reader for Classic skin data (the HD manifests of task 084). Skin data
/// comes from the internet, so every byte is untrusted: the reader is bounded by size and
/// nesting, never force-unwraps or force-converts, and any byte the grammar does not allow is
/// `malformed`. RFC 8259: UTF-8 with a leading BOM skipped, strings with every escape, numbers
/// kept as lexemes.
public enum ClassicJSON {
    /// Parses `data` as one JSON value. `maxBytes` bounds the document (over it is `tooLarge`);
    /// `maxDepth` bounds container nesting — a scalar at the root is depth 0, the root object or
    /// array depth 1, each nested container one more, and more than `maxDepth` is `tooDeep`. A
    /// `maxDepth` over 256 counts as 256: the parser is recursive and the stack stays safe.
    /// Anything else in the grammar or the UTF-8 is `malformed`.
    public static func parse(_ data: Data, maxBytes: Int = 256 * 1024, maxDepth: Int = 32) throws -> ClassicJSONValue {
        guard data.count <= maxBytes else { throw ClassicJSONError.tooLarge }
        // The copy is bounded by `maxBytes` and keeps indexing simple and slice-safe, the way
        // the BMP and PNG readers copy.
        var parser = ClassicJSONParser(bytes: [UInt8](data))
        // The parser is recursive: whatever the caller asks, nesting stays within 256 so the stack
        // cannot run out (the manifest asks 32).
        return try parser.parse(maxDepth: min(maxDepth, 256))
    }
}

/// Two values are equal when they have the same kind and the same contents: objects compare their
/// pairs in order (keys and values), numbers their lexemes ("2" and "2.0" differ).
extension ClassicJSONValue: Equatable {
    public static func == (lhs: ClassicJSONValue, rhs: ClassicJSONValue) -> Bool {
        switch (lhs, rhs) {
        case let (.object(left), .object(right)):
            guard left.count == right.count else { return false }
            for (a, b) in zip(left, right) where a.key != b.key || a.value != b.value {
                return false
            }
            return true
        case let (.array(left), .array(right)):
            return left == right
        case let (.string(left), .string(right)):
            return left == right
        case let (.bool(left), .bool(right)):
            return left == right
        case (.null, .null):
            return true
        case let (.number(left), .number(right)):
            return left == right
        default:
            return false
        }
    }
}

extension ClassicJSONValue {
    /// The value as an Int when its lexeme is an optional "-" and 1 to 9 digits (no fraction, no
    /// exponent: "2.0" and "2e0" are not integers here); nil otherwise. Never traps: 1 to 9
    /// digits fit any Int this runs on, so the accumulation cannot overflow, and the length is
    /// checked before the loop.
    public var integer: Int? {
        guard case .number(let lexeme) = self else { return nil }
        let body = lexeme.hasPrefix("-") ? String(lexeme.dropFirst()) : lexeme
        // 1 to 9 digits, and nothing else: the grammar already refused other lexemes, but a
        // lexeme is only as good as its writer.
        guard (1 ... 9).contains(body.count), body.utf8.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") })
        else { return nil }
        var value = 0
        for byte in body.utf8 {
            value = value * 10 + Int(byte - UInt8(ascii: "0"))
        }
        return lexeme.hasPrefix("-") ? -value : value
    }
}

// MARK: - The reader

/// A recursive descent reader over the document's bytes: `parse` takes one value and demands
/// that only whitespace follows.
private struct ClassicJSONParser {
    let bytes: [UInt8]
    var index = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
        // A leading UTF-8 BOM (EF BB BF) is skipped: the manifests may carry one and it is not
        // part of the value.
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            self.index = 3
        }
    }

    mutating func parse(maxDepth: Int) throws -> ClassicJSONValue {
        let value = try value(depth: 0, maxDepth: maxDepth)
        skipWhitespace()
        // Nothing but whitespace may follow the value.
        guard index == bytes.count else { throw ClassicJSONError.malformed }
        return value
    }

    // MARK: The pieces

    /// RFC 8259 whitespace: space, tab, line feed, carriage return.
    mutating func skipWhitespace() {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x09, 0x0A, 0x0D:
                index += 1
            default:
                return
            }
        }
    }

    /// One value. `depth` is the nesting of the container it sits in (0 at the root); a
    /// container it opens is `depth + 1`, and more than `maxDepth` containers is `tooDeep`.
    mutating func value(depth: Int, maxDepth: Int) throws -> ClassicJSONValue {
        skipWhitespace()
        guard index < bytes.count else { throw ClassicJSONError.malformed }
        switch bytes[index] {
        case 0x7B:                                        // {
            // The container this opens sits at depth + 1; more than maxDepth is tooDeep.
            guard depth + 1 <= maxDepth else { throw ClassicJSONError.tooDeep }
            index += 1
            return try object(depth: depth + 1, maxDepth: maxDepth)
        case 0x5B:                                        // [
            guard depth + 1 <= maxDepth else { throw ClassicJSONError.tooDeep }
            index += 1
            return try array(depth: depth + 1, maxDepth: maxDepth)
        case 0x22:                                        // "
            return .string(try string())
        case 0x74:                                        // t
            index += 1
            try literal("rue")
            return .bool(true)
        case 0x66:                                        // f
            index += 1
            try literal("alse")
            return .bool(false)
        case 0x6E:                                        // n
            index += 1
            try literal("ull")
            return .null
        case 0x2D, 0x30 ... 0x39:                         // - 0…9
            return .number(try number())
        default:
            throw ClassicJSONError.malformed
        }
    }

    /// The rest of a literal: `rue`, `alse`, `ull` after the first letter was consumed.
    mutating func literal(_ rest: String) throws {
        for expected in rest.utf8 {
            guard index < bytes.count, bytes[index] == expected else {
                throw ClassicJSONError.malformed
            }
            index += 1
        }
    }

    // MARK: Objects and arrays

    /// An object whose `{` was consumed. `depth` is the object's own depth (already checked
    /// against `maxDepth` by `value`). Keys are checked against the object's own set of key
    /// bytes: the key's UTF-8 after unescaping, exact bytes, no Unicode equivalence — so a key
    /// written as a letter and the same key written as a unicode escape are one key.
    mutating func object(depth: Int, maxDepth: Int) throws -> ClassicJSONValue {
        var entries: [(key: String, value: ClassicJSONValue)] = []
        var keys = Set<[UInt8]>()
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x7D {   // }
            index += 1
            return .object(entries)
        }
        while true {
            skipWhitespace()
            // A key is a string, and nothing else.
            guard index < bytes.count, bytes[index] == 0x22 else {
                throw ClassicJSONError.malformed
            }
            let key = try string()
            let keyBytes = Array(key.utf8)
            guard keys.insert(keyBytes).inserted else {
                throw ClassicJSONError.duplicateKey(key)
            }
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x3A else {   // :
                throw ClassicJSONError.malformed
            }
            index += 1
            let entry = try value(depth: depth, maxDepth: maxDepth)
            entries.append((key: key, value: entry))
            skipWhitespace()
            guard index < bytes.count else { throw ClassicJSONError.malformed }
            switch bytes[index] {
            case 0x2C:                                  // ,
                index += 1
            case 0x7D:                                  // }
                index += 1
                return .object(entries)
            default:
                throw ClassicJSONError.malformed
            }
        }
    }

    /// An array whose `[` was consumed. `depth` is the array's own depth (already checked
    /// against `maxDepth` by `value`).
    mutating func array(depth: Int, maxDepth: Int) throws -> ClassicJSONValue {
        var values: [ClassicJSONValue] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x5D {   // ]
            index += 1
            return .array(values)
        }
        while true {
            let entry = try value(depth: depth, maxDepth: maxDepth)
            values.append(entry)
            skipWhitespace()
            guard index < bytes.count else { throw ClassicJSONError.malformed }
            switch bytes[index] {
            case 0x2C:                                  // ,
                index += 1
            case 0x5D:                                  // ]
                index += 1
                return .array(values)
            default:
                throw ClassicJSONError.malformed
            }
        }
    }

    // MARK: Strings and numbers

    /// A string whose opening quote is at `index`: escapes decoded, raw control characters
    /// refused, surrogates paired. The bytes between the quotes are kept as UTF-8 and checked
    /// as a whole at the end: the grammar lets any byte from 0x20 up through the string, and
    /// only the decoder knows whether they form valid UTF-8. Invalid UTF-8 is `malformed`, as
    /// the task says, wherever in the document it sits.
    mutating func string() throws -> String {
        // The opening quote.
        guard index < bytes.count, bytes[index] == 0x22 else {
            throw ClassicJSONError.malformed
        }
        index += 1
        var out: [UInt8] = []
        while true {
            guard index < bytes.count else { throw ClassicJSONError.malformed }
            let byte = bytes[index]
            if byte == 0x22 {                            // closing quote
                index += 1
                break
            }
            if byte < 0x20 {
                // A raw control character (U+0000…U+001F) inside the string: refused, while
                // the escaped ones (\n, \u0000) decode.
                throw ClassicJSONError.malformed
            }
            if byte == 0x5C {                            // backslash
                index += 1
                try escaped(out: &out)
                continue
            }
            out.append(byte)
            index += 1
        }
        // The whole run of bytes, escapes decoded: valid UTF-8 or `malformed`. Decoded with the
        // standard library (Foundation's String(bytes:encoding:) drops a leading U+FEFF), then
        // compared with the bytes: any repair of invalid UTF-8 changes them.
        let text = String(decoding: out, as: UTF8.self)
        guard text.utf8.elementsEqual(out) else { throw ClassicJSONError.malformed }
        return text
    }

    /// The escape whose backslash was consumed: one of `"` `\` `/` `b` `f` `n` `r` `t`, or
    /// `\uXXXX` with surrogate pairs. The decoded bytes go to `out`.
    mutating func escaped(out: inout [UInt8]) throws {
        guard index < bytes.count else { throw ClassicJSONError.malformed }
        switch bytes[index] {
        case UInt8(ascii: "\""):
            out.append(0x22); index += 1
        case UInt8(ascii: "\\"):
            out.append(0x5C); index += 1
        case UInt8(ascii: "/"):
            out.append(0x2F); index += 1
        case UInt8(ascii: "b"):
            out.append(0x08); index += 1
        case UInt8(ascii: "f"):
            out.append(0x0C); index += 1
        case UInt8(ascii: "n"):
            out.append(0x0A); index += 1
        case UInt8(ascii: "r"):
            out.append(0x0D); index += 1
        case UInt8(ascii: "t"):
            out.append(0x09); index += 1
        case UInt8(ascii: "u"):
            index += 1
            let unit = try hex4()
            if unit >= 0xD800 && unit <= 0xDBFF {
                // A high surrogate: a low one must follow, as `\uXXXX`.
                guard index + 1 < bytes.count, bytes[index] == 0x5C,
                      bytes[index + 1] == UInt8(ascii: "u") else {
                    throw ClassicJSONError.malformed
                }
                index += 2
                let low = try hex4()
                guard low >= 0xDC00 && low <= 0xDFFF else {
                    // A lone high surrogate.
                    throw ClassicJSONError.malformed
                }
                let code = 0x10000 + (unit - 0xD800) * 0x400 + (low - 0xDC00)
                Self.appendScalar(code, to: &out)
            } else if unit >= 0xDC00 && unit <= 0xDFFF {
                // A lone low surrogate: nothing precedes it.
                throw ClassicJSONError.malformed
            } else {
                // Any other code unit, encoded as UTF-8.
                Self.appendScalar(unit, to: &out)
            }
        default:
            throw ClassicJSONError.malformed
        }
    }

    /// The four hex digits of a `\uXXXX` escape, as a code unit.
    mutating func hex4() throws -> Int {
        guard index + 4 <= bytes.count else { throw ClassicJSONError.malformed }
        var unit = 0
        for _ in 0 ..< 4 {
            guard let digit = ClassicJSONParser.hexDigit(bytes[index]) else {
                throw ClassicJSONError.malformed
            }
            unit = unit * 16 + digit
            index += 1
        }
        return unit
    }

    /// The value of a hex digit, or nil when the byte is not one.
    static func hexDigit(_ byte: UInt8) -> Int? {
        switch byte {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"): Int(byte - UInt8(ascii: "0"))
        case UInt8(ascii: "a") ... UInt8(ascii: "f"): Int(byte - UInt8(ascii: "a")) + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"): Int(byte - UInt8(ascii: "A")) + 10
        default: nil
        }
    }

    /// The UTF-8 bytes of one code point (a `\uXXXX` escape or a surrogate pair), appended to
    /// `out`. The grammar has already excluded surrogates and values over 0x10FFFF, so this is
    /// the plain 1 to 4 byte encoding, written out rather than left to an initialiser that
    /// could trap.
    static func appendScalar(_ code: Int, to out: inout [UInt8]) {
        if code < 0x80 {
            out.append(UInt8(truncatingIfNeeded: code))
        } else if code < 0x800 {
            out.append(UInt8(truncatingIfNeeded: 0xC0 | (code >> 6)))
            out.append(UInt8(truncatingIfNeeded: 0x80 | (code & 0x3F)))
        } else if code < 0x10000 {
            out.append(UInt8(truncatingIfNeeded: 0xE0 | (code >> 12)))
            out.append(UInt8(truncatingIfNeeded: 0x80 | ((code >> 6) & 0x3F)))
            out.append(UInt8(truncatingIfNeeded: 0x80 | (code & 0x3F)))
        } else {
            out.append(UInt8(truncatingIfNeeded: 0xF0 | (code >> 18)))
            out.append(UInt8(truncatingIfNeeded: 0x80 | ((code >> 12) & 0x3F)))
            out.append(UInt8(truncatingIfNeeded: 0x80 | ((code >> 6) & 0x3F)))
            out.append(UInt8(truncatingIfNeeded: 0x80 | (code & 0x3F)))
        }
    }

    /// A number, kept as the lexeme the file wrote. The grammar of RFC 8259: an optional "-",
    /// then 0 or a non-zero digit run, then an optional fraction, then an optional exponent.
    mutating func number() throws -> String {
        let start = index
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") {
            index += 1
        }
        guard index < bytes.count else { throw ClassicJSONError.malformed }
        if bytes[index] == UInt8(ascii: "0") {
            index += 1
        } else if bytes[index] >= UInt8(ascii: "1"), bytes[index] <= UInt8(ascii: "9") {
            while index < bytes.count,
                  bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") {
                index += 1
            }
        } else {
            throw ClassicJSONError.malformed
        }
        // The fraction: "." and at least one digit.
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            guard index < bytes.count,
                  bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") else {
                throw ClassicJSONError.malformed
            }
            while index < bytes.count,
                  bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") {
                index += 1
            }
        }
        // The exponent: "e" or "E", an optional sign, at least one digit.
        if index < bytes.count, bytes[index] == UInt8(ascii: "e")
            || bytes[index] == UInt8(ascii: "E") {
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+")
                || bytes[index] == UInt8(ascii: "-") {
                index += 1
            }
            guard index < bytes.count,
                  bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") else {
                throw ClassicJSONError.malformed
            }
            while index < bytes.count,
                  bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") {
                index += 1
            }
        }
        return String(decoding: bytes[start ..< index], as: UTF8.self)
    }
}