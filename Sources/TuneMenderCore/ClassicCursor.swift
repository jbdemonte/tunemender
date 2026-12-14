import Foundation

/// Untrusted Windows resources are data. Decode the icon directory and RIFF
/// container here and leave all image work to the bounded Classic readers.
public struct ClassicCursor: Sendable {
    public struct Frame: Sendable {
        public let image: ClassicBitmap
        public let x, y: Int
        public let seconds: Double
    }
    public let frames: [Frame]

    public init(data: Data, limits: ClassicBitmapLimits = .standard, budget: Int = 8 * 1024 * 1024) throws {
        guard data.count <= limits.fileBytes else { throw ClassicBitmapError.tooLarge }
        let bytes = CursorBytes(bytes: Array(data))
        let limit = min(budget, 8 * 1024 * 1024)
        if bytes.tag(0) == "RIFF" {
            frames = try bytes.animation(limits, limit)
        } else {
            frames = [try bytes.icon(limits, limit)]
        }
    }
}

private struct CursorBytes {
    typealias Frame = ClassicCursor.Frame
    let bytes: [UInt8]
    // Callers check fixed headers before reading fields.
    func word(_ i: Int) -> Int { Int(bytes[i]) | (Int(bytes[i+1]) << 8) }
    func long(_ i: Int) -> Int { word(i) | (word(i+2) << 16) }
    func tag(_ i: Int) -> String {
        String(decoding: bytes.dropFirst(i).prefix(4), as: UTF8.self)
    }

    func icon(_ limits: ClassicBitmapLimits, _ budget: Int) throws -> Frame {
        guard bytes.count >= 22, word(0) == 0, word(2) == 2, (1...64).contains(word(4)),
              6 + word(4) * 16 <= bytes.count else { throw ClassicPNGError.badData }
        let width = bytes[6] == 0 ? 256 : Int(bytes[6])
        let height = bytes[7] == 0 ? 256 : Int(bytes[7])
        let x = word(10), y = word(12), size = long(14), start = long(18)
        guard start >= 6 + word(4) * 16, size >= 40, start + size <= bytes.count,
              x < width, y < height, width * height * 4 <= budget else { throw ClassicPNGError.badSize }
        let image: ClassicBitmap
        if bytes[start] == 137 {
            let png = Data(bytes[start ..< start + size])
            let info = try ClassicPNG.info(png, limits: limits)
            guard info.width == width && info.height == height else { throw ClassicPNGError.badSize }
            image = try ClassicPNG.decode(png, limits: limits)
        } else {
            // DIB height includes the one-bit AND mask below the colour image.
            let bits = word(start + 14)
            guard long(start) == 40, long(start + 4) == width, long(start + 8) == 2 * height,
                  word(start + 12) == 1, [1,4,8,16,24,32].contains(bits), long(start + 16) == 0
            else { throw ClassicPNGError.badData }
            let used = long(start + 32)
            let palette = used == 0 && bits <= 8 ? (1 << bits) : used
            let row = ((width * bits + 31) / 32) * 4
            let maskRow = ((width + 31) / 32) * 4
            let offset = 40 + palette * 4
            let mask = start + offset + row * height
            guard palette <= 256, mask + maskRow * height <= start + size else { throw ClassicPNGError.truncated }
            var bmp = [UInt8](repeating: 0, count: 14)
            bmp[0] = 66
            bmp[1] = 77
            bmp.append(contentsOf: bytes[start ..< mask])
            for (position, value) in [(2, bmp.count), (10, offset + 14), (22, height), (34, row * height)] {
                for n in 0..<4 { bmp[position+n] = UInt8(truncatingIfNeeded: value >> (8*n)) }
            }
            var pixels = try ClassicBitmap(bmp: Data(bmp), limits: limits).pixels
            let alpha = bits == 32 && stride(from: start + offset + 3, to: mask, by: 4).contains { bytes[$0] > 0 }
            for j in 0..<height {
                for i in 0..<width {
                    let p = ((height - 1 - j) * width + i) * 4 + 3
                    if alpha { pixels[p] = bytes[start + offset + row*j + 4*i + 3] }
                    else if bytes[mask + j*maskRow + i/8] & (128 >> (i % 8)) != 0 { pixels[p] = 0 }
                }
            }
            image = ClassicBitmap(width: width, height: height, pixels: pixels)
        }
        return Frame(image: image, x: x, y: y, seconds: 0)
    }

    func animation(_ limits: ClassicBitmapLimits, _ budget: Int) throws -> [Frame] {
        guard bytes.count >= 12, tag(8) == "ACON", long(4) == bytes.count - 8 else { throw ClassicPNGError.badData }
        var header: Int?, rates: [Int]?, sequence: [Int]?, pictures = [Frame]()
        var remaining = budget
        func chunks(_ range: Range<Int>, icons: Bool) throws {
            var i = range.lowerBound
            while i < range.upperBound {
                guard i + 8 <= range.upperBound else { throw ClassicPNGError.truncated }
                let length = long(i+4), p = i+8, end = p+length
                guard end + length % 2 <= range.upperBound else { throw ClassicPNGError.truncated }
                let name = tag(i)
                switch (icons, name) {
                case (false, "anih"):
                    guard length == 36, long(p) == 36, header == nil else { throw ClassicPNGError.badData }
                    header = p
                case (false, "rate"), (false, "seq "):
                    guard length % 4 == 0, length <= 256 else { throw ClassicPNGError.badData }
                    let entries = stride(from: p, to: end, by: 4).map(long)
                    if name == "rate" { rates = entries } else { sequence = entries }
                case (false, "LIST") where length >= 4 && tag(p) == "fram":
                    try chunks((p+4)..<end, icons: true)
                case (true, "icon"):
                    guard pictures.count < 64 else { throw ClassicPNGError.tooLarge }
                    let picture = try CursorBytes(bytes: Array(bytes[p..<end])).icon(limits, remaining)
                    remaining -= picture.image.pixels.count
                    pictures.append(picture)
                default: break
                }
                i = end + length % 2
            }
        }
        try chunks(12..<bytes.count, icons: false)
        guard let h = header, long(h+4) == pictures.count, (1...64).contains(long(h+8)), long(h+32) & 1 == 1
        else { throw ClassicPNGError.badData }
        let count = long(h+8)
        guard (rates?.count ?? count) == count, (sequence?.count ?? count) == count,
              long(h+32) & 2 == 0 || sequence != nil else { throw ClassicPNGError.badData }
        var steps = [Frame](), cost = 0
        for step in 0..<count {
            let index = sequence?[step] ?? step
            guard index < pictures.count else { throw ClassicPNGError.badData }
            let picture = pictures[index]
            cost += picture.image.pixels.count
            guard cost <= budget else { throw ClassicPNGError.tooLarge }
            let ticks = rates?[step] ?? long(h+28)
            steps.append(Frame(image: picture.image, x: picture.x, y: picture.y, seconds: Double(max(1, ticks)) / 60))
        }
        return steps
    }
}
