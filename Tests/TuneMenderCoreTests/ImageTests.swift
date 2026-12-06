import XCTest
@testable import TuneMenderCore

final class ImageTests: XCTestCase {
    func testInspectsBaselineAndProgressiveJPEG() {
        let baseline = ImageInspector.inspect(TestImage.jpeg(640, 480))
        XCTAssertEqual(baseline.format, .jpeg)
        XCTAssertEqual([baseline.width, baseline.height], [640, 480])
        XCTAssertFalse(baseline.isProgressive)
        XCTAssertEqual(baseline.components, 3)
        XCTAssertEqual(baseline.precision, 8)

        let progressive = ImageInspector.inspect(TestImage.jpeg(640, 480, progressive: true))
        XCTAssertTrue(progressive.isProgressive)
        XCTAssertFalse(progressive.isCanonical)
    }

    func testInspectsPNG() {
        let info = ImageInspector.inspect(TestImage.png(321, 123))
        XCTAssertEqual(info.format, .png)
        XCTAssertEqual([info.width, info.height], [321, 123])
        XCTAssertFalse(info.isCanonical)
    }

    func testDetectsMissingJFIFAndEmptySegment() {
        let canonical = TestImage.canonical()
        XCTAssertTrue(ImageInspector.inspect(canonical).isCanonical)

        let exifOnly = ImageInspector.inspect(TestImage.withoutJFIF(canonical, emptySegment: false))
        XCTAssertFalse(exifOnly.startsWithJFIF)
        XCTAssertFalse(exifOnly.hasEmptyAppSegment)
        XCTAssertFalse(exifOnly.isCanonical)
        XCTAssertEqual(exifOnly.width, 300)

        let withEmpty = ImageInspector.inspect(TestImage.withoutJFIF(canonical, emptySegment: true))
        XCTAssertTrue(withEmpty.hasEmptyAppSegment)
        XCTAssertFalse(withEmpty.isCanonical)
    }

    func testTooLargeIsNotCanonical() {
        let info = ImageInspector.inspect(TestImage.jpeg(801, 800))
        XCTAssertTrue(info.isTooLarge)
        XCTAssertFalse(info.isCanonical)
    }

    func testUnknownBytes() {
        XCTAssertEqual(ImageInspector.inspect(Data([1, 2, 3])).format, .other)
    }

    func testNormalizeShrinksLargeSquare() throws {
        let info = ImageInspector.inspect(try CoverNormalizer.normalize(TestImage.jpeg(1600, 1600)))
        XCTAssertEqual([info.width, info.height], [800, 800])
        XCTAssertTrue(info.isCanonical)
    }

    func testNormalizeKeepsProportions() throws {
        let info = ImageInspector.inspect(try CoverNormalizer.normalize(TestImage.jpeg(1200, 600)))
        XCTAssertEqual([info.width, info.height], [800, 400])
        XCTAssertTrue(info.isCanonical)
    }

    func testNormalizeNeverEnlarges() throws {
        let info = ImageInspector.inspect(try CoverNormalizer.normalize(TestImage.jpeg(300, 300, progressive: true)))
        XCTAssertEqual([info.width, info.height], [300, 300])
        XCTAssertTrue(info.isCanonical)
    }

    func testNormalizeFlattensTransparentPNG() throws {
        let output = try CoverNormalizer.normalize(TestImage.png(400, 400, alpha: true))
        let info = ImageInspector.inspect(output)
        XCTAssertTrue(info.isCanonical)
        XCTAssertEqual([info.width, info.height], [400, 400])
        // The transparent corner must come out white, not black.
        let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(output as CFData, nil)!, 0, nil)!
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: -380, y: -10, width: 400, height: 400))   // Samples source pixel (380, 10).
        let pixel = context.data!.assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(pixel[0], 240)
        XCTAssertGreaterThan(pixel[1], 240)
        XCTAssertGreaterThan(pixel[2], 240)
    }

    func testNormalizeReturnsCanonicalBytesUntouched() throws {
        let canonical = TestImage.canonical()
        XCTAssertEqual(try CoverNormalizer.normalize(canonical), canonical)
    }

    func testNormalizeRepairsHeaderWithoutResizing() throws {
        let odd = TestImage.withoutJFIF(TestImage.canonical(), emptySegment: true)
        let info = ImageInspector.inspect(try CoverNormalizer.normalize(odd))
        XCTAssertTrue(info.isCanonical)
        XCTAssertEqual(info.width, 300)
    }

    func testNormalizeRejectsGarbage() {
        XCTAssertThrowsError(try CoverNormalizer.normalize(Data([0, 1, 2, 3])))
    }

    func testFATNames() {
        XCTAssertEqual(FATName.sanitize("AC/DC: Back?"), "AC_DC_ Back_")
        XCTAssertEqual(FATName.sanitize("Album... "), "Album")
        XCTAssertEqual(FATName.sanitize("a\u{07}b"), "a_b")
        XCTAssertEqual(FATName.sanitize(String(repeating: "x", count: 300)).count, 200)
        XCTAssertEqual(FATName.sanitize("..."), "_")
    }
}
