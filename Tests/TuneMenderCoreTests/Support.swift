import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import TuneMenderCore

/// A scratch folder removed when the test ends.
final class Scratch {
    let url: URL
    init() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("tunemender-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func folder(_ name: String) -> URL {
        let folder = url.appendingPathComponent(name, isDirectory: true)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Copies a fixture into `folder` under `name` (default: the fixture's own name).
    @discardableResult
    func add(_ fixture: String, to folder: URL, as name: String? = nil) -> URL {
        let source = Bundle.module.url(forResource: "Fixtures/\(fixture)", withExtension: nil)!
        let destination = folder.appendingPathComponent(name ?? fixture)
        try! FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}

enum TestImage {
    /// A solid picture with a diagonal, so scaling has something to chew on.
    static func cgImage(width: Int, height: Int, alpha: Bool = false) -> CGImage {
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
        if !alpha {
            context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.setLineWidth(CGFloat(max(width, height)) / 20)
        context.move(to: .zero)
        context.addLine(to: CGPoint(x: width, y: height))
        context.strokePath()
        return context.makeImage()!
    }

    static func encode(_ image: CGImage, type: UTType, properties: [CFString: Any] = [:]) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }

    static func jpeg(_ width: Int, _ height: Int, progressive: Bool = false) -> Data {
        encode(cgImage(width: width, height: height), type: .jpeg,
               properties: [kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: progressive]])
    }

    static func png(_ width: Int, _ height: Int, alpha: Bool = false) -> Data {
        encode(cgImage(width: width, height: height, alpha: alpha), type: .png)
    }

    /// A cover the app considers canonical.
    static func canonical(_ side: Int = 300, seed: Int = 0) -> Data {
        try! CoverNormalizer.normalize(jpeg(side + seed, side))
    }

    /// Replaces the JFIF APP0 of a canonical JPEG with an Exif APP1, optionally followed by an empty APP1.
    static func withoutJFIF(_ canonical: Data, emptySegment: Bool) -> Data {
        var bytes = [UInt8](canonical)
        precondition(bytes[2] == 0xFF && bytes[3] == 0xE0)
        let length = Int(bytes[4]) << 8 | Int(bytes[5])
        bytes.removeSubrange(2..<(4 + length))
        var header: [UInt8] = [0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00]
        if emptySegment { header += [0xFF, 0xE1, 0x00, 0x02] }
        bytes.insert(contentsOf: header, at: 2)
        return Data(bytes)
    }
}

extension Profile {
    /// A player that reads FLAC and M4A: for the tests that are not about conversion.
    static var readingLossless: Profile {
        var profile = Profile(name: "Test")
        profile.reads = [.mp3, .flac, .m4a]
        return profile
    }
}

extension XCTestCase {
    /// Embeds pictures in a file, as given.
    func embed(_ pictures: [RawPicture], in url: URL, file: StaticString = #filePath, line: UInt = #line) {
        guard let tagFile = TagFile(url: url, readOnly: false) else { return XCTFail("cannot open \(url.lastPathComponent)", file: file, line: line) }
        XCTAssertTrue(tagFile.setPictures(pictures), file: file, line: line)
        XCTAssertTrue(tagFile.save(), file: file, line: line)
        tagFile.close()
    }

    func embed(_ data: Data, type: String = "Front Cover", in url: URL) {
        embed([RawPicture(data: data, mime: "image/jpeg", type: type)], in: url)
    }

    func setTags(_ tags: [String: String], in url: URL) {
        let tagFile = TagFile(url: url, readOnly: false)!
        for (key, value) in tags { tagFile.setProperty(key, value) }
        XCTAssertTrue(tagFile.save())
        tagFile.close()
    }

    func pictures(of url: URL) -> [RawPicture] {
        let tagFile = TagFile(url: url, readOnly: true)!
        defer { tagFile.close() }
        return tagFile.pictures()
    }

    func tags(of url: URL) -> [String: String] {
        let tagFile = TagFile(url: url, readOnly: true)!
        defer { tagFile.close() }
        return tagFile.allProperties()
    }

    func modificationDate(_ url: URL) -> Date {
        try! FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
    }

    func codes(_ album: Album) -> Set<DiagnosticCode> { Set(album.diagnostics.map(\.code)) }
}
