import XCTest
import CoreGraphics
import ImageIO
@testable import TuneMenderCore

/// Real Classic skins, read from a folder on this Mac and never kept in the repository: their
/// authors did not allow redistribution. Skipped unless `TUNEMENDER_CLASSIC_CORPUS` names a folder
/// of `.wsz` files.
final class ClassicCorpusTests: XCTestCase {
    private func corpus() throws -> [URL] {
        guard let path = ProcessInfo.processInfo.environment["TUNEMENDER_CLASSIC_CORPUS"], !path.isEmpty else {
            throw XCTSkip("TUNEMENDER_CLASSIC_CORPUS is not set")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { ["wsz", "zip"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { throw XCTSkip("no .wsz file in \(path)") }
        return files
    }

    func testEveryArchiveOpensAndEveryEntryReadsBack() throws {
        var failures: [String] = []
        let files = try corpus()
        for url in files {
            do {
                let archive = try ClassicArchive(data: Data(contentsOf: url))
                if archive.entries.isEmpty { failures.append("\(url.lastPathComponent): no entry") }
                for entry in archive.entries where try archive.data(for: entry.name)?.count != entry.size {
                    failures.append("\(url.lastPathComponent): \(entry.name) reads back wrong")
                }
            } catch {
                failures.append("\(url.lastPathComponent): \(error)")
            }
        }
        print("Classic corpus, archives: \(files.count - failures.count) of \(files.count) read")
        XCTAssertEqual(failures, [])
    }

    /// Every skin parses: none throws, and the report says how complete each is.
    func testEverySkinParses() throws {
        var failures: [String] = []
        var statuses: [String: Int] = [:]
        var invalid: [String: Int] = [:]
        var regions = 0
        for url in try corpus() {
            do {
                let skin = try ClassicSkin.parse(ClassicArchive(data: Data(contentsOf: url)))
                statuses["\(skin.report.status)", default: 0] += 1
                if !skin.regions.isEmpty { regions += 1 }
                for line in skin.report.lines where line.status == .missing && line.resource.hasSuffix(".BMP") {
                    invalid["missing \(line.resource)", default: 0] += 1
                }
                for line in skin.report.lines where line.status == .invalid {
                    invalid["invalid \(line.resource): \(line.detail.prefix(60))", default: 0] += 1
                    if ProcessInfo.processInfo.environment["CLASSIC_CORPUS_VERBOSE"] != nil {
                        print("Classic corpus, \(url.lastPathComponent) \(line.resource) invalid: \(line.detail)")
                    }
                }
            } catch {
                failures.append("\(url.lastPathComponent): \(error)")
            }
        }
        print("Classic corpus, skins: \(statuses.sorted { $0.key < $1.key }), \(regions) with a window shape")
        for (line, count) in invalid.sorted(by: { $0.value > $1.value }) { print("Classic corpus, ×\(count): \(line)") }
        XCTAssertEqual(failures, [])
    }

    /// Every bitmap of every skin, decoded here and by the system's own decoder (ImageIO): the
    /// same size and the same colour at every pixel. Files the system cannot read are counted, not
    /// compared. Run-length files are decoded but not compared: after a "delta" escape ImageIO
    /// puts the next pixels on the wrong row (an independent decoding agrees with ours, and with
    /// the format), and their unit tests cover them.
    func testEveryBitmapMatchesTheSystemDecoder() throws {
        var compared = 0, systemCannot = 0, runLength = 0
        var failures: [String] = []
        for url in try corpus() {
            guard let archive = try? ClassicArchive(data: Data(contentsOf: url)) else { continue }
            for entry in archive.entries where entry.name.hasSuffix(".BMP") {
                guard let data = try? archive.data(for: entry.name) else { continue }
                let label = "\(url.lastPathComponent) \(entry.name)"
                let ours: ClassicBitmap
                do { ours = try ClassicBitmap(bmp: data) } catch {
                    failures.append("\(label): \(error)")
                    continue
                }
                // Bits per pixel at 28 and compression at 30 for the usual headers of 40 bytes and more.
                let bits = data.count > 30 ? Int(data[data.startIndex + 28]) : 0
                let compression = data.count > 34 ? Int(data[data.startIndex + 30]) : 0
                if compression == 1 || compression == 2 { runLength += 1; continue }
                guard let theirs = Self.systemPixels(data) else { systemCannot += 1; continue }
                compared += 1
                guard theirs.width == ours.width, theirs.height == ours.height else {
                    failures.append("\(label): size \(ours.width)×\(ours.height), system \(theirs.width)×\(theirs.height)")
                    continue
                }
                // Colour only, and only where the system sees an opaque pixel: it honours the fourth
                // byte of 32-bit files, which the original player ignored (so do we). Rounding of
                // 16-bit colours may differ: the system widens 5 bits by shifting (31 → 248), we
                // scale (31 → 255).
                var differing = 0, largest = 0, first = ""
                for index in stride(from: 0, to: ours.pixels.count, by: 4) where theirs.pixels[index + 3] == 255 {
                    let delta = (0..<3).map { abs(Int(ours.pixels[index + $0]) - Int(theirs.pixels[index + $0])) }.max() ?? 0
                    if delta > (bits == 16 ? 8 : 1) {
                        if differing == 0 { first = "first at \(index / 4 % ours.width),\(index / 4 / ours.width)" }
                        differing += 1
                    }
                    largest = max(largest, delta)
                }
                if differing > 0 { failures.append("\(label): \(differing) pixels differ by up to \(largest), \(first)") }
            }
        }
        print("Classic corpus, bitmaps: \(compared) compared with the system, \(systemCannot) it cannot read, \(runLength) run-length ones decoded only")
        XCTAssertEqual(failures, [])
    }

    /// The system's decoding, drawn into premultiplied RGBA: where alpha is 255, the colours are
    /// the straight ones.
    private static func systemPixels(_ data: Data) -> (width: Int, height: Int, pixels: [UInt8])? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: 4 * width,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (width, height, pixels) : nil
    }
}
