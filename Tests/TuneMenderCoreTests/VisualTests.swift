import XCTest
import Metal
import MetalKit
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

    func testEachChannelHasItsLevelAndItsCrest() {
        let tone = (0..<2048).map { Float(sin(Double($0) * 0.1)) * 0.2 }, quiet = [Float](repeating: 0, count: 2048)
        XCTAssertEqual(Spectrum.loudness([]), 0)
        XCTAssertEqual(Spectrum.loudness(tone), 0.2 / Float(2).squareRoot() * 3.2, accuracy: 0.01)
        var channels = Spectrum.Channels()
        // Sound on the left only: the right stays at rest.
        for _ in 0..<60 { channels.update(left: tone, right: quiet, elapsed: 1.0 / 60) }
        XCTAssertEqual(channels.left, Spectrum.loudness(tone), accuracy: 0.01)
        XCTAssertEqual(channels.right, 0)
        XCTAssertEqual(channels.peakLeft, Spectrum.loudness(tone), accuracy: 0.001)
        XCTAssertEqual(channels.peakRight, 0)
        // The sound stops: the level falls fast, the crest at its own pace and never faster.
        let crest = channels.peakLeft
        channels.update(left: [], right: [], elapsed: 0.3)
        XCTAssertEqual(channels.peakLeft, crest - 0.3 / Spectrum.Channels.release, accuracy: 0.001)
        XCTAssertLessThan(channels.left, crest * 0.1)
        for _ in 0..<120 { channels.update(left: [], right: [], elapsed: 1.0 / 60) }
        XCTAssertEqual(channels.peakLeft, 0)
        // The same sound on both sides gives the same on both sides; a crest rises at once.
        channels.update(left: tone, right: tone, elapsed: 1.0 / 60)
        XCTAssertEqual(channels.left, channels.right)
        XCTAssertEqual(channels.peakRight, Spectrum.loudness(tone), accuracy: 0.001)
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

    func testMatchingSceneMetadata() throws {
        let scene = try SceneFile.parse("""
        // tmviz 1
        // name: Étoiles
        // author: Zoé
        // about: Northern sky
        // version: 3.2
        // date: 2026-03-15
        // license: MIT

        \(body)
        """, url: here, supplied: false)
        let other = try SceneFile.parse("// tmviz 1\n// name: Northern lights\n" + body,
                                        url: here.deletingLastPathComponent().appendingPathComponent("two.tmviz"), supplied: true)
        let list = [other, scene]
        XCTAssertEqual(SceneFile.matching("", in: list), list)
        XCTAssertEqual(SceneFile.matching("  \t ", in: list), list)
        XCTAssertEqual(SceneFile.matching("nórthern", in: list), list)
        XCTAssertEqual(SceneFile.matching("ETOiLes zoe SKY one 3.2 2026 mit", in: list), [scene])
        XCTAssertTrue(SceneFile.matching("northern sun", in: list).isEmpty)
    }

    func testHeaderIsRead() throws {
        let scene = try SceneFile.parse("// tmviz 1\n// name: Mine\n// author: Me\n// about: A test.\n// feedback: true\n\n" + body, url: here, supplied: false)
        XCTAssertEqual(scene.id, "one")
        XCTAssertEqual(scene.name, "Mine")
        XCTAssertEqual(scene.author, "Me")
        XCTAssertEqual(scene.summary, "A test.")
        XCTAssertTrue(scene.feedback)
        XCTAssertFalse(scene.supplied)
        let plain = try SceneFile.parse("// tmviz 1\n// name: Plain\n" + body, url: here, supplied: true)
        XCTAssertFalse(plain.feedback)
        XCTAssertEqual(plain.author, "")
    }

    func testBadHeadersAreRefusedWithAMessage() {
        func message(_ text: String) -> String? {
            do { _ = try SceneFile.parse(text, url: here, supplied: false); return nil }
            catch { return (error as? SceneFile.Failure)?.message }
        }
        XCTAssertEqual(message("// name: Mine\n" + body), L("The first line must be “// tmviz %@”.", "1"))
        XCTAssertEqual(message(body), L("The first line must be “// tmviz %@”.", "1"))
        XCTAssertEqual(message("// tmviz 9\n// name: Mine\n" + body), L("Format “tmviz %1$@” is not known to this version of TuneMender, which reads “tmviz %2$@”.", "9", "1"))
        XCTAssertEqual(message("// tmviz 1\n" + body), L("The line “// name: …” is missing from the header."))
        XCTAssertEqual(message("// tmviz 1\n// name: Mine\nfloat4 other() { return float4(0.0); }"), L("The function “float4 scene(Scene s, float2 uv)” is missing."))
    }

    func testOneFolderIsReadAndBrokenFilesAreSetAside() throws {
        let folder = scratch.folder("scenes")
        try ("// tmviz 1\n// name: Bars\n" + body).write(to: folder.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        try ("// tmviz 1\n// name: Stars\n" + body).write(to: folder.appendingPathComponent("stars.tmviz"), atomically: true, encoding: .utf8)
        try "nothing".write(to: folder.appendingPathComponent("broken.tmviz"), atomically: true, encoding: .utf8)
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: folder.appendingPathComponent("binary.tmviz"))
        try "not a scene".write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        let result = SceneFile.load(in: folder)
        XCTAssertEqual(result.scenes.map(\.name), ["Bars", "Stars"])
        XCTAssertEqual(result.scenes.map(\.supplied), [false, false])
        XCTAssertEqual(Set(result.failures.map(\.url.lastPathComponent)), ["broken.tmviz", "binary.tmviz"])
        XCTAssertEqual(SceneFile.load(in: scratch.folder("empty")).scenes, [])
    }

    /// Supplied means: the name is in the ledger and the content still holds its hash.
    func testSuppliedIsTheNameInTheLedgerAndAnUntouchedContent() throws {
        let folder = scratch.folder("supplied"), ledger = scratch.url.appendingPathComponent("ledger.json")
        let bars = "// tmviz 1\n// name: Bars\n" + body
        let stars = "// tmviz 1\n// name: Stars\n" + body
        try bars.write(to: folder.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        try stars.write(to: folder.appendingPathComponent("stars.tmviz"), atomically: true, encoding: .utf8)
        let hashes = ["bars.tmviz": SuppliedFiles.hash(of: Data(bars.utf8))]
        try JSONEncoder().encode(hashes).write(to: ledger)

        let result = SceneFile.load(in: folder, ledger: ledger)
        XCTAssertEqual(result.scenes.map(\.id), ["bars", "stars"])
        XCTAssertEqual(result.scenes.first { $0.id == "bars" }?.supplied, true)
        XCTAssertEqual(result.scenes.first { $0.id == "stars" }?.supplied, false)

        // A supplied file the user changed shows as added.
        try (bars + "\n// changed\n").write(to: folder.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        let changed = SceneFile.load(in: folder, ledger: ledger)
        XCTAssertEqual(changed.scenes.first { $0.id == "bars" }?.supplied, false)
        XCTAssertEqual(changed.scenes.first { $0.id == "stars" }?.supplied, false)
    }

    /// The safety net: a folder without a readable bars still draws the bundled one.
    func testTheBundledBarsIsReadWhenTheFolderHasNone() throws {
        let folder = scratch.folder("empty scenes"), bundled = scratch.folder("bundled")
        let bars = "// tmviz 1\n// name: Bars from the bundle\n" + body
        try bars.write(to: bundled.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        let fallback = bundled.appendingPathComponent("bars.tmviz")

        let found = SceneFile.load(in: folder, fallback: fallback)
        XCTAssertEqual(found.scenes.map(\.id), ["bars"])
        XCTAssertEqual(found.scenes.first?.name, "Bars from the bundle")

        // A readable bars in the folder wins; the bundle is not read.
        try ("// tmviz 1\n// name: Mine\n" + body).write(to: folder.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        let mine = SceneFile.load(in: folder, fallback: fallback)
        XCTAssertEqual(mine.scenes.map(\.name), ["Mine"])

        // A broken one is set aside, and the bundle still plays.
        try "broken".write(to: folder.appendingPathComponent("bars.tmviz"), atomically: true, encoding: .utf8)
        let broken = SceneFile.load(in: folder, fallback: fallback)
        XCTAssertEqual(broken.scenes.map(\.name), ["Bars from the bundle"])
        XCTAssertEqual(broken.failures.map(\.url.lastPathComponent), ["bars.tmviz"])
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
        let result = SceneFile.load(in: SceneFileTests.shipped)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.scenes.count, 141)
        for scene in result.scenes {
            XCTAssertNil(SceneFileTests.compile(scene, on: device), scene.id)
        }
    }

    func testErrorsCarryTheLinesOfTheScene() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
        let text = "// tmviz 1\n// name: Wrong\n\nfloat4 scene(Scene s, float2 uv) {\n    return nothing;\n}\n"
        let scene = try SceneFile.parse(text, url: here, supplied: false)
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
                let scene = try SceneFile.parse(block, url: url, supplied: false)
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
        let result = SceneFile.load(in: SceneDocTests.docs.appendingPathComponent("examples"))
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(Set(result.scenes.map(\.id)), ["hello", "bars", "feedback", "picture"])
        XCTAssertEqual(result.scenes.count, 4)
        XCTAssertEqual(result.scenes.first { $0.id == "picture" }?.images.map(\.name), ["ball"])
        for scene in result.scenes { XCTAssertNil(SceneFileTests.compile(scene, on: device), scene.id) }
    }
}

/// Each supplied scene is drawn for a few seconds on made-up music, without a window: it must show
/// something, and nothing that is not a number. With TUNEMENDER_RENDER=<folder>, the last picture
/// of each scene is written there, to look at them. With TUNEMENDER_TIMES=<file>, the time the
/// graphics card takes for one picture of each scene is written there, slowest first: with
/// TUNEMENDER_RENDER_WIDTH=6016, that is what a 6K screen asks of it.
final class SceneRenderTests: XCTestCase {
    private struct Uniforms {
        var time: Float = 0, position: Float = 0, duration: Float = 200, playing: Float = 1
        var level: Float = 0, bass: Float = 0, mid: Float = 0, treble: Float = 0
        var beat: Float = 0, flow: Float = 0, head: Float = 0, coverThere: Float = 0
        var delta: Float = 1.0 / 60, left: Float = 0, right: Float = 0, peakLeft: Float = 0, peakRight: Float = 0
        var resolution: SIMD2<Float> = .zero
    }

    func testEverySuppliedSceneDrawsSomething() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("no Metal device") }
        // TUNEMENDER_RENDER_WIDTH=<points> draws larger pictures, to look at a scene closely.
        let width = ProcessInfo.processInfo.environment["TUNEMENDER_RENDER_WIDTH"].flatMap { Int($0) } ?? 640
        let timesFile = ProcessInfo.processInfo.environment["TUNEMENDER_TIMES"]
        // When timing, the shape of a screen, and fewer pictures: each is waited for.
        let height = timesFile == nil ? width * 5 / 8 : width * 9 / 16, bands = 64, waveLength = 1024, rows = 128
        let frames = timesFile == nil ? 300 : 40
        var times: [(String, Double)] = []
        func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, target: Bool = false) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = target ? [.renderTarget, .shaderRead] : [.shaderRead]
            d.storageMode = .shared
            return device.makeTexture(descriptor: d)!
        }
        let spectrum = texture(.r32Float, bands, 2), wave = texture(.rg32Float, waveLength, 1)
        let history = texture(.r32Float, bands, rows), cover = texture(.rgba8Unorm, 2, 2), words = texture(.r8Unorm, 2, 2)
        let look = MTLSamplerDescriptor()
        look.minFilter = .linear; look.magFilter = .linear
        let sampler = device.makeSamplerState(descriptor: look)!
        let folder = ProcessInfo.processInfo.environment["TUNEMENDER_RENDER"].map { URL(fileURLWithPath: $0) }
        let blank = texture(.rgba8Unorm, 1, 1)

        let shipped = SceneFile.load(in: SceneFileTests.root.appendingPathComponent("Visualizations")).scenes
        for scene in shipped {
            var spent: [Double] = []
            let library = try device.makeLibrary(source: scene.metalSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "tm_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "tm_fragment")
            descriptor.colorAttachments[0].pixelFormat = .rgba16Float
            let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            let targets = [texture(.rgba16Float, width, height, target: true), texture(.rgba16Float, width, height, target: true)]
            var uniforms = Uniforms()
            uniforms.resolution = SIMD2(Float(width), Float(height))
            let carried = try scene.images.map { try XCTUnwrap($0.texture(on: device, with: queue)) }

            for frame in 0..<frames {
                let t = Float(frame) / 60 + (timesFile == nil ? 0 : 20)
                // Made-up music: a beat twice a second, bands that swell in turn, two notes as the signal.
                let beat = max(0, 1 - (t * 2).truncatingRemainder(dividingBy: 1) * 4)
                var values = [Float](repeating: 0, count: bands * 2)
                for band in 0..<bands {
                    let x = Float(band) / Float(bands - 1)
                    let v = max(0, min(1, 0.55 * (1 - x) + 0.3 * sin(t * 3 + x * 9) + 0.25 * beat * (1 - x)))
                    values[band] = v
                    values[bands + band] = min(1, v + 0.08)
                }
                spectrum.replace(region: MTLRegionMake2D(0, 0, bands, 2), mipmapLevel: 0, withBytes: values, bytesPerRow: bands * 4)
                history.replace(region: MTLRegionMake2D(0, frame / 2 % rows, bands, 1), mipmapLevel: 0, withBytes: values, bytesPerRow: bands * 4)
                var signal = [Float](repeating: 0, count: waveLength * 2)
                for i in 0..<waveLength {
                    let x = Float(i) / Float(waveLength)
                    signal[i * 2] = 0.5 * sin(x * 40 + t * 7) + 0.2 * sin(x * 190 + t * 3)
                    signal[i * 2 + 1] = 0.5 * sin(x * 44 + t * 6) + 0.2 * sin(x * 170 - t * 4)
                }
                wave.replace(region: MTLRegionMake2D(0, 0, waveLength, 1), mipmapLevel: 0, withBytes: signal, bytesPerRow: waveLength * 8)
                uniforms.time = t; uniforms.position = t
                uniforms.level = 0.5 + 0.3 * sin(t * 2); uniforms.bass = 0.4 + 0.5 * beat
                uniforms.mid = 0.4 + 0.2 * sin(t * 3); uniforms.treble = 0.3 + 0.2 * cos(t * 5)
                uniforms.beat = beat; uniforms.flow += uniforms.level / 60
                uniforms.left = uniforms.level * 0.9; uniforms.right = uniforms.level * 0.7
                uniforms.peakLeft = min(1, uniforms.left + 0.1); uniforms.peakRight = min(1, uniforms.right + 0.1)
                uniforms.head = Float(frame / 2 % rows)

                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = targets[frame % 2]
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .store
                let buffer = queue.makeCommandBuffer()!, encoder = buffer.makeRenderCommandEncoder(descriptor: pass)!
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
                encoder.setFragmentTextures([spectrum, wave, history, cover, targets[(frame + 1) % 2], words], range: 0..<6)
                for number in 0..<SceneFile.mostImages { encoder.setFragmentTexture(number < carried.count ? carried[number] : blank, index: 6 + number) }
                encoder.setFragmentSamplerState(sampler, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
                buffer.commit()
                if frame == frames - 1 || timesFile != nil { buffer.waitUntilCompleted() }
                if timesFile != nil, frame >= 8 { spent.append(buffer.gpuEndTime - buffer.gpuStartTime) }
            }
            // Timing is all that is asked: the picture is not read back, which would take longer than drawing it.
            if !spent.isEmpty { times.append((scene.id, spent.sorted()[spent.count / 2])); continue }

            var halves = [Float16](repeating: 0, count: width * height * 4)
            targets[(frames - 1) % 2].getBytes(&halves, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            var brightest: Float = 0, lit = 0, sound = true
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            for pixel in 0..<(width * height) {
                var most: Float = 0
                for channel in 0..<3 {
                    let value = Float(halves[pixel * 4 + channel])
                    if !value.isFinite { sound = false }
                    most = max(most, value)
                    bytes[pixel * 4 + channel] = UInt8(max(0, min(1, value.isFinite ? value : 0)) * 255)
                }
                brightest = max(brightest, most)
                if most > 0.08 { lit += 1 }
            }
            XCTAssertTrue(sound, "\(scene.id) draws something that is not a number")
            XCTAssertGreaterThan(brightest, 0.3, "\(scene.id) stays dark")
            XCTAssertGreaterThan(lit, width * height / 400, "\(scene.id) lights almost nothing")

            if let folder {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let provider = CGDataProvider(data: Data(bytes) as CFData)!
                let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
                let destination = CGImageDestinationCreateWithURL(folder.appendingPathComponent("\(scene.id).png") as CFURL, "public.png" as CFString, 1, nil)!
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
        }
        if let timesFile {
            let lines = times.sorted { $0.1 > $1.1 }.map { String(format: "%7.1f ms  %@", $0.1 * 1000, $0.0) }
            try lines.joined(separator: "\n").write(toFile: timesFile, atomically: true, encoding: .utf8)
        }
    }

    /// A PNG of the points given, row by row from the top, each as red, green, blue, opacity.
    static func png(_ points: [[UInt8]], width: Int) -> Data {
        let height = points.count / width
        let provider = CGDataProvider(data: Data(points.flatMap { $0 }) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return out as Data
    }

    /// One picture of a scene, on as many points as asked: red, green, blue, opacity of each, row by row from the top.
    private func drawn(_ scene: SceneFile, width: Int, height: Int) throws -> [[Float]] {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("no Metal device") }
        func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, target: Bool = false) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = target ? [.renderTarget, .shaderRead] : [.shaderRead]
            d.storageMode = .shared
            return device.makeTexture(descriptor: d)!
        }
        let library = try device.makeLibrary(source: scene.metalSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "tm_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "tm_fragment")
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let target = texture(.rgba16Float, width, height, target: true), blank = texture(.rgba8Unorm, 1, 1)
        let carried = try scene.images.map { try XCTUnwrap($0.texture(on: device, with: queue)) }
        var uniforms = Uniforms()
        uniforms.resolution = SIMD2(Float(width), Float(height))
        uniforms.left = 0.25; uniforms.right = 0.5; uniforms.peakLeft = 0.75; uniforms.peakRight = 1
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let buffer = queue.makeCommandBuffer()!, encoder = buffer.makeRenderCommandEncoder(descriptor: pass)!
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTextures([texture(.r32Float, 64, 2), texture(.rg32Float, 1024, 1), texture(.r32Float, 64, 128), blank, blank, texture(.r8Unorm, 2, 2)], range: 0..<6)
        for number in 0..<SceneFile.mostImages { encoder.setFragmentTexture(number < carried.count ? carried[number] : blank, index: 6 + number) }
        encoder.setFragmentSamplerState(device.makeSamplerState(descriptor: MTLSamplerDescriptor())!, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        var halves = [Float16](repeating: 0, count: width * height * 4)
        target.getBytes(&halves, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return (0..<(width * height)).map { point in (0..<4).map { Float(halves[point * 4 + $0]) } }
    }

    func testASceneReadsThePicturesItCarries() throws {
        // Four points: red and green above, blue and nothing below; then a second picture, twice as wide as tall.
        let first = SceneRenderTests.png([[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [0, 0, 0, 0]], width: 2)
        let second = SceneRenderTests.png(Array(repeating: [255, 255, 255, 255], count: 8), width: 4)
        let header = "// tmviz 1\n// name: Carried\n"
        func scene(_ body: String) throws -> SceneFile {
            let text = SceneFile.attaching(second, named: "wide", to: SceneFile.attaching(first, named: "four", to: header + body))
            return try SceneFile.parse(text, url: URL(fileURLWithPath: "/x/carried.tmviz"), supplied: false)
        }
        // The picture comes out as it went in: its top at the top, its left on the left, its hole a hole.
        let seen = try drawn(try scene("float4 scene(Scene s, float2 uv) { return image(s, 0, uv); }\n"), width: 2, height: 2)
        let wanted: [[Float]] = [[1, 0, 0, 1], [0, 1, 0, 1], [0, 0, 1, 1], [0, 0, 0, 0]]
        for (point, colour) in wanted.enumerated() {
            for channel in 0..<4 { XCTAssertEqual(seen[point][channel], colour[channel], accuracy: 0.02, "point \(point), channel \(channel)") }
        }
        // Their shapes are known; a picture that is not there is square and empty, and so is one asked beyond the last.
        let facts = try drawn(try scene("float4 scene(Scene s, float2 uv) { return float4(imageAspect(s, 0), imageAspect(s, 1), imageAspect(s, 2) + image(s, 2, uv).a + image(s, 7, uv).a, imageAspect(s, 7)); }\n"), width: 2, height: 2)
        XCTAssertEqual(facts[0], [1, 2, 1, 1])
        // By name as by number; and a soft edge is the same whichever of its two ends is given first.
        let named = try drawn(try scene("float4 scene(Scene s, float2 uv) { return float4(imageAspect(s, IMG_wide), smoothstep(0.75, 0.25, 0.375), smoothstep(0.25, 0.75, 0.375), smoothstep(0.5, 0.5, 0.6)); }\n"), width: 1, height: 1)[0]
        XCTAssertEqual(named[0], 2)
        XCTAssertEqual(named[1], 0.84375, accuracy: 0.001)
        XCTAssertEqual(named[2], 0.15625, accuracy: 0.001)
        XCTAssertEqual(named[3], 1)
        // Between a point of a picture and a hole beside it, the colour of the picture, fainter: no dark line
        // around what is cut out. And a point half there keeps its full colour.
        let edge = SceneRenderTests.png([[255, 0, 0, 255], [0, 0, 0, 0]], width: 2), faint = SceneRenderTests.png([[128, 0, 0, 128]], width: 1)
        let cut = SceneFile.attaching(faint, named: "faint", to: SceneFile.attaching(edge, named: "edge", to: header + "float4 scene(Scene s, float2 uv) { return uv.x < 0.5 ? image(s, 0, float2(0.5, 0.5)) : image(s, 1, float2(0.5, 0.5)); }\n"))
        let border = try drawn(try SceneFile.parse(cut, url: URL(fileURLWithPath: "/x/cut.tmviz"), supplied: false), width: 2, height: 1)
        for (point, wanted) in [[1, 0, 0, 0.5], [1, 0, 0, 0.5]].enumerated() {
            for channel in 0..<4 { XCTAssertEqual(border[point][channel], Float(wanted[channel]), accuracy: 0.02, "point \(point), channel \(channel)") }
        }
        // The time between two pictures and the level of each channel reach the scene.
        let heard = try drawn(try scene("float4 scene(Scene s, float2 uv) { return float4(s.left, s.right, s.peakLeft, s.peakRight * s.delta * 60.0); }\n"), width: 1, height: 1)[0]
        for (channel, wanted) in [Float(0.25), 0.5, 0.75, 1].enumerated() { XCTAssertEqual(heard[channel], wanted, accuracy: 0.001) }
        let vectors = try drawn(try scene("float4 scene(Scene s, float2 uv) { float3 v = smoothstep(float3(0.75, 0.25, 0.5), float3(0.25, 0.75, 0.5), float3(0.375, 0.375, 0.4)); float2 w = smoothstep(0.75, 0.25, float2(0.375, 0.9)); return float4(v.x, v.y, v.z, w.x + w.y); }\n"), width: 1, height: 1)[0]
        XCTAssertEqual(vectors[0], 0.84375, accuracy: 0.001)
        XCTAssertEqual(vectors[1], 0.15625, accuracy: 0.001)
        XCTAssertEqual(vectors[2], 0)
        XCTAssertEqual(vectors[3], 0.84375, accuracy: 0.001)
        // The recipe of the guide to show a whole picture: the wide one, in a square, leaves a band above and below.
        let whole = try drawn(try scene("float4 scene(Scene s, float2 uv) { float a = imageAspect(s, IMG_wide); float h = min(1.0, s.aspect / a); return image(s, IMG_wide, centered(s, uv) / (2.0 * h * float2(a, 1.0)) + 0.5); }\n"), width: 4, height: 4)
        XCTAssertEqual(whole.map { $0[3] }, [0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0])
        let half = SceneRenderTests.png([[128, 128, 128, 128]], width: 1)
        let veil = try SceneFile.parse(SceneFile.attaching(half, named: "veil", to: header + "float4 scene(Scene s, float2 uv) { return image(s, 0, uv); }\n"), url: URL(fileURLWithPath: "/x/v.tmviz"), supplied: false)
        // Colour and opacity come apart: a white veil half there is white, and half opaque.
        let through = try drawn(veil, width: 1, height: 1)[0]
        XCTAssertEqual(through[0], 1, accuracy: 0.02)
        XCTAssertEqual(through[3], 0.5, accuracy: 0.02)
    }
}

final class ScenePanelTests: XCTestCase {
    private let main = ScenePanel.Screen(id: "main", frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visible: CGRect(x: 0, y: 60, width: 1728, height: 1020))
    private let second = ScenePanel.Screen(id: "second", frame: CGRect(x: 1728, y: 0, width: 1920, height: 1080), visible: CGRect(x: 1728, y: 0, width: 1920, height: 1080))

    func testAPanelIsKeptAndReadBackAsItWas() throws {
        let panel = ScenePanel(frame: CGRect(x: 1900, y: 200, width: 800, height: 450), screen: "second", full: true, mode: .fixed, scene: "pinball", showsTrack: true)
        let read = try JSONDecoder().decode([ScenePanel].self, from: JSONEncoder().encode([panel]))
        XCTAssertEqual(read, [panel])
        XCTAssertEqual(read[0].shownScene, "pinball")
        XCTAssertNil(ScenePanel(frame: .zero, screen: nil, mode: .follow, scene: "pinball").shownScene)
    }

    func testOnItsOwnScreenAPanelStaysAsItWas() {
        let panel = ScenePanel(frame: CGRect(x: 1900, y: 200, width: 800, height: 450), screen: "second", full: true)
        XCTAssertEqual(panel.placed(on: [main, second]), panel)
    }

    func testAPanelWhoseScreenIsGoneComesBackAsAWindowOnTheMainOne() {
        let panel = ScenePanel(frame: CGRect(x: 1900, y: 200, width: 800, height: 450), screen: "second", full: true, mode: .own, scene: "bars")
        let placed = panel.placed(on: [main])
        XCTAssertFalse(placed.full)
        XCTAssertEqual(placed.screen, "main")
        XCTAssertEqual(placed.frame.size, CGSize(width: 800, height: 450))
        XCTAssertTrue(main.visible.contains(placed.frame))
        XCTAssertEqual(placed.mode, .own)
        XCTAssertEqual(placed.scene, "bars")
    }

    func testAWindowLargerThanTheMainScreenIsCutToIt() {
        let panel = ScenePanel(frame: CGRect(x: 4000, y: 0, width: 3000, height: 2000), screen: "gone")
        XCTAssertTrue(main.visible.contains(panel.placed(on: [main]).frame))
    }

    func testAPanelThatChangesByItselfAvoidsWhatTheOthersShow() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            XCTAssertEqual(ScenePanel.pick(among: ["a", "b", "c"], current: "a", elsewhere: ["b"], using: &generator), "c")
        }
        // Nothing free: any other scene than its own.
        XCTAssertEqual(ScenePanel.pick(among: ["a", "b"], current: "a", elsewhere: ["b"], using: &generator), "b")
        XCTAssertNil(ScenePanel.pick(among: ["a"], current: "a", elsewhere: [], using: &generator))
    }
}

final class SceneImportTests: XCTestCase {
    private var folder: URL!
    private let good = "// tmviz 1\n// name: Dropped\n// author: Someone\nfloat4 scene(Scene s, float2 uv) { return float4(uv, 0.0, 1.0); }\n"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("scene-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testASceneDownloadedAgainIsTheSameScene() throws {
        // What a browser adds to the name of a second download is taken off.
        XCTAssertEqual(SceneImport.original("bars (1)"), "bars")
        XCTAssertEqual(SceneImport.original("bars copy"), "bars")
        XCTAssertEqual(SceneImport.original("bars copie 2"), "bars")
        XCTAssertEqual(SceneImport.original("bars 2"), "bars")
        XCTAssertEqual(SceneImport.original("racing1995"), "racing1995")
        XCTAssertEqual(SceneImport.original("(1)"), "(1)")
        let again = SceneImport.gather([try write(good, "dropped (1).tmviz")]).candidates[0]
        XCTAssertEqual(again.stem, "dropped")
        // It takes the place of the file of its name, capitals aside; or of the scene that says the same
        // name by the same author, one added or changed by the user before a supplied one.
        func scene(_ file: String, _ name: String, _ author: String, supplied: Bool = false) throws -> SceneFile {
            try SceneFile.parse("// tmviz 1\n// name: \(name)\n// author: \(author)\nfloat4 scene(Scene s, float2 uv) { return float4(0.0); }\n", url: URL(fileURLWithPath: "/x/\(file).tmviz"), supplied: supplied)
        }
        let supplied = try scene("first", "Dropped", "Someone", supplied: true), mine = try scene("second", "dropped ", "someone")
        let other = try scene("third", "Dropped", "Someone else"), named = try scene("Dropped", "Else", "Else")
        XCTAssertEqual(SceneImport.place(of: again, among: [supplied, mine, other, named])?.id, "Dropped")
        XCTAssertEqual(SceneImport.place(of: again, among: [supplied, mine, other])?.id, "second")
        XCTAssertEqual(SceneImport.place(of: again, among: [supplied, other])?.id, "first")
        XCTAssertNil(SceneImport.place(of: again, among: [other]))
    }

    func testOneDropBringsOnlySoMuch() throws {
        // What is read counts, archive or not: past the bound, the scenes that follow are left out and said so.
        let files = try ["a", "b", "c"].map { try write(good, $0 + ".tmviz") }
        let all = SceneImport.gather(files)
        XCTAssertEqual(all.candidates.map(\.stem), ["a", "b", "c"])
        let some = SceneImport.gather(files, atMost: good.utf8.count * 2)
        XCTAssertEqual(some.candidates.map(\.stem), ["a", "b"])
        XCTAssertEqual(some.failures.map(\.message), [L("Too much at once: this visualization was left out.")])
    }

    private func write(_ text: String, _ name: String, in sub: String = "") throws -> URL {
        let place = sub.isEmpty ? folder! : folder.appendingPathComponent(sub)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let url = place.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testFilesAreTakenUnderAnIdOfTheirOwn() throws {
        let one = try write(good, "My scene!.tmviz")
        let broken = try write("// name: No first line\n", "broken.tmviz")
        let other = try write("music", "song.mp3")
        XCTAssertTrue(SceneImport.reads(one))
        XCTAssertFalse(SceneImport.reads(other))
        let found = SceneImport.gather([one, broken, other])
        XCTAssertEqual(found.candidates.map(\.stem), ["My-scene-"])
        XCTAssertEqual(found.candidates.first?.id, SceneImport.mark + "My-scene-")
        XCTAssertEqual(found.candidates.first?.fileName, "My-scene-.tmviz")
        XCTAssertEqual(found.candidates.first?.scene.name, "Dropped")
        XCTAssertEqual(found.candidates.first?.scene.source, good)
        XCTAssertEqual(found.failures.map(\.url.lastPathComponent), ["broken.tmviz"])
    }

    func testTheHeaderSaysTheEditionOfAScene() throws {
        let here = URL(fileURLWithPath: "/x/mine.tmviz")
        let body = "float4 scene(Scene s, float2 uv) { return float4(0.0); }\n"
        let full = try SceneFile.parse("// tmviz 1\n// name: Mine\n// author: Me\n// version: 1.2\n// date: 2026-12-07\n// url: https://example.org/mine\n// licence: CC BY 4.0\n" + body, url: here, supplied: false)
        XCTAssertEqual([full.version, full.date, full.homepage, full.license], ["1.2", "2026-12-07", "https://example.org/mine", "CC BY 4.0"])
        XCTAssertEqual(full.credit, "Me · v1.2 · 2026-12-07")
        XCTAssertEqual(full.link?.host, "example.org")
        let bare = try SceneFile.parse("// tmviz 1\n// name: Mine\n// version: beta\n// url: file:///etc/passwd\n" + body, url: here, supplied: false)
        XCTAssertEqual(bare.credit, "beta")
        XCTAssertNil(bare.link)
        XCTAssertNil(try SceneFile.parse("// tmviz 1\n// name: Mine\n// url: javascript:alert(1)\n" + body, url: here, supplied: false).link)
        XCTAssertEqual(try SceneFile.parse("// tmviz 1\n// name: Mine\n" + body, url: here, supplied: false).credit, "")
    }

    func testPicturesFollowTheCodeOfAScene() throws {
        let here = URL(fileURLWithPath: "/x/mine.tmviz")
        let code = "// tmviz 1\n// name: Mine\nfloat4 scene(Scene s, float2 uv) { return image(s, 0, uv); }\n"
        let dot = SceneRenderTests.png([[255, 0, 0, 255]], width: 1)
        let wide = SceneRenderTests.png(Array(repeating: [0, 0, 0, 255], count: 6), width: 3)
        // None: the code is the whole text.
        let bare = try SceneFile.parse(code, url: here, supplied: false)
        XCTAssertEqual(bare.code, code)
        XCTAssertEqual(bare.images, [])
        // Two, in their order, with their sizes; the code handed to the compiler stops before them, line for line.
        let two = SceneFile.attaching(wide, named: "wide", to: SceneFile.attaching(dot, named: "dot", to: code))
        let scene = try SceneFile.parse(two, url: here, supplied: false)
        XCTAssertEqual(scene.images.map(\.name), ["dot", "wide"])
        XCTAssertEqual(scene.images.map(\.data), [dot, wide])
        XCTAssertEqual([scene.images[1].width, scene.images[1].height], [3, 2])
        XCTAssertFalse(scene.code.contains("tmviz image"))
        XCTAssertTrue(scene.code.hasPrefix(code.trimmingCharacters(in: .newlines)))
        XCTAssertFalse(scene.metalSource.contains(dot.base64EncodedString().prefix(40)))
        XCTAssertEqual(scene.source, two)
        // A picture of the same name takes the place of the first; one is taken away and the other stays.
        let again = try SceneFile.parse(SceneFile.attaching(wide, named: "dot", to: two), url: here, supplied: false)
        XCTAssertEqual(again.images.map(\.name), ["wide", "dot"])
        XCTAssertEqual(again.images.map(\.data), [wide, wide])
        let less = try SceneFile.parse(SceneFile.removing(image: "dot", from: two), url: here, supplied: false)
        XCTAssertEqual(less.images.map(\.name), ["wide"])
        XCTAssertEqual(try SceneFile.parse(SceneFile.removing(image: "wide", from: SceneFile.removing(image: "dot", from: two)), url: here, supplied: false).images, [])
        // A block of a kind made for a later version is passed over.
        let later = try SceneFile.parse(code + "\n/* tmviz font title\nAAAA\n*/\n" + SceneFile.blockOpening + "image dot\n" + dot.base64EncodedString() + "\n*/\n", url: here, supplied: false)
        XCTAssertEqual(later.images.map(\.name), ["dot"])
        // What is refused, and why.
        func refusal(_ text: String) -> String? {
            do { _ = try SceneFile.parse(text, url: here, supplied: false); return nil } catch { return (error as? SceneFile.Failure)?.message }
        }
        func block(_ name: String, _ data: Data) -> String { SceneFile.blockOpening + "image " + name + "\n" + data.base64EncodedString() + "\n*/\n" }
        XCTAssertEqual(refusal(code + block("a", dot) + block("a", dot)), L("Two images are named “%@”.", "a"))
        XCTAssertEqual(refusal(code + (0..<5).map { block("p\($0)", dot) }.joined()), L("A visualization holds at most 4 images."))
        XCTAssertEqual(refusal(code + block("a", Data("not an image".utf8))), L("The image “%@” cannot be read.", "a"))
        XCTAssertEqual(refusal(code + SceneFile.blockOpening + "image a\n!!!!\n*/\n"), L("The image “%@” cannot be read.", "a"))
        XCTAssertEqual(refusal(code + block("a", SceneRenderTests.png(Array(repeating: [0, 0, 0, 255], count: 4097), width: 4097))),
                       L("The image “%@” is too large (at most 4096 points a side and 4 MB).", "a"))
        XCTAssertEqual(refusal(code + SceneFile.blockOpening + "image a\n" + String(repeating: "A", count: (SceneFile.heaviestImage + (1 << 17)) / 3 * 4) + "\n*/\n"),
                       L("The image “%@” is too large (at most 4096 points a side and 4 MB).", "a"))
        // Each picture may be wide, but not all of them at once: the memory of the card is what counts.
        let large = SceneRenderTests.png(Array(repeating: [0, 0, 0, 255], count: 3000 * 3000), width: 3000)
        XCTAssertNil(refusal(code + block("a", large)))
        XCTAssertEqual(refusal(code + block("a", large) + block("b", large)), L("The images of a visualization are too large together (at most 16,777,216 pixels in all)."))
        // A picture a camera marked as turned is refused, with the way out: the graphics card reads no such file.
        let turned = NSMutableData()
        let written = CGImageDestinationCreateWithData(turned, "public.jpeg" as CFString, 1, nil)!
        let upright = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(large as CFData, nil)!, 0, nil)!
        CGImageDestinationAddImage(written, upright, [kCGImagePropertyOrientation: 6] as CFDictionary)
        CGImageDestinationFinalize(written)
        XCTAssertTrue(SceneFile.turned(turned as Data))
        XCTAssertFalse(SceneFile.turned(large))
        XCTAssertEqual(refusal(code + block("a", turned as Data)), L("The image “%@” is turned by a tag in its file: save it again upright.", "a"))
        // The constants follow the names when the order of the pictures changes.
        let swapped = try SceneFile.parse(code + block("wide", dot) + block("dot", dot), url: URL(fileURLWithPath: "/x/s.tmviz"), supplied: false)
        XCTAssertTrue(swapped.metalSource.contains("constant int IMG_wide = 0;\nconstant int IMG_dot = 1;\n"))
        // Pictures are known to the code by their names too.
        XCTAssertTrue(scene.metalSource.contains("constant int IMG_dot = 0;\nconstant int IMG_wide = 1;\n#line 1\n"))
        let malformed = L("A block at the end of the file is malformed.")
        XCTAssertEqual(refusal(code + block("a", dot) + "float more;\n"), malformed)
        XCTAssertEqual(refusal(code + SceneFile.blockOpening + "image a\n" + dot.base64EncodedString()), malformed)
        XCTAssertEqual(refusal(code + block("bad name!", dot)), malformed)
        XCTAssertEqual(refusal(code + SceneFile.blockOpening + "image\nAAAA\n*/\n"), malformed)
    }

    func testARenamedSceneTakesAFileOfItsOwn() throws {
        XCTAssertEqual(SceneImport.stem(for: "Course d'été 2", else: "x", taken: []), "course-d-ete-2")
        XCTAssertEqual(SceneImport.stem(for: "Racing 1995", else: "x", taken: ["racing-1995", "racing-1995-2"]), "racing-1995-3")
        XCTAssertEqual(SceneImport.stem(for: "夜", else: "night", taken: ["night"]), "night-2")
        let renamed = SceneImport.named(good + "// name: not this one\n", "Mine")
        XCTAssertEqual(try SceneFile.parse(renamed, url: URL(fileURLWithPath: "/a.tmviz"), supplied: false).name, "Mine")
        XCTAssertTrue(renamed.hasSuffix("// name: not this one\n"))
        // What a scene carries goes with it under its new name.
        let carrying = SceneFile.attaching(SceneRenderTests.png([[255, 0, 0, 255]], width: 1), named: "dot", to: good)
        XCTAssertEqual(try SceneFile.parse(SceneImport.named(carrying, "Mine"), url: URL(fileURLWithPath: "/a.tmviz"), supplied: false).images.map(\.name), ["dot"])
        XCTAssertEqual(renamed.components(separatedBy: "\n").count, (good + "// name: not this one\n").components(separatedBy: "\n").count)
    }

    func testAnArchiveIsReadWithoutBeingUnpacked() throws {
        _ = try write(good, "first.tmviz", in: "pack")
        _ = try write(good.replacingOccurrences(of: "Dropped", with: "Second"), "first.tmviz", in: "pack/deeper")
        _ = try write(good, "odd [name]*.tmviz", in: "pack")
        _ = try write(good, ".hidden.tmviz", in: "pack")
        _ = try write("not a scene", "notes.txt", in: "pack")
        _ = try write(String(repeating: "x", count: SceneImport.heaviest + 10), "heavy.tmviz", in: "pack")
        let archive = folder.appendingPathComponent("pack.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", "-r", archive.path, "pack"]
        zip.standardOutput = FileHandle.nullDevice
        try zip.run()
        zip.waitUntilExit()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("pack"))
        let found = SceneImport.gather([archive])
        // Two files of the same name in two folders both come, under two names; odd names are read to the letter.
        XCTAssertEqual(Set(found.candidates.map(\.stem)), ["first", "first-2", "odd--name--"])
        XCTAssertEqual(Set(found.candidates.map(\.scene.name)), ["Dropped", "Second"])
        XCTAssertEqual(found.failures.map(\.url.lastPathComponent), ["heavy.tmviz"])
        // Nothing was written beside the archive.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["pack.zip"])
    }
}
