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
        XCTAssertEqual(result.scenes.count, 141)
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

        let shipped = SceneFile.load(shipped: SceneFileTests.root.appendingPathComponent("Visualizations"), added: nil).scenes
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
                uniforms.head = Float(frame / 2 % rows)

                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = targets[frame % 2]
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .store
                let buffer = queue.makeCommandBuffer()!, encoder = buffer.makeRenderCommandEncoder(descriptor: pass)!
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
                encoder.setFragmentTextures([spectrum, wave, history, cover, targets[(frame + 1) % 2], words], range: 0..<6)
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
        let full = try SceneFile.parse("// tmviz 1\n// name: Mine\n// author: Me\n// version: 1.2\n// date: 2026-12-07\n// url: https://example.org/mine\n// licence: CC BY 4.0\n" + body, url: here, builtIn: false)
        XCTAssertEqual([full.version, full.date, full.homepage, full.license], ["1.2", "2026-12-07", "https://example.org/mine", "CC BY 4.0"])
        XCTAssertEqual(full.credit, "Me · v1.2 · 2026-12-07")
        XCTAssertEqual(full.link?.host, "example.org")
        let bare = try SceneFile.parse("// tmviz 1\n// name: Mine\n// version: beta\n// url: file:///etc/passwd\n" + body, url: here, builtIn: false)
        XCTAssertEqual(bare.credit, "beta")
        XCTAssertNil(bare.link)
        XCTAssertNil(try SceneFile.parse("// tmviz 1\n// name: Mine\n// url: javascript:alert(1)\n" + body, url: here, builtIn: false).link)
        XCTAssertEqual(try SceneFile.parse("// tmviz 1\n// name: Mine\n" + body, url: here, builtIn: false).credit, "")
    }

    func testARenamedSceneTakesAFileOfItsOwn() throws {
        XCTAssertEqual(SceneImport.stem(for: "Course d'été 2", else: "x", taken: []), "course-d-ete-2")
        XCTAssertEqual(SceneImport.stem(for: "Racing 1995", else: "x", taken: ["racing-1995", "racing-1995-2"]), "racing-1995-3")
        XCTAssertEqual(SceneImport.stem(for: "夜", else: "night", taken: ["night"]), "night-2")
        let renamed = SceneImport.named(good + "// name: not this one\n", "Mine")
        XCTAssertEqual(try SceneFile.parse(renamed, url: URL(fileURLWithPath: "/a.tmviz"), builtIn: false).name, "Mine")
        XCTAssertTrue(renamed.hasSuffix("// name: not this one\n"))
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
