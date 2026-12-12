import Foundation
import Compression

/// Why an untrusted PNG was refused. Each case says what went wrong; the report of the skin turns
/// each case into a word (`ClassicSkin.shownReason` does this for the BMPs; task 084 extends it).
public enum ClassicPNGError: Error, Equatable {
    /// The file is over `limits.fileBytes`, or decoding it would need more than the work budget.
    case tooLarge
    /// No signature, or the first chunk is not a 13-byte IHDR.
    case notAPNG
    /// Width or height 0, over `limits.side`, or width × height over `limits.pixels`.
    case badSize
    /// A format this decoder does not read: "interlaced", "animated", "colour type C, D bits",
    /// "chunk XXXX" (a critical chunk it does not know), "preset dictionary".
    case unsupported(String)
    /// A chunk's CRC-32, or the zlib Adler-32.
    case badChecksum
    /// A chunk past the end of the file, no IEND, or compressed data that ends early.
    case truncated
    /// Any other structural error.
    case badData
}

/// What the first 33 bytes say, and what decoding will cost: the sizes of steps 5 to 8 of
/// `ClassicPNG.decode`, so a caller can weigh a candidate against its work budget before it
/// decodes (A6 does).
public struct ClassicPNGInfo: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let colourType: Int
    public let depth: Int
    /// The inflated size: height × (1 + stride), stride = ⌈width × channels × depth / 8⌉.
    public let inflatedBytes: Int
    /// The decoded size: 4 × width × height, the RGBA output.
    public let decodedBytes: Int
}

/// The PNG reader for the HD pictures of Classic skins. Skins come from the internet, so every
/// byte is untrusted: the decoder is bounded (`ClassicBitmapLimits`), deterministic and reads only
/// what the file holds — no ImageIO, no CoreGraphics, no AppKit (the decision of task 065, kept
/// here). PNG is a frozen format: it reads non-interlaced pictures of colour types 0, 2, 3, 4 and
/// 6 at the depths each allows, with PLTE and tRNS where the format puts them. Ancillary chunks
/// are skipped (a picture is taken as sRGB); animated pictures (`acTL`) and preset dictionaries
/// are refused. Inflate is the system `Compression` framework (`COMPRESSION_ZLIB`, raw deflate in
/// both directions — the test writer wraps its encoder output in the zlib header and Adler-32
/// itself) into a buffer of the size the header asks for plus one, never grown; CRC-32 is the
/// function of `ClassicArchive`, run over the file's bytes in place.
public enum ClassicPNG {
    /// Width and height from the first 33 bytes only: signature, IHDR length 13, type, fields,
    /// CRC, and a colour type / depth that `decode` reads. Nothing after byte 33 is looked at, so
    /// a file whose IDAT is broken still answers. The checks of rule 3 of `decode` (sizes,
    /// compression, filter, interlace, colour type and depth) run here too: a header `decode`
    /// would refuse, `info` refuses as well. The costs are the sizes of steps 5 to 8, computed
    /// from the IHDR alone.
    public static func info(_ data: Data, limits: ClassicBitmapLimits = .standard) throws -> ClassicPNGInfo {
        // Rule 1 of `decode`, in the same order: the file size, then the signature. `data` may be
        // a slice with a start index other than 0: everything is read through a buffer whose
        // base address is the slice's first byte, nothing is copied.
        guard data.count <= limits.fileBytes else { throw ClassicPNGError.tooLarge }
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        return try data.withUnsafeBytes { raw -> ClassicPNGInfo in
            // The signature.
            guard raw.count >= 8 else { throw ClassicPNGError.notAPNG }
            for index in 0 ..< 8 where raw[index] != signature[index] {
                throw ClassicPNGError.notAPNG
            }
            // The first chunk, in the order of `decode`'s walk: its length and type must be there
            // (a file cut before them is cut short), then they must say a 13-byte IHDR, then the
            // fields and the CRC must be there. Every read below is inside the 33 bytes checked.
            guard raw.count >= 16 else { throw ClassicPNGError.truncated }
            guard ClassicPNG.be32(raw, 8) == 13,
                  ClassicPNGDecoder.tag(raw, 12) == ClassicPNGDecoder.Tag.ihdr else {
                throw ClassicPNGError.notAPNG
            }
            // The fields: 13 bytes of data at 16, then the 4 CRC bytes at 29; the head ends at 33.
            guard raw.count >= 33 else { throw ClassicPNGError.truncated }
            let width = ClassicPNG.be32(raw, 16)
            let height = ClassicPNG.be32(raw, 20)
            let depth = Int(raw[24])
            let colourType = Int(raw[25])
            let compression = Int(raw[26])
            let filter = Int(raw[27])
            let interlace = Int(raw[28])
            // The CRC covers the type and the data — contiguous, the 17 bytes at 12 — computed
            // over the buffer in place, no copy.
            guard ClassicArchive.crc32(UnsafeRawBufferPointer(rebasing: raw[12 ..< 29])) == ClassicPNG.be32(raw, 29) else {
                throw ClassicPNGError.badChecksum
            }
            try ClassicPNGDecoder.checkHeader(width: width, height: height, depth: depth,
                                              colourType: colourType, compression: compression,
                                              filter: filter, interlace: interlace, limits: limits)
            // The costs, from the IHDR alone, by the function `decode` uses: every product checked.
            let sizes = try ClassicPNGDecoder.sizes(
                width: width, height: height,
                channels: ClassicPNGDecoder.channels(of: colourType), depth: depth)
            return ClassicPNGInfo(width: width, height: height, colourType: colourType, depth: depth,
                                  inflatedBytes: sizes.inflated, decodedBytes: sizes.decoded)
        }
    }

