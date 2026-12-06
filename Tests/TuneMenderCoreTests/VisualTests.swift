import XCTest
import Metal
@testable import TuneMenderCore

final class SpectrumTests: XCTestCase {
    private func sine(_ frequency: Double, amplitude: Float = 0.5, count: Int = 2048, rate: Double = 44_100) -> [Float] {
        (0..<count).map { amplitude * Float(sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    /// The band a frequency falls in, as `bands` cuts them.
    private func band(of frequency: Double, count: Int) -> Int {
        Int(log(frequency / 40) / log(16_000 / 40) * Double(count))
    }

    func testASineLightsItsBand() {
        let bands = Spectrum.bands(sine(440), sampleRate: 44_100, count: 32)
        XCTAssertEqual(bands.count, 32)
        XCTAssertEqual(bands.indices.max { bands[$0] < bands[$1] }, band(of: 440, count: 32))
        XCTAssertTrue(bands.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    func testAmplitudeOfASineIsRead() {
        let magnitudes = Spectrum(size: 2048).magnitudes(sine(1000, amplitude: 0.5))
        XCTAssertEqual(magnitudes.max() ?? 0, 0.5, accuracy: 0.08)
    }

    func testSilenceIsFlat() {
        XCTAssertEqual(Spectrum.bands([Float](repeating: 0, count: 2048), sampleRate: 44_100, count: 24), [Float](repeating: 0, count: 24))
        XCTAssertEqual(Spectrum.bands([], sampleRate: 44_100, count: 4), [0, 0, 0, 0])
    }

    func testTwoSinesGiveTwoBumps() {
        let both = zip(sine(200), sine(5000)).map { $0 + $1 }
        let bands = Spectrum.bands(both, sampleRate: 44_100, count: 32)
        let low = band(of: 200, count: 32), high = band(of: 5000, count: 32)
        let between = bands[(low + 3)..<(high - 3)].max() ?? 0
        XCTAssertGreaterThan(bands[low], between + 0.2)
        XCTAssertGreaterThan(bands[high], between + 0.2)
    }

    func testSmootherRisesAtOnceAndFallsBySteps() {
        var smoother = Spectrum.Smoother(count: 2)
        smoother.update([1, 0.2], elapsed: 0.016)
        XCTAssertEqual(smoother.values, [1, 0.2])
        smoother.update([0, 0], elapsed: 0.1)
        XCTAssertEqual(smoother.values[0], 0.84, accuracy: 0.001)
        XCTAssertEqual(smoother.peaks[0], 1, "the peak holds first")
        for _ in 0..<40 { smoother.update([0, 0], elapsed: 0.1) }
        XCTAssertEqual(smoother.values, [0, 0])
        XCTAssertEqual(smoother.peaks, [0, 0])
    }

    func testBeatFiresOnAnAttackOnly() {
        var beat = Spectrum.Beat()
        for _ in 0..<60 { beat.update(bass: 0.2, elapsed: 1.0 / 60) }
        XCTAssertLessThan(beat.pulse, 0.05, "a steady level is no beat")
        beat.update(bass: 0.8, elapsed: 1.0 / 60)
        XCTAssertEqual(beat.pulse, 1)
        for _ in 0..<60 { beat.update(bass: 0.8, elapsed: 1.0 / 60) }
        XCTAssertLessThan(beat.pulse, 0.05)
    }
}

final class WaveformTests: XCTestCase {
    func testPeaksBySlice() {
        let samples: [Float] = [0, 0.5, -0.25, 0.1, -1.5, 0, 0, 0]
        XCTAssertEqual(Waveform.peaks(samples, buckets: 4), [0.5, 0.25, 1, 0])
        XCTAssertEqual(Waveform.peaks([Float](repeating: 0, count: 100), buckets: 10), [Float](repeating: 0, count: 10))
    }

    func testLoudnessOfEachSlice() {
        var gatherer = Waveform.Gatherer(frames: 8, buckets: 2)
        gatherer.add([1, -1, 1, -1, 0.5, 0, 0, 0])
        XCTAssertEqual(gatherer.loudness[0], 1, accuracy: 0.0001)
        XCTAssertEqual(gatherer.loudness[1], 0.25, accuracy: 0.0001)
        XCTAssertEqual(gatherer.peaks, [1, 0.5])
    }

    func testShorterThanTheSlices() {
        XCTAssertEqual(Waveform.peaks([0.2, -0.4], buckets: 10), [0.2, 0.4])
        XCTAssertEqual(Waveform.peaks([], buckets: 10), [])
        XCTAssertEqual(Waveform.peaks([1], buckets: 0), [])
    }

    func testGatheredBlockAfterBlock() {
        let samples = (0..<1000).map { Float($0 % 7) / 10 }
        var gatherer = Waveform.Gatherer(frames: 1000, buckets: 13)
        for start in stride(from: 0, to: 1000, by: 64) { gatherer.add(Array(samples[start..<min(1000, start + 64)])) }
        XCTAssertEqual(gatherer.peaks, Waveform.peaks(samples, buckets: 13))
    }
}

final class SceneFileTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let shipped = root.appendingPathComponent("Visualizations")
    private let scratch = Scratch()
    private let here = URL(fileURLWithPath: "/tmp/one.tmviz")

    private let body = "float4 scene(Scene s, float2 uv) { return float4(uv, 0.0, 1.0); }\n"

    func testHeaderIsRead() throws {
        let scene = try SceneFile.parse("// tmviz 1\n// name: Mine\n// author: Me\n// about: A test.\n// feedback: true\n\n" + body, url: here, builtIn: false)
        XCTAssertEqual(scene.id, "one")
        XCTAssertEqual(scene.name, "Mine")
        XCTAssertEqual(scene.author, "Me")
        XCTAssertEqual(scene.summary, "A test.")
        XCTAssertTrue(scene.feedback)
        XCTAssertFalse(scene.builtIn)
        let plain = try SceneFile.parse("// tmviz 1\n// name: Plain\n" + body, url: here, builtIn: true)
        XCTAssertFalse(plain.feedback)
        XCTAssertEqual(plain.author, "")
    }

    func testBadHeadersAreRefusedWithAMessage() {
        func message(_ text: String) -> String? {
            do { _ = try SceneFile.parse(text, url: here, builtIn: false); return nil }
            catch { return (error as? SceneFile.Failure)?.message }
        }
        XCTAssertEqual(message("// name: Mine\n" + body), L("The first line must be “// tmviz %@”.", "1"))
        XCTAssertEqual(message(body), L("The first line must be “// tmviz %@”.", "1"))
        XCTAssertEqual(message("// tmviz 9\n// name: Mine\n" + body), L("Format “tmviz %1$@” is not known to this version of TuneMender, which reads “tmviz %2$@”.", "9", "1"))
        XCTAssertEqual(message("// tmviz 1\n" + body), L("The line “// name: …” is missing from the header."))
        XCTAssertEqual(message("// tmviz 1\n// name: Mine\nfloat4 other() { return float4(0.0); }"), L("The function “float4 scene(Scene s, float2 uv)” is missing."))
    }

    func testAddedReplacesShippedAndBrokenFilesAreSetAside() throws {
        let shipped = scratch.folder("shipped"), added = scratch.folder("added")
        try ("// tmviz 1\n// name: Bars\n" + body).write(to: shipped.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        try ("// tmviz 1\n// name: Stars\n" + body).write(to: shipped.appendingPathComponent("stars.tmviz"), atomically: true, encoding: .utf8)
        try ("// tmviz 1\n// name: My bars\n" + body).write(to: added.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        try "nothing".write(to: added.appendingPathComponent("broken.tmviz"), atomically: true, encoding: .utf8)
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: added.appendingPathComponent("binary.tmviz"))
        try "not a scene".write(to: added.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        let result = SceneFile.load(shipped: shipped, added: added)
        XCTAssertEqual(result.scenes.map(\.name), ["My bars", "Stars"])
        XCTAssertEqual(result.scenes.map(\.builtIn), [false, true])
        XCTAssertEqual(Set(result.failures.map(\.url.lastPathComponent)), ["broken.tmviz", "binary.tmviz"])
        XCTAssertEqual(SceneFile.load(shipped: nil, added: scratch.folder("empty")).scenes, [])
    }

    func testABrokenReplacementLeavesTheShippedScene() throws {
        let shipped = scratch.folder("shipped2"), added = scratch.folder("added2")
        try ("// tmviz 1\n// name: Bars\n" + body).write(to: shipped.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        try "broken".write(to: added.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        let result = SceneFile.load(shipped: shipped, added: added)
        XCTAssertEqual(result.scenes.map(\.name), ["Bars"])
        XCTAssertEqual(result.failures.count, 1)
    }

    /// Compiles a scene the way the app does; nil when it compiles, else the compiler's words.
    static func compile(_ scene: SceneFile, on device: MTLDevice) -> String? {
        do {
            let library = try device.makeLibrary(source: scene.metalSource, options: nil)
            guard library.makeFunction(name: "tm_fragment") != nil, library.makeFunction(name: "tm_vertex") != nil else { return "no entry point" }
            return nil
        } catch { return String(describing: error) }
    }

    func testTheShippedScenesCompile() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
        let result = SceneFile.load(shipped: SceneFileTests.shipped, added: nil)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.scenes.count, 17)
        for scene in result.scenes {
            XCTAssertNil(SceneFileTests.compile(scene, on: device), scene.id)
        }
    }

    func testErrorsCarryTheLinesOfTheScene() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
        let text = "// tmviz 1\n// name: Wrong\n\nfloat4 scene(Scene s, float2 uv) {\n    return nothing;\n}\n"
        let scene = try SceneFile.parse(text, url: here, builtIn: false)
        let message = try XCTUnwrap(SceneFileTests.compile(scene, on: device))
        XCTAssertTrue(message.contains(":5:"), message)
    }
}

/// The guide to writing scenes cannot lie: its examples compile, and it lists what the format offers.
final class SceneDocTests: XCTestCase {
    private static let docs = SceneFileTests.root.appendingPathComponent("docs")
    private static let guides = ["visualizations.md", "visualizations.fr.md"]

    private func text(_ name: String) throws -> String {
        try String(contentsOf: SceneDocTests.docs.appendingPathComponent(name), encoding: .utf8)
    }

    /// The blocks fenced as ```tmviz: each is a whole scene.
    private func scenes(in text: String) -> [String] {
        var blocks: [String] = []
        var current: [String]?
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if let lines = current { blocks.append(lines.joined(separator: "\n") + "\n"); current = nil }
                else if line.trimmingCharacters(in: .whitespaces) == "```tmviz" { current = [] }
            } else { current?.append(line) }
        }
        return blocks
    }

    func testEveryExampleOfTheGuidesCompiles() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
        for guide in SceneDocTests.guides {
            let blocks = scenes(in: try text(guide))
            XCTAssertGreaterThanOrEqual(blocks.count, 10, guide)
            for (index, block) in blocks.enumerated() {
                let url = URL(fileURLWithPath: "/tmp/\(guide)-\(index).tmviz")
                let scene = try SceneFile.parse(block, url: url, builtIn: false)
                XCTAssertNil(SceneFileTests.compile(scene, on: device), "\(guide), example \(index + 1): \(scene.name)")
                XCTAssertEqual(scene.feedback, block.contains("previous("), "\(guide), example \(index + 1): feedback and previous go together")
            }
        }
    }

    func testTheGuidesShowTheSameCode() throws {
        func code(_ guide: String) throws -> [String] {
            // Comments are translated; the code is not.
            scenes(in: try text(guide)).map { block in
                block.components(separatedBy: "\n").map { line -> String in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("// tmviz") || trimmed.hasPrefix("// feedback") { return trimmed }
                    if let comment = line.range(of: "//") { return String(line[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces) }
                    return trimmed
                }.filter { !$0.isEmpty }.joined(separator: "\n")
            }
        }
        XCTAssertEqual(try code("visualizations.fr.md"), try code("visualizations.md"))
    }

    func testTheGuidesListWhatTheFormatOffersAndNothingElse() throws {
        for guide in SceneDocTests.guides {
            let guideText = try text(guide)
            for entry in SceneFile.contract {
                let shown = entry.hasPrefix("s.") ? "`\(entry)`" : "`\(entry)("
                XCTAssertTrue(guideText.contains(shown), "\(guide) does not document \(entry)")
            }
            let fields = Set(SceneFile.contract.filter { $0.hasPrefix("s.") })
            let regex = try NSRegularExpression(pattern: #"\bs\.[a-z]+\b"#)
            let whole = NSRange(guideText.startIndex..., in: guideText)
            for match in regex.matches(in: guideText, range: whole) {
                let found = String(guideText[Range(match.range, in: guideText)!])
                XCTAssertTrue(fields.contains(found), "\(guide) speaks of \(found), which does not exist")
            }
        }
    }

    func testTheContractIsWhatThePreludeDeclares() {
        for entry in SceneFile.contract {
            if entry.hasPrefix("s.") {
                XCTAssertTrue(SceneFile.prelude.contains(" \(entry.dropFirst(2));"), entry)
            } else {
                XCTAssertTrue(SceneFile.prelude.contains(" \(entry)("), entry)
            }
        }
        // And nothing a scene may use is left out of the contract.
        let declared = SceneFile.prelude.components(separatedBy: "\n")
            .filter { $0.hasPrefix("static ") }
            .compactMap { $0.components(separatedBy: "(").first?.components(separatedBy: " ").last }
            .filter { !$0.hasPrefix("tm_") }
        XCTAssertEqual(Set(declared), Set(SceneFile.contract.filter { !$0.hasPrefix("s.") }))
    }

    func testTheExamplesToReadCompile() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
        let result = SceneFile.load(shipped: SceneDocTests.docs.appendingPathComponent("examples"), added: nil)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(Set(result.scenes.map(\.id)), ["hello", "bars", "feedback"])
        XCTAssertEqual(result.scenes.count, 3)
        for scene in result.scenes { XCTAssertNil(SceneFileTests.compile(scene, on: device), scene.id) }
    }
}
