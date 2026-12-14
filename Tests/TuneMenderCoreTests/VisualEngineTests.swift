import XCTest
@testable import TuneMenderCore

final class VisualEngineTests: XCTestCase {
    private let files = FileManager.default
    private var folder: URL!
    private var bundle: URL { folder.appendingPathComponent("supplied") }
    private var user: URL { folder.appendingPathComponent("user") }

    override func setUpWithError() throws {
        folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for directory in [bundle, user] { try files.createDirectory(at: directory, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws { try files.removeItem(at: folder) }

    @discardableResult
    private func write(_ path: String, _ text: String = "[preset00]\nx=1", supplied: Bool = false) throws -> URL {
        let url = (supplied ? bundle : user).appendingPathComponent(path)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func scan() -> [VisualPreset] { VisualPreset.scan(.milkdrop, supplied: bundle, user: user).items }

    func testNamesakesSearchAndRestoration() throws {
        try write("River.milk", supplied: true)
        try write("River.milk")
        try write("Été/Theme 10.MILK")
        try write("Été/Theme 2.milk")
        try write(".secret.milk")
        try write("wrong.avs")
        try write(".secret/preset.milk")
        try write("Folder.app/hidden.milk")
        let list = scan()
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(Set(list.map(\.id)).count, 4)
        XCTAssertTrue(list.first?.supplied == true)
        XCTAssertEqual(VisualPreset.filtered(list, query: "ETE/the").map(\.name), ["Theme 2", "Theme 10"])
        let item = try XCTUnwrap(list.first { !$0.supplied && $0.name == "River" })
        XCTAssertEqual(VisualPreset.restore(item.id, in: scan(), excluding: []), item)
        XCTAssertEqual(VisualPreset.restore(item.id, in: scan(), excluding: [item.id]), list.first)
        try files.removeItem(at: user.appendingPathComponent("River.milk"))
        XCTAssertEqual(VisualPreset.restore(item.id, in: scan(), excluding: []), list.first)
        XCTAssertThrowsError(try item.bytes())
    }

    func testBoundedStepsWithFailures() throws {
        for name in ["A", "B", "C"] { try write(name + ".milk") }
        let list = scan()
        XCTAssertEqual(list.count, 3)
        guard list.count == 3 else { return }
        func step(_ i: Int, _ direction: Int, _ failed: [Int] = [], random: Bool = false) -> VisualPreset? {
            VisualPreset.step(in: list, after: list[i].id, direction: direction, random: random,
                              excluding: Set(failed.map { list[$0].id }))
        }
        XCTAssertEqual(step(0, -1), list.last)
        XCTAssertEqual(step(2, 1), list.first)
        XCTAssertEqual(step(1, 1, [2]), list.first)
        XCTAssertEqual(step(1, -1, [0], random: true), list.last)
        XCTAssertNil(step(0, 1, [1, 2]))
        XCTAssertNil(step(0, 1, [1, 2], random: true))
        XCTAssertNil(VisualPreset.step(in: [list[0]], after: nil, direction: 1, random: true, excluding: []))
    }

    func testLimitsAndMalformedInputs() throws {
        try write("nested/ok.milk", "\u{feff}[Preset00]\nfoo=1")
        try write("empty.milk", "")
        try write("nul.milk", "[preset00]\nx=\0y")
        try write("wrong.milk", "not a preset")
        let huge = try write("huge.milk")
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(VisualPreset.byteLimit + 1))
        try handle.close()
        for item in scan() {
            if item.name == "ok" { XCTAssertNoThrow(try item.bytes()) }
            else { XCTAssertThrowsError(try item.bytes()) }
        }
        let bounded = VisualPreset.scan(.milkdrop, supplied: bundle, user: user, presetLimit: 2)
        XCTAssertEqual(bounded.items.count, 2)
        XCTAssertTrue(bounded.truncated)
        XCTAssertTrue(VisualPreset.scan(.milkdrop, supplied: bundle, user: user, depth: 1).truncated)
        XCTAssertTrue(VisualPreset.scan(.milkdrop, supplied: bundle, user: user, entryLimit: 1).truncated)
        for version in 1...3 { try write("Version \(version).avs", "Nullsoft AVS Preset 0.\(version)\u{1a}\0\0") }
        let avs = VisualPreset.scan(.avs, supplied: bundle, user: user).items
        XCTAssertEqual(avs.compactMap { try? $0.bytes() }.count, 2)
    }

    func testReplacedPathsAreNotFollowed() throws {
        let actual = try write("a/file.milk")
        let outside = try write("private.milk", supplied: true)
        try files.createSymbolicLink(at: user.appendingPathComponent("link.milk"), withDestinationURL: outside)
        try files.createSymbolicLink(at: user.appendingPathComponent("directory"), withDestinationURL: bundle)
        let items = scan().filter { !$0.supplied }
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertNoThrow(try item.bytes())
        try files.removeItem(at: actual)
        try files.createSymbolicLink(at: actual, withDestinationURL: outside)
        XCTAssertThrowsError(try item.bytes())
        try files.removeItem(at: actual.deletingLastPathComponent())
        try write("file.milk", supplied: true)
        try files.createSymbolicLink(at: actual.deletingLastPathComponent(), withDestinationURL: bundle)
        XCTAssertThrowsError(try item.bytes())
        try files.removeItem(at: user)
        try files.createSymbolicLink(at: user, withDestinationURL: bundle)
        XCTAssertTrue(scan().allSatisfy(\.supplied))
    }

    func testSampleRatesAndAliasing() {
        var filter = VisualPCM.Filter()
        for rate in [8000.0, 44100, 48000, 96000, 192000] {
            let count = VisualPCM.needed(rate: rate)
            let tone = (0..<count).map { Float(sin(Double($0) * 2 * .pi * 440 / rate)) }
            let pcm = VisualPCM(left: tone, right: tone.map { -$0 }, rate: rate)
            let interleaved = filter.interleave(pcm)
            XCTAssertEqual(interleaved.count, 4096)
            for i in stride(from: 200, to: 1900, by: 79) {
                let ideal = Float(sin(Double(i) * 2 * .pi * 440 / 44100))
                XCTAssertEqual(interleaved[2*i], ideal, accuracy: 0.008)
                XCTAssertEqual(interleaved[2*i + 1], -ideal, accuracy: 0.008)
            }
            if rate >= 96000 {
                let high = (0..<count).map { Float(sin(Double($0) * 2 * .pi * 32000 / rate)) }
                let muted = filter.interleave(VisualPCM(left: high, right: [], rate: rate))
                XCTAssertLessThan(muted[200..<3800].map(abs).max() ?? 1, 0.005)
            }
        }
    }

    func testMonoFiniteAndDiscontinuity() {
        var filter = VisualPCM.Filter()
        let mono = VisualPCM(left: [.nan, -.infinity, -2, 5], right: [], rate: 44100)
        XCTAssertEqual(Array(filter.interleave(mono).prefix(8)), [0, 0, 0, 0, -1, -1, 1, 1])
        let trailing = VisualPCM(left: [1], right: [-1], rate: 44100, trailing: true)
        XCTAssertEqual(Array(filter.interleave(trailing).suffix(2)), [1, -1])
        let mixed = VisualPCM(left: [Float](repeating: 1, count: 3000), right: [], rate: 48000, trailing: true)
        XCTAssertEqual(filter.interleave(mixed)[220], 1, accuracy: 0.001)
        XCTAssertTrue(filter.interleave(.silence).allSatisfy { $0 == 0 })
        XCTAssertTrue(filter.interleave(VisualPCM(left: [1], right: [], rate: .nan)).allSatisfy { $0 == 0 })
        let ramp = (0..<4000).map(Float.init)
        XCTAssertEqual(VisualPCM(left: ramp, right: [], rate: 48000, trailing: true).native.left.first, 1952)
        XCTAssertEqual(VisualPCM(left: ramp, right: [], rate: 48000).native.left.first, 0)
    }

    func testCuePositionsAndEOF() {
        let cue = VisualPosition(time: 1.5, cueStart: 60, cueEnd: 61.51)
        XCTAssertEqual(cue.range(rate: 48000, count: 2048), 2952000..<2952480)
        XCTAssertEqual(VisualPosition(time: 2, cueStart: 60, cueEnd: 62).range(rate: 44100, count: 2048)?.count, 0)
        XCTAssertNil(cue.range(rate: .infinity, count: 2048))
        XCTAssertNil(cue.range(rate: -1, count: 2048))
    }

    func testGeometryWireAndStaleResults() throws {
        for ratio in [0.01, 0.6, 0.75, 1, 1.333, 1.777, 5] {
            let goom = try XCTUnwrap(VisualSize(engine: .goom, aspect: ratio))
            XCTAssertTrue((240...800).contains(goom.width) && (160...600).contains(goom.height))
            let avs = try XCTUnwrap(VisualSize(engine: .avs, aspect: ratio))
            XCTAssertTrue(avs.width <= 640 && avs.height <= 480)
            XCTAssertEqual(avs.width % 4, 0)
            XCTAssertEqual(avs.height % 2, 0)
        }
        XCTAssertNil(VisualSize(engine: .native, aspect: 1))
        let size = try XCTUnwrap(VisualSize(engine: .milkdrop, aspect: 16.0 / 9))
        XCTAssertEqual(size.bytes, 1280 * 720 * 4)
        XCTAssertEqual(VisualSize(engine: .milkdrop, aspect: 16.0 / 9, shared: true)?.bytes, 960 * 540 * 4)
        func reply(_ words: [UInt32]) -> VisualFrame.Status? {
            VisualFrame.reply(words.withUnsafeBytes { Data($0) }, size: size)
        }
        XCTAssertEqual(reply([VisualFrame.magic, 0, UInt32(size.bytes)]), .ok)
        XCTAssertEqual(reply([VisualFrame.magic, 1, 0]), .rejected)
        XCTAssertNil(reply([VisualFrame.magic, 0, .max]))
        XCTAssertNil(reply([VisualFrame.magic, 2, 4]))
        XCTAssertNil(reply([0, 0, UInt32(size.bytes)]))
        XCTAssertNil(reply([VisualFrame.magic]))
        let samples = [Float](repeating: 0, count: 4096)
        let packet = VisualFrame.request(engine: .milkdrop, size: size, preset: Data([1]), trigger: 0,
                                         milliseconds: 16, samples: samples)
        XCTAssertEqual(packet?.count, 32 + 4096 * 4 + 1)
        XCTAssertNil(VisualFrame.request(engine: .goom, size: size, preset: Data(), trigger: 0, milliseconds: 0, samples: samples))
        let goom = try XCTUnwrap(VisualSize(engine: .goom, aspect: 1.0))
        XCTAssertNil(VisualFrame.request(engine: .goom, size: goom, preset: Data(), trigger: 9, milliseconds: 0, samples: samples))
        var state = VisualGeneration()
        let first = state.value
        state.invalidate()
        XCTAssertFalse(state.accepts(first))
        XCTAssertTrue(state.accepts(state.value))
    }
}