    /// The picture as straight (not premultiplied) RGBA 8 bits, top row first. `workBudget` is the
    /// work the caller still allows (A6 checks the candidate against its budget before decoding
    /// and passes the budget left); the work of this decode — the joined IDAT, the inflated size
    /// plus one, the decoded size and one row — over it is `tooLarge`.
    public static func decode(_ data: Data, limits: ClassicBitmapLimits = .standard,
                              workBudget: Int = 128 * 1024 * 1024,
                              isCancelled: () -> Bool = { false }) throws -> ClassicBitmap {
        let decoded = try ClassicPNGDecoder(data: data, limits: limits,
                                            workBudget: workBudget).decode(isCancelled: isCancelled)
        return ClassicBitmap(width: decoded.width, height: decoded.height, pixels: decoded.pixels)
    }

    // MARK: Big-endian reads of the head (the walk reads its own bytes out of the buffer)

    /// 4 bytes big-endian at `offset` of the raw buffer; the caller has checked the range.
    private static func be32(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> Int {
        Int(raw[offset]) << 24 | Int(raw[offset + 1]) << 16
            | Int(raw[offset + 2]) << 8 | Int(raw[offset + 3])
    }
}

// MARK: - The decoder

/// The bounded PNG decoder: one function per step of the format, every read bounds-checked, the
/// file never copied and nothing allocated before the work budget is checked. The steps follow
/// the rules of the format in order, so the first rule a file breaks is the error it gets.
private struct ClassicPNGDecoder {
    private let data: Data
    private let limits: ClassicBitmapLimits
    /// The work this `decode` may hold, from the caller: the joined IDAT, the inflated size plus
    /// one, the decoded size and one row, over it is `tooLarge` (rule 5). A6 passes the budget
    /// left after it weighed the candidate; a direct call gets the default of `ClassicPNG.decode`.
    private let workBudget: Int

    init(data: Data, limits: ClassicBitmapLimits, workBudget: Int) {
        // No copy of the file: every read runs over the buffer `Data.withUnsafeBytes` gives,
        // whose base address is the slice's first byte, so a slice with a start index other than
        // 0 works and every offset is relative to it.
        self.data = data
        self.limits = limits
        self.workBudget = workBudget
    }

    /// What the IHDR said, in units the rest of the decoder works with.
    private struct Header {
        var width = 0
        var height = 0
        var depth = 0
        var colourType = 0
        /// The number of channels: 1 grey or indexed, 2 grey+alpha, 3 RGB, 4 RGBA.
        var channels = 0
        /// Whether an IHDR has been read (the first chunk must be one).
        var saw = false
    }

    /// The few values the walk keeps — no object per chunk: the IHDR fields, the PLTE range, the
    /// tRNS range, the offset of the first IDAT, the sum of the IDAT lengths, and the flags the
    /// rules need.
    private struct Walk {
        var header = Header()
        /// The PLTE data where the file holds it, `[paletteStart ..< paletteStart + paletteLength)`;
        /// `paletteLength` is 0 when the file has no PLTE.
        var paletteStart = 0
        var paletteLength = 0
        /// The tRNS data where the file holds it, likewise; empty when there is no tRNS.
        var trnsStart = 0
        var trnsLength = 0
        /// The data offset of the first IDAT and the sum of the IDAT lengths (the joined size,
        /// counted before anything is allocated).
        var firstIDAT = 0
        var idatTotal = 0
        var sawIDAT = false
        /// Whether the chunk before this one keeps the IDAT sequence unbroken (rule 4: IDAT
        /// chunks not consecutive is `badData`).
        var idatRun = false
        /// Whether the walk met IEND (bytes after IEND are ignored: the walk stops there).
        var sawIEND = false
        /// Whether a tRNS was met, even an empty one (a second tRNS, and a PLTE after it, are
        /// `badData`).
        var sawTRNS = false
    }

    func decode(isCancelled: () -> Bool) throws -> (width: Int, height: Int, pixels: [UInt8]) {
        // 1. The whole file must fit the limits — before anything else is read. Then the walk and
        // the rest run over the file's bytes in place: `data` may be a slice, and the buffer
        // starts at the slice's first byte, so every offset below is relative to it.
        guard data.count <= limits.fileBytes else { throw ClassicPNGError.tooLarge }
        return try data.withUnsafeBytes { raw -> (width: Int, height: Int, pixels: [UInt8]) in
            // The signature.
            let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            guard raw.count >= 8 else { throw ClassicPNGError.notAPNG }
            for index in 0 ..< 8 where raw[index] != signature[index] {
                throw ClassicPNGError.notAPNG
            }
            // 2 to 4. One walk, chunk by chunk in file order, the first error met wins.
            let walk = try walk(raw, isCancelled: isCancelled)
            guard walk.sawIEND else { throw ClassicPNGError.truncated }
            let header = walk.header
            // 5. The sizes, before any allocation: the stride of a row, the filter distance, the
            // raw inflated size and the decoded size, every product checked (`sizes`), then the
            // work of the whole decode: the joined IDAT data (summed during the walk, before
            // anything is allocated), the inflated size plus one, the decoded size and one row,
            // the sum checked too. Exactly the budget is accepted.
            let sizes = try Self.sizes(width: header.width, height: header.height,
                                       channels: header.channels, depth: header.depth)
            let stride = sizes.stride
            let rawBytes = sizes.inflated
            var work = walk.idatTotal
            for part in [rawBytes, 1, sizes.decoded, stride] {
                let (sum, overflow) = work.addingReportingOverflow(part)
                guard !overflow else { throw ClassicPNGError.tooLarge }
                work = sum
            }
            guard work <= workBudget else { throw ClassicPNGError.tooLarge }
            // 6. The zlib stream: the IDAT data joined into one array — the only copy of the
            // file's picture data anywhere — inflated into a buffer of `rawBytes + 1`, never
            // grown, then checked against its Adler-32. A cancellation already asked is met
            // before each large allocation.
            if isCancelled() { throw CancellationError() }
            let joined = try joinedIDAT(raw, walk: walk, isCancelled: isCancelled)
            if isCancelled() { throw CancellationError() }
            var inflated = try inflate(joined, rawBytes: rawBytes, isCancelled: isCancelled)
            // 7. Unfilter in place, row by row, in that buffer.
            try unfilter(&inflated, height: header.height, stride: stride,
                         filterBytes: sizes.filterBytes, isCancelled: isCancelled)
            // 8. To straight RGBA 8 bits, top row first, from the unfiltered buffer.
            let pixels = try toRGBA(inflated, file: raw, width: header.width,
                                    height: header.height, stride: stride, header: header,
                                    walk: walk, isCancelled: isCancelled)
            return (header.width, header.height, pixels)
        }
    }

    // MARK: The chunk walk (rules 2 to 4, in one pass)

    /// Rules 2 to 4 in one walk over the file's bytes, chunk by chunk in file order, so the first
    /// error met is the error thrown: a first chunk that is not IHDR is `notAPNG` even if a later
    /// chunk has a bad CRC. A chunk past the end of the file is `truncated`; a length over
    /// 0x7FFFFFFF or a type that is not four ASCII letters is `badData`; a wrong CRC is
    /// `badChecksum`. Nothing is interpreted beyond what the walk keeps (the IHDR fields, the
    /// PLTE and tRNS ranges, the first IDAT's offset, the IDAT sum, the flags). `acTL` anywhere
    /// is refused here, like `ClassicArchive` refuses an encrypted entry during its walk.
    /// `isCancelled` is checked every 4 096 chunks (rule 9).
    private func walk(_ raw: UnsafeRawBufferPointer, isCancelled: () -> Bool) throws -> Walk {
        var walk = Walk()
        var offset = 8
        var walked = 0
        while offset < raw.count {
            // The length and the type must be there: a file cut before them is cut short.
            guard raw.count - offset >= 8 else { throw ClassicPNGError.truncated }
            // The length: four bytes big-endian, read as UInt32 so nothing can trap.
            let length = UInt32(raw[offset]) << 24 | UInt32(raw[offset + 1]) << 16
                | UInt32(raw[offset + 2]) << 8 | UInt32(raw[offset + 3])
            // The type as one UInt32, big-endian: no array or String per chunk.
            let type = Self.tag(raw, offset + 4)
            // Rule 3 first for the first chunk, as `info` does: a file whose first chunk is not a
            // 13-byte IHDR is not a PNG, whatever the rest of its bytes say.
            if !walk.header.saw, type != Tag.ihdr || length != 13 { throw ClassicPNGError.notAPNG }
            // At most 0x7FFFFFFF (a larger value would not fit the file anyway).
            guard length <= 0x7FFF_FFFF else { throw ClassicPNGError.badData }
            // The whole chunk — the CRC included — inside the file, so no read below can run past
            // the end (a file cut inside the last chunk's CRC is `truncated`, never a trap).
            let remaining = raw.count - offset
            guard Int(length) <= remaining - 12 else { throw ClassicPNGError.truncated }
            let typeStart = offset + 4
            for index in 0 ..< 4 {
                let byte = raw[typeStart + index]
                guard (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
                    || (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z")) else {
                    throw ClassicPNGError.badData
                }
            }
            let dataStart = offset + 8
            let dataEnd = dataStart + Int(length)
            // The CRC covers the type and the data — contiguous, the bytes at typeStart through
            // dataEnd — computed over the file in place, the function of `ClassicArchive` shared.
            // The declared value is read as UInt32 so a CRC over 0x7FFFFFFF still compares right.
            let declared = UInt32(raw[dataEnd]) << 24 | UInt32(raw[dataEnd + 1]) << 16
                | UInt32(raw[dataEnd + 2]) << 8 | UInt32(raw[dataEnd + 3])
            guard ClassicArchive.crc32(UnsafeRawBufferPointer(rebasing: raw[typeStart ..< dataEnd])) == declared else {
                throw ClassicPNGError.badChecksum
            }
            if type == Tag.actl { throw ClassicPNGError.unsupported("animated") }
            // Rule 3: the first chunk is a 13-byte IHDR and nothing else; its fields are checked
            // here, in file order, so a file whose first chunk is not IHDR is `notAPNG` before
            // any later rule is met.
            if !walk.header.saw {
                let width = Self.chunkLength(raw, dataStart)
                let height = Self.chunkLength(raw, dataStart + 4)
                let depth = Int(raw[dataStart + 8])
                let colourType = Int(raw[dataStart + 9])
                let compression = Int(raw[dataStart + 10])
                let filter = Int(raw[dataStart + 11])
                let interlace = Int(raw[dataStart + 12])
                try Self.checkHeader(width: width, height: height, depth: depth,
                                     colourType: colourType, compression: compression,
                                     filter: filter, interlace: interlace, limits: limits)
                walk.header = Header(width: width, height: height, depth: depth,
                                     colourType: colourType, channels: Self.channels(of: colourType),
                                     saw: true)
            } else {
                try applyRule(raw, type: type, dataStart: dataStart, length: Int(length),
                              walk: &walk)
            }
            walked += 1
            if walked % 4096 == 0, isCancelled() { throw CancellationError() }
            offset = dataEnd + 4
            if walk.sawIEND { break }
        }
        return walk
    }

    /// Rule 4 for one chunk after the IHDR, applied during the walk in file order: the order and
    /// the counts, and the PLTE and tRNS ranges. `acTL` was refused in `walk` itself.
    private func applyRule(_ raw: UnsafeRawBufferPointer, type: UInt32, dataStart: Int,
                           length: Int, walk: inout Walk) throws {
        let header = walk.header
        switch type {
        case Tag.ihdr:
            // A second IHDR: structural.
            throw ClassicPNGError.badData

        case Tag.plte:
            // PLTE twice; after the first IDAT; after tRNS; for colour types 0 and 4; of a
            // length not a multiple of 3, with 0 entries, more than 256, or more than 2^depth
            // for colour type 3.
            guard walk.paletteLength == 0 else { throw ClassicPNGError.badData }
            guard !walk.sawIDAT else { throw ClassicPNGError.badData }
            guard !walk.sawTRNS else { throw ClassicPNGError.badData }
            guard header.colourType != 0, header.colourType != 4 else {
                throw ClassicPNGError.badData
            }
            guard length > 0, length % 3 == 0 else { throw ClassicPNGError.badData }
            let entries = length / 3
            guard entries <= 256 else { throw ClassicPNGError.badData }
            if header.colourType == 3 {
                guard entries <= (1 << header.depth) else { throw ClassicPNGError.badData }
            }
            // The range only: the palette itself is read after the budget check.
            walk.paletteStart = dataStart
            walk.paletteLength = length

        case Tag.trns:
            // tRNS twice; after the first IDAT; before PLTE for colour type 3; for colour types
            // 4 and 6 never; of a wrong length — type 0: exactly 2 bytes (one 16-bit value at
            // every depth, the PNG spec), type 2: exactly 6 (three 16-bit values), type 3: at
            // most the palette's entries — or a grey/RGB key above 2^depth − 1.
            guard !walk.sawTRNS else { throw ClassicPNGError.badData }
            guard !walk.sawIDAT else { throw ClassicPNGError.badData }
            switch header.colourType {
            case 0:
                guard length == 2 else { throw ClassicPNGError.badData }
                let key = (Int(raw[dataStart]) << 8) | Int(raw[dataStart + 1])
                guard key <= (1 << header.depth) - 1 else { throw ClassicPNGError.badData }
            case 2:
                guard length == 6 else { throw ClassicPNGError.badData }
                for channel in 0 ..< 3 {
                    let key = (Int(raw[dataStart + 2 * channel]) << 8)
                        | Int(raw[dataStart + 2 * channel + 1])
                    guard key <= (1 << header.depth) - 1 else { throw ClassicPNGError.badData }
                }
            case 3:
                // The palette must have come before (the walk is in file order, so
                // `paletteLength > 0` is exactly "a PLTE earlier in this file").
                guard walk.paletteLength > 0 else { throw ClassicPNGError.badData }
                guard length <= walk.paletteLength / 3 else { throw ClassicPNGError.badData }
            default:
                // Colour types 4 and 6 carry their alpha in the samples: no tRNS there.
                throw ClassicPNGError.badData
            }
            // The range only: the keys are read after the budget check.
            walk.trnsStart = dataStart
            walk.trnsLength = length
            walk.sawTRNS = true

        case Tag.idat:
            // The IDAT chunks of a picture must be consecutive: an IDAT after a chunk other
            // than IDAT is `badData`.
            if walk.sawIDAT {
                guard walk.idatRun else { throw ClassicPNGError.badData }
            } else {
                // Colour type 3 without a PLTE is certain at the first IDAT (a PLTE after it is
                // refused): the error is met here, in file order.
                if header.colourType == 3, walk.paletteLength == 0 { throw ClassicPNGError.badData }
                walk.firstIDAT = dataStart
                walk.sawIDAT = true
            }
            walk.idatTotal += length
            walk.idatRun = true

        case Tag.iend:
            guard length == 0 else { throw ClassicPNGError.badData }
            // No IDAT before IEND: met here, before the budget is weighed.
            guard walk.sawIDAT else { throw ClassicPNGError.badData }
            walk.sawIEND = true
            walk.idatRun = false

        default:
            // An unknown critical chunk: a first letter upper-case (bit 5 of an ASCII letter is
            // clear in upper case; the walk checked the four bytes are letters). Its name is made
            // into a String here only, for the error.
            if (type >> 24) & 0x20 == 0 {
                let name = String(decoding: [UInt8(truncatingIfNeeded: type >> 24),
                                             UInt8(truncatingIfNeeded: type >> 16),
                                             UInt8(truncatingIfNeeded: type >> 8),
                                             UInt8(truncatingIfNeeded: type)], as: UTF8.self)
                throw ClassicPNGError.unsupported("chunk \(name)")
            }
            // Ancillary: skipped (gAMA, cHRM, sRGB, iCCP and the rest), and it breaks the IDAT
            // sequence (rule 4: IDAT chunks not consecutive).
            walk.idatRun = false
        }
    }

    /// The chunk types the decoder names, each as its four ASCII bytes big-endian in one UInt32.
    enum Tag {
        static let ihdr: UInt32 = 0x4948_4452   // "IHDR"
        static let plte: UInt32 = 0x504C_5445   // "PLTE"
        static let trns: UInt32 = 0x7452_4E53   // "tRNS"
        static let idat: UInt32 = 0x4944_4154   // "IDAT"
        static let iend: UInt32 = 0x4945_4E44   // "IEND"
        static let actl: UInt32 = 0x6163_544C   // "acTL"
    }

    /// The four bytes at `offset` big-endian in one UInt32; the caller has checked the range.
    static func tag(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> UInt32 {
        UInt32(raw[offset]) << 24 | UInt32(raw[offset + 1]) << 16
            | UInt32(raw[offset + 2]) << 8 | UInt32(raw[offset + 3])
    }

    /// The channels of a colour type `checkHeader` accepted: 1 grey or indexed, 2 grey+alpha,
    /// 3 RGB, 4 RGBA.
    static func channels(of colourType: Int) -> Int {
        switch colourType {
        case 0, 3: return 1
        case 2: return 3
        case 4: return 2
        default: return 4
        }
    }

    /// The sizes of rule 5, shared with `info`.
    struct Sizes {
        /// ⌈width × channels × depth / 8⌉: one row without its filter byte.
        let stride: Int
        /// max(1, ⌈channels × depth / 8⌉): the filter distance.
        let filterBytes: Int
        /// height × (1 + stride).
        let inflated: Int
        /// 4 × width × height.
        let decoded: Int
    }

    /// Rule 5's sizes with every product checked: one that does not fit an Int is `tooLarge`.
    /// The standard limits keep them far below that; only larger custom limits could reach it.
    static func sizes(width: Int, height: Int, channels: Int, depth: Int) throws -> Sizes {
        func product(_ a: Int, _ b: Int) throws -> Int {
            let (value, overflow) = a.multipliedReportingOverflow(by: b)
            guard !overflow else { throw ClassicPNGError.tooLarge }
            return value
        }
        let bits = channels * depth
        let rowBits = try product(width, bits)
        // ⌈rowBits / 8⌉ without adding 7 to a value that may be Int.max.
        let stride = rowBits / 8 + (rowBits % 8 == 0 ? 0 : 1)
        let (strideAndFilter, overflow) = stride.addingReportingOverflow(1)
        guard !overflow else { throw ClassicPNGError.tooLarge }
        return Sizes(stride: stride, filterBytes: max(1, (bits + 7) / 8),
                     inflated: try product(height, strideAndFilter),
                     decoded: try product(try product(4, width), height))
    }

    /// The checks of rule 3, shared with `info`, which reads the same 13 bytes without walking
    /// the file.
    static func checkHeader(width: Int, height: Int, depth: Int, colourType: Int,
                            compression: Int, filter: Int, interlace: Int,
                            limits: ClassicBitmapLimits) throws {
        // The sizes: 1…limits.side, and the product within limits.pixels, checked by division so
        // that nothing overflows.
        guard width >= 1, height >= 1 else { throw ClassicPNGError.badSize }
        guard width <= limits.side, height <= limits.side else { throw ClassicPNGError.badSize }
        guard height <= limits.pixels / width else { throw ClassicPNGError.badSize }
        // The zlib method and the PNG filter method: the only values the format defines.
        guard compression == 0 else { throw ClassicPNGError.badData }
        guard filter == 0 else { throw ClassicPNGError.badData }
        // The interlace method: 0 only; 1 gets its own word, anything else is structural.
        switch interlace {
        case 0: break
        case 1: throw ClassicPNGError.unsupported("interlaced")
        default: throw ClassicPNGError.badData
        }
        // The colour type and the depths each allows.
        let allowed: [Int]
        switch colourType {
        case 0: allowed = [1, 2, 4, 8, 16]        // grey
        case 2: allowed = [8, 16]                 // true colour
        case 3: allowed = [1, 2, 4, 8]            // indexed
        case 4: allowed = [8, 16]                 // greyscale with alpha
        case 6: allowed = [8, 16]                 // true colour with alpha
        default: allowed = []
        }
        guard allowed.contains(depth) else {
            throw ClassicPNGError.unsupported("colour type \(colourType), \(depth) bits")
        }
    }

    // MARK: The joined IDAT (step 6, first half)

    /// The IDAT data joined, in chunk order, into the one array the budget counted — the only
    /// copy of the file's picture data. The walk proved the IDAT chunks are consecutive, so the
    /// second short pass from the first IDAT copies them one by one; IDAT missing is `badData`.
    private func joinedIDAT(_ raw: UnsafeRawBufferPointer, walk: Walk,
                            isCancelled: () -> Bool) throws -> [UInt8] {
        guard walk.sawIDAT else { throw ClassicPNGError.badData }
        var joined = [UInt8]()
        joined.reserveCapacity(walk.idatTotal)
        // The IDAT chunks are consecutive (the walk proved it), each one's data inside the file:
        // from the first one's data, each chunk's length is 8 bytes before its data, and the
        // next chunk's data starts 12 bytes after the end of this one's (CRC, length, type).
        var offset = walk.firstIDAT
        var chunks = 0
        while joined.count < walk.idatTotal {
            chunks += 1
            if chunks % 4096 == 0, isCancelled() { throw CancellationError() }
            let length = min(Self.chunkLength(raw, offset - 8), walk.idatTotal - joined.count)
            joined.append(contentsOf: raw[offset ..< offset + length])
            offset += length + 12
        }
        guard joined.count >= 6 else { throw ClassicPNGError.truncated }
        // The zlib header: CMF and FLG. The method must be deflate (CMF & 0x0F == 8), the window
        // at most 32 KiB (CMF >> 4 ≤ 7), and the two bytes must form a multiple of 31.
        let cmf = Int(joined[0])
        let flg = Int(joined[1])
        guard cmf & 0x0F == 8 else { throw ClassicPNGError.badData }
        guard cmf >> 4 <= 7 else { throw ClassicPNGError.badData }
        guard (cmf * 256 + flg) % 31 == 0 else { throw ClassicPNGError.badData }
        // A preset dictionary: the format allows it, this decoder does not read it.
        guard flg & 0x20 == 0 else { throw ClassicPNGError.unsupported("preset dictionary") }
        return joined
    }

    /// The four bytes big-endian at `offset`: a chunk's length when `offset` is its length field
    /// (a chunk's data starts 8 bytes after it), or an IHDR field. The walk proved every chunk
    /// fits the file, so the four bytes are there.
    private static func chunkLength(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> Int {
        Int(raw[offset]) << 24 | Int(raw[offset + 1]) << 16
            | Int(raw[offset + 2]) << 8 | Int(raw[offset + 3])
    }

    // MARK: The inflate (step 6, second half)

    /// Inflates the zlib stream — the 2-byte header, the raw deflate bytes between it and the
    /// 4-byte Adler-32, and the trailer — into a buffer of `rawBytes + 1`, never grown: that
    /// bound is what stops a decompression bomb, and the spare byte lets a stream that produces
    /// more than the picture be refused (`badData`) instead of failing inside the framework.
    /// `COMPRESSION_ZLIB` is raw deflate in both directions (the fact `ClassicArchive`'s ZIP
    /// reader relies on), so the stream is fed from its own bytes: only the slice between the
    /// 2-byte header and the 4-byte trailer, with `COMPRESSION_STREAM_FINALIZE`. The stream lives
    /// on the heap and the loop works on `pointer.pointee` directly, never on a copy; it is
    /// destroyed on every exit after a successful init (`defer`). Each call is given at most
    /// 64 KiB of output space — the next slice of the buffer: a call that fills its slice simply
    /// continues. Success: status `COMPRESSION_STATUS_END`, exactly `rawBytes` out and no input
    /// left; the Adler-32 of the output is then checked against the trailer, big-endian, in
    /// place. `isCancelled` is checked after each call.
    private func inflate(_ stream: [UInt8], rawBytes: Int,
                         isCancelled: () -> Bool) throws -> [UInt8] {
        // The deflate bytes: between the 2-byte header and the 4-byte trailer. The join proved
        // the stream holds at least 6 bytes, so the slice is well formed.
        let bodyCount = stream.count - 6
        var status = COMPRESSION_STATUS_OK
        var inputLeft = bodyCount
        var produced = 0
        // The output buffer, allocated once after the budget check: `rawBytes + 1` bytes, never
        // grown. The loop works on it through `withUnsafeMutableBufferPointer`; the buffer
        // itself leaves the closure at the end.
        var out = [UInt8](repeating: 0, count: rawBytes + 1)
        try stream.withUnsafeBufferPointer { source in
            try out.withUnsafeMutableBufferPointer { destination in
                // The stream on the heap, worked on through the pointer (fix 5).
                let pointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
                let initStatus = compression_stream_init(pointer, COMPRESSION_STREAM_DECODE,
                                                         COMPRESSION_ZLIB)
                guard initStatus != COMPRESSION_STATUS_ERROR else {
                    pointer.deallocate()
                    throw ClassicPNGError.badData
                }
                // Destroy only after a successful init, on every exit.
                defer {
                    compression_stream_destroy(pointer)
                    pointer.deallocate()
                }
                guard let sourceBase = source.baseAddress,
                      let destinationBase = destination.baseAddress else {
                    throw ClassicPNGError.badData
                }
                // The deflate bytes only: past the 2-byte header, before the 4-byte trailer.
                pointer.pointee.src_ptr = sourceBase.advanced(by: 2)
                pointer.pointee.src_size = bodyCount
                while status == COMPRESSION_STATUS_OK {
                    // Total output reaching the buffer's whole capacity: more than the picture.
                    // The end checks below refuse it with `badData`.
                    guard produced < destination.count else { break }
                    // At most 64 KiB of output space per call: the next slice of the buffer,
                    // from the bytes produced so far.
                    let slice = min(65_536, destination.count - produced)
                    pointer.pointee.dst_ptr = destinationBase.advanced(by: produced)
                    pointer.pointee.dst_size = slice
                    let srcBefore = pointer.pointee.src_size
                    status = compression_stream_process(pointer,
                                                        Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    let made = slice - pointer.pointee.dst_size
                    produced += made
                    if isCancelled() {
                        throw CancellationError()
                    }
                    if status == COMPRESSION_STATUS_OK, pointer.pointee.src_size == srcBefore,
                       made == 0 {
                        // A call that consumed nothing, produced nothing and did not end: the
                        // checks below name which end met, and the decoder never spins.
                        break
                    }
                    if status == COMPRESSION_STATUS_OK, pointer.pointee.src_size == 0,
                       made < slice {
                        // Every input byte taken, the slice not filled, and still no end: the
                        // stream stops inside a block. (The framework would answer the next call
                        // with an error; this names it a file cut short.)
                        break
                    }
                }
                inputLeft = pointer.pointee.src_size
            }
        }
        // The end checks, in the order of rule 6. The framework takes every input byte when it
        // meets the end of the deflate data, extra bytes included, with or without FINALIZE
        // (measured), so where the deflate data really ends cannot be known here. Bytes added
        // after the trailer move it and fail the Adler-32 check (`badChecksum`); bytes slipped
        // between the end of the deflate data and an intact trailer are tolerated: the output is
        // still bounded by the buffer and still checked against the trailer.
        guard produced < rawBytes + 1 else { throw ClassicPNGError.badData }
        guard status != COMPRESSION_STATUS_ERROR else { throw ClassicPNGError.badData }
        if status == COMPRESSION_STATUS_END {
            guard inputLeft == 0 else { throw ClassicPNGError.badData }
            guard produced == rawBytes else { throw ClassicPNGError.truncated }
        } else if inputLeft == 0 {
            // All input consumed without END: a file cut short.
            throw ClassicPNGError.truncated
        } else {
            // The input ran out inside the stream, or the output filled before the end, or the
            // framework refused the deflate data: structural.
            throw ClassicPNGError.badData
        }
        // The Adler-32 of the output against the trailer, big-endian, computed in place over the
        // first `rawBytes` bytes — no copies of the buffer. `COMPRESSION_ZLIB` does not check the
        // trailer for raw deflate, so the check here is what makes a wrong Adler-32 a
        // `badChecksum`.
        let trailer = (UInt32(stream[stream.count - 4]) << 24)
            | (UInt32(stream[stream.count - 3]) << 16)
            | (UInt32(stream[stream.count - 2]) << 8) | UInt32(stream[stream.count - 1])
        // Blocks of 5 552 bytes, the largest run whose sums cannot overflow a UInt32 before the
        // modulo (zlib's NMAX); `isCancelled` about every 64 KiB.
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        try out.withUnsafeBufferPointer { buffer in
            var index = 0
            var blocks = 0
            while index < rawBytes {
                let end = min(index + 5_552, rawBytes)
                while index < end {
                    s1 &+= UInt32(buffer[index])
                    s2 &+= s1
                    index += 1
                }
                s1 %= 65_521
                s2 %= 65_521
                blocks += 1
                if blocks % 12 == 0, isCancelled() { throw CancellationError() }
            }
        }
        guard (s2 << 16) | s1 == trailer else { throw ClassicPNGError.badChecksum }
        // The spare byte goes: the buffer returned holds exactly the picture's rows.
        out.removeLast()
        return out
    }

    // MARK: Unfilter (rule 7)

    /// Unfilters the inflated buffer in place, row by row: the filter byte of each row is read
    /// from the buffer, the predictors run in `Int`, the sums modulo 256, and the row above the
    /// first is all zero (the buffer starts with the first row's filter byte, so there is nothing
    /// above it). No per-row arrays and no copy of the buffer: the bytes of row y−1 are already
    /// reconstructed in the same buffer, and the left neighbour is the already reconstructed byte
    /// of the same row. `isCancelled` is checked every 64 rows.
    private func unfilter(_ buffer: inout [UInt8], height: Int, stride: Int, filterBytes: Int,
                          isCancelled: () -> Bool) throws {
        try buffer.withUnsafeMutableBufferPointer { row in
            var index = 0
            var y = 0
            while y < height {
                if y % 64 == 0, isCancelled() { throw CancellationError() }
                let filter = row[index]
                guard filter <= 4 else { throw ClassicPNGError.badData }
                let base = index + 1
                switch filter {
                case 0:
                    break // None: the row stands as stored.

                case 1:
                    // Sub: x + the reconstructed byte filterBytes to the left.
                    var x = 0
                    while x < stride {
                        let left = x >= filterBytes ? Int(row[base + x - filterBytes]) : 0
                        row[base + x] = UInt8(truncatingIfNeeded: Int(row[base + x]) + left)
                        x += 1
                    }

                case 2:
                    // Up: x + the byte of the row above, already reconstructed in the buffer;
                    // the first row has nothing above (zero), so it stands as stored.
                    if y > 0 {
                        let above = base - (stride + 1)
                        var x = 0
                        while x < stride {
                            row[base + x] = UInt8(truncatingIfNeeded:
                                Int(row[base + x]) + Int(row[above + x]))
                            x += 1
                        }
                    }

                case 3:
                    // Average: x + ⌊(left + above) / 2⌋, both already reconstructed; above is
                    // zero on the first row, left zero before the first pixel.
                    let above = base - (stride + 1)
                    var x = 0
                    while x < stride {
                        let left = x >= filterBytes ? Int(row[base + x - filterBytes]) : 0
                        let up = y > 0 ? Int(row[above + x]) : 0
                        row[base + x] = UInt8(truncatingIfNeeded: Int(row[base + x]) + (left + up) / 2)
                        x += 1
                    }

                default:
                    // Paeth: x + paeth(left, above, upper left), all already reconstructed; the
                    // row above the first is zero.
                    let above = base - (stride + 1)
                    var x = 0
                    while x < stride {
                        let left = x >= filterBytes ? Int(row[base + x - filterBytes]) : 0
                        let up = y > 0 ? Int(row[above + x]) : 0
                        let corner = y > 0 && x >= filterBytes ? Int(row[above + x - filterBytes]) : 0
                        row[base + x] = UInt8(truncatingIfNeeded:
                            Int(row[base + x]) + Self.paeth(left, up, corner))
                        x += 1
                    }
                }
                index = base + stride
                y += 1
            }
        }
    }

    /// The Paeth predictor of the PNG filter: the closest of a, b and c, ties to a.
    private static func paeth(_ a: Int, _ b: Int, _ c: Int) -> Int {
        let p = a + b - c
        let pa = abs(p - a)
        let pb = abs(p - b)
        let pc = abs(p - c)
        if pa <= pb, pa <= pc { return a }
        if pb <= pc { return b }
        return c
    }

    // MARK: To RGBA (rule 8)

    /// The picture as straight RGBA 8 bits, top row first, from the unfiltered buffer. The
    /// common cases — depth 8 of every colour type this decoder reads, and depth 16 (the high
    /// byte) — run as direct loops over the two buffers; depths 1, 2 and 4 keep a generic path
    /// that unpacks the packed samples. The tRNS key of grey and RGB pictures is read once and
    /// compared in the same loop, at the file's own depth (16-bit values in full). `isCancelled`
    /// is checked every 64 rows.
    private func toRGBA(_ buffer: [UInt8], file: UnsafeRawBufferPointer, width: Int,
                        height: Int, stride: Int, header: Header, walk: Walk,
                        isCancelled: () -> Bool) throws -> [UInt8] {
        let depth = header.depth
        let colourType = header.colourType
        // A cancellation already asked is met before the output, the largest allocation.
        if isCancelled() { throw CancellationError() }
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        try buffer.withUnsafeBufferPointer { source in
            // The tRNS keys of grey (one value) and RGB (three), read from the file: 16-bit
            // big-endian whatever the depth, checked against 2^depth − 1 by the walk; -1 when
            // there is none, which no sample equals.
            var keys = [-1, -1, -1]
            if walk.trnsLength > 0, colourType == 0 || colourType == 2 {
                for channel in 0 ..< (colourType == 0 ? 1 : 3) {
                    let at = walk.trnsStart + 2 * channel
                    keys[channel] = Int(file[at]) << 8 | Int(file[at + 1])
                }
            }
            // The palette tables for colour type 3, built once from the PLTE range the walk kept,
            // in the file (read here, after the budget check); the tRNS alphas follow.
            var palette: [[UInt8]] = []
            if colourType == 3 {
                palette = paletteTables(file: file, walk: walk)
            }
            let greyKey = keys[0], redKey = keys[0], greenKey = keys[1], blueKey = keys[2]
            try pixels.withUnsafeMutableBufferPointer { destination in
                var y = 0
                while y < height {
                    if y % 64 == 0, isCancelled() { throw CancellationError() }
                    let base = y * (1 + stride) + 1
                    var o = 4 * y * width
                    var x = 0
                    switch (colourType, depth) {
                    case (2, 8):
                        while x < width {
                            let s = base + 3 * x
                            let r = source[s], g = source[s + 1], b = source[s + 2]
                            destination[o] = r
                            destination[o + 1] = g
                            destination[o + 2] = b
                            destination[o + 3] = Int(r) == redKey && Int(g) == greenKey
                                && Int(b) == blueKey ? 0 : 255
                            o += 4
                            x += 1
                        }
                    case (6, 8):
                        while x < width {
                            let s = base + 4 * x
                            destination[o] = source[s]
                            destination[o + 1] = source[s + 1]
                            destination[o + 2] = source[s + 2]
                            destination[o + 3] = source[s + 3]
                            o += 4
                            x += 1
                        }
                    case (4, 8):
                        while x < width {
                            let grey = source[base + 2 * x]
                            destination[o] = grey
                            destination[o + 1] = grey
                            destination[o + 2] = grey
                            destination[o + 3] = source[base + 2 * x + 1]
                            o += 4
                            x += 1
                        }
                    case (0, 8):
                        while x < width {
                            let grey = source[base + x]
                            destination[o] = grey
                            destination[o + 1] = grey
                            destination[o + 2] = grey
                            destination[o + 3] = Int(grey) == greyKey ? 0 : 255
                            o += 4
                            x += 1
                        }
                    case (3, 8):
                        while x < width {
                            let index = Int(source[base + x])
                            guard index < palette.count else { throw ClassicPNGError.badData }
                            let entry = palette[index]
                            destination[o] = entry[0]
                            destination[o + 1] = entry[1]
                            destination[o + 2] = entry[2]
                            destination[o + 3] = entry[3]
                            o += 4
                            x += 1
                        }
                    case (0, 16):
                        while x < width {
                            let s = base + 2 * x
                            let grey = source[s]
                            let full = Int(grey) << 8 | Int(source[s + 1])
                            destination[o] = grey
                            destination[o + 1] = grey
                            destination[o + 2] = grey
                            destination[o + 3] = full == greyKey ? 0 : 255
                            o += 4
                            x += 1
                        }
                    case (2, 16):
                        while x < width {
                            let s = base + 6 * x
                            let red = Int(source[s]) << 8 | Int(source[s + 1])
                            let green = Int(source[s + 2]) << 8 | Int(source[s + 3])
                            let blue = Int(source[s + 4]) << 8 | Int(source[s + 5])
                            destination[o] = source[s]
                            destination[o + 1] = source[s + 2]
                            destination[o + 2] = source[s + 4]
                            destination[o + 3] = red == redKey && green == greenKey
                                && blue == blueKey ? 0 : 255
                            o += 4
                            x += 1
                        }
                    case (4, 16):
                        while x < width {
                            let s = base + 4 * x
                            let grey = source[s]
                            destination[o] = grey
                            destination[o + 1] = grey
                            destination[o + 2] = grey
                            destination[o + 3] = source[s + 2]
                            o += 4
                            x += 1
                        }
                    case (6, 16):
                        while x < width {
                            let s = base + 8 * x
                            destination[o] = source[s]
                            destination[o + 1] = source[s + 2]
                            destination[o + 2] = source[s + 4]
                            destination[o + 3] = source[s + 6]
                            o += 4
                            x += 1
                        }
                    default:
                        // Depths 1, 2 and 4: grey and indexed only — the other colour types are
                        // refused at those depths by `checkHeader`. The samples are packed from
                        // the most significant bit, rows padded to a byte; a grey scales to
                        // 0…255 (value × 255 / (2^depth − 1)) and its tRNS key is compared at
                        // the packed depth.
                        let scale = (1 << depth) - 1
                        while x < width {
                            let value = Self.sample(source, base, x * depth, depth)
                            if colourType == 3 {
                                guard value < palette.count else { throw ClassicPNGError.badData }
                                let entry = palette[value]
                                destination[o] = entry[0]
                                destination[o + 1] = entry[1]
                                destination[o + 2] = entry[2]
                                destination[o + 3] = entry[3]
                            } else {
                                let grey = UInt8(truncatingIfNeeded: value * 255 / scale)
                                destination[o] = grey
                                destination[o + 1] = grey
                                destination[o + 2] = grey
                                destination[o + 3] = value == greyKey ? 0 : 255
                            }
                            o += 4
                            x += 1
                        }
                    }
                    y += 1
                }
            }
        }
        return pixels
    }

    /// One sample of `depth` bits at bit offset `bit` of the packed row: the most significant
    /// bits first, rows padded to a byte. `source` is the unfiltered buffer, `start` the byte the
    /// sample's row data begins at.
    private static func sample(_ source: UnsafeBufferPointer<UInt8>, _ start: Int, _ bit: Int,
                               _ depth: Int) -> Int {
        var value = 0
        for k in 0 ..< depth {
            let position = start * 8 + bit + k
            let byte = source[position / 8]
            let shift = 7 - (position % 8)
            value = (value << 1) | Int((byte >> UInt8(shift)) & 1)
        }
        return value
    }

    /// The palette as 256 RGBA entries (or as many as the file's PLTE holds), from the PLTE
    /// range the walk kept, read after the budget check. The tRNS alphas follow the palette's
    /// tRNS: entries beyond its length are 255.
    private func paletteTables(file source: UnsafeRawBufferPointer, walk: Walk) -> [[UInt8]] {
        let entries = walk.paletteLength / 3
        var table = [[UInt8]](repeating: [0, 0, 0, 255], count: entries)
        for entry in 0 ..< entries {
            let start = walk.paletteStart + 3 * entry
            table[entry] = [source[start], source[start + 1], source[start + 2], 255]
        }
        if walk.trnsLength > 0 {
            for entry in 0 ..< min(entries, walk.trnsLength) {
                table[entry][3] = source[walk.trnsStart + entry]
            }
        }
        return table
    }

}