import XCTest
import CoreGraphics
import ImageIO
@testable import TuneMenderCore

final class VisualStudioTests: XCTestCase {
    private let fm = FileManager.default
    private var sandbox: URL!
    private var root: URL { sandbox.appendingPathComponent("User") }
    private var source: URL { sandbox.appendingPathComponent("Test") }
    private let milk = Data("[preset00]\nshapecode_0_image=star.jpg".utf8)

    override func setUpWithError() throws {
        sandbox = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for dir in [source, root] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    }
    override func tearDownWithError() throws { try fm.removeItem(at: sandbox) }

    private func scan(_ engine: VisualEngine = .milkdrop) -> [VisualPreset] {
        VisualPreset.scan(engine, supplied: sandbox.appendingPathComponent("Empty"), user: root).items
    }

    func testPlayingTimeAndIndependentPolicies() {
        var config = VisualControls()
        let player = VisualPolicy(.track, shuffle: true)
        XCTAssertEqual(config.policy(.milkdrop, player: player), player)
        config.milkdrop.cycle = .interval
        config.milkdrop.seconds = 5
        config.milkdrop.shuffle = false
        config.avs.cycle = .never
        let cycle = config.policy(.milkdrop, player: player)
        XCTAssertEqual(cycle, VisualPolicy(.interval(5), shuffle: false))
        XCTAssertEqual(config.policy(.avs, player: player), VisualPolicy(.never, shuffle: true))
        XCTAssertEqual(config.policy(.native, player: player), player)
        var clock = VisualCycleClock(), independent = VisualCycleClock()
        XCTAssertFalse(clock.advance(cycle, seconds: 4, active: true))
        XCTAssertFalse(clock.advance(cycle, seconds: 100, active: false))
        XCTAssertTrue(clock.advance(cycle, seconds: 1, boundary: true, active: true))
        XCTAssertFalse(clock.advance(cycle, seconds: 0, boundary: true, active: true))
        XCTAssertFalse(clock.advance(cycle, seconds: 4, active: true))
        clock.reset()
        XCTAssertFalse(clock.advance(cycle, seconds: 1, active: true))
        XCTAssertFalse(clock.advance(player, seconds: 10, active: true))
        XCTAssertFalse(clock.advance(cycle, seconds: 4, active: true))
        XCTAssertTrue(independent.advance(player, seconds: 0, boundary: true, active: true))
        XCTAssertTrue(clock.advance(cycle, seconds: 1, active: true))
    }

    func testAVSSlotsPersistReplaceClearAndGoStale() throws {
        for name in ["A", "B"] { try Data("Nullsoft AVS Preset 0.2\u{1a}".utf8).write(to: root.appendingPathComponent(name + ".avs")) }
        let list = scan(.avs)
        var config = VisualControls()
        XCTAssertEqual(Set(VisualControls.slots).count, 22)
        let a = try XCTUnwrap(list.first), b = try XCTUnwrap(list.last)
        XCTAssertFalse(config.assign(a, to: "F13"))
        for slot in VisualControls.slots {
            XCTAssertTrue(config.assign(a, to: slot))
            XCTAssertFalse(config.assign(b, to: slot))
            XCTAssertEqual(config.recall(slot, in: list), a)
            XCTAssertTrue(config.assign(b, to: slot, replacing: true))
        }
        let persisted = try JSONEncoder().encode(config)
        config = try JSONDecoder().decode(VisualControls.self, from: persisted)
        for slot in VisualControls.slots {
            XCTAssertEqual(config.recall(slot, in: list), b)
            XCTAssertNil(config.recall(slot, in: [a]))
            XCTAssertTrue(config.assign(nil, to: slot, replacing: true))
            XCTAssertNil(config.recall(slot, in: list))
        }
    }

    func testRetinaGoomAndTMV2Bounds() throws {
        let sharp = try XCTUnwrap(VisualSize(engine: .milkdrop, aspect: 16.0 / 9, shared: true,
                                              sharpPixels: CGSize(width: 6016, height: 3384)))
        XCTAssertEqual(sharp.width, 2560)
        XCTAssertEqual(sharp.height, 1440)
        let small = try XCTUnwrap(VisualSize(engine: .milkdrop, aspect: 1, sharpPixels: CGSize(width: 400, height: 400)))
        XCTAssertEqual(small.bytes, 400 * 400 * 4)
        let words: [UInt32] = [0x31564D54, 0, UInt32(small.bytes)]
        XCTAssertNil(VisualFrame.reply(words.withUnsafeBytes { Data($0) }, size: small))
        var goom = GoomControls()
        goom.automatic = false
        goom.width = -20
        goom.height = 10000
        goom.fps = 45
        XCTAssertEqual(goom.frameRate, 30)
        let size = try XCTUnwrap(VisualSize(engine: .goom, aspect: 1, goom: goom))
        XCTAssertEqual(size.width, 240)
        XCTAssertEqual(size.height, 600)
        goom.zoom(100)
        XCTAssertEqual(goom.camera, 2.4)
        goom.zoom(0)
        XCTAssertEqual(goom.camera, 4)
        var commands = GoomCommands()
        for i in [1, 1, 3, 5, 8, 8] { commands.enqueue(i) }
        XCTAssertEqual((0..<7).map { _ in commands.take() }, [1,1,3,5,8,8,0])
        let packet = try XCTUnwrap(VisualFrame.request(engine: .goom, size: size, preset: Data(), trigger: 3,
                                                       milliseconds: 40, samples: Array(repeating: 0, count: 4096), cinema: true))
        XCTAssertEqual(packet[28], 1)
    }

    private func image(red: CGFloat, type: String = "public.png") throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: red, green: 0, blue: 1-red, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, type as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func testPackBoundTexturesAndWirePayload() throws {
        let a = try image(red: 1), b = try image(red: 0, type: "public.jpeg")
        for (pack, image) in [("A", a), ("B", b)] {
            let folder = root.appendingPathComponent(pack)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try milk.write(to: folder.appendingPathComponent("test.milk"))
            try image.write(to: folder.appendingPathComponent(pack == "A" ? "STAR.png" : "star.jpg"))
        }
        let textures = scan().flatMap { $0.textures(for: milk) }
        XCTAssertEqual(textures.map(\.name), ["star", "star"])
        let red = try XCTUnwrap(textures.first), blue = try XCTUnwrap(textures.last)
        XCTAssertGreaterThan(red.rgba[0], 240)
        XCTAssertGreaterThan(blue.rgba[2], 240)
        let size = try XCTUnwrap(VisualSize(engine: .milkdrop, aspect: 1))
        func packet(_ images: [VisualTexture]) -> Data? {
            VisualFrame.request(engine: .milkdrop, size: size, preset: milk, trigger: 0, milliseconds: 0,
                                samples: Array(repeating: 0, count: 4096), textures: images)
        }
        XCTAssertNil(packet(textures))
        XCTAssertEqual(packet([red])?.suffix(256), red.rgba)
        XCTAssertNil(VisualTexture(name: "star", data: a, budget: 255))
        XCTAssertNil(VisualTexture(name: "star", data: milk, budget: 4096))
        XCTAssertTrue(VisualTexture.references(in: Data("shapecode_0_image=/private/star.jpg".utf8)).isEmpty)
        XCTAssertEqual(VisualTexture.references(in: Data("sampler_fw_star".utf8)), ["star"])
        try b.write(to: root.appendingPathComponent("A/star.jpeg"))
        let old = try XCTUnwrap(scan().last)
        try fm.removeItem(at: root.appendingPathComponent("B/star.jpg"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("B/star.jpg"),
                                  withDestinationURL: root.appendingPathComponent("A/star.jpeg"))
        XCTAssertTrue(old.textures(for: milk).isEmpty)
        XCTAssertTrue(scan().flatMap { $0.textures(for: milk) }.isEmpty)
    }

    func testWrappedArchiveCollisionsAndPreservingEdits() throws {
        let archive = sandbox.appendingPathComponent("Example.zip")
        let wrapper = "MacAmp MilkDrop Presets.macampplugin/Contents/Resources/"
        let data = ClassicSkinWriter.zip([(wrapper + "one/item.milk", milk), (wrapper + "two/item.milk", milk),
                                          ("app.exe", Data([1])), ("nested.zip", Data([2]))])
        try data.write(to: archive)
        let parsed = try ClassicArchive(data: data, preservingPaths: true)
        XCTAssertEqual(parsed.totalBytes, 2 * milk.count + 2)
        XCTAssertEqual(parsed.entries.count, 4)
        XCTAssertThrowsError(try VisualPack.install([archive], in: root, engine: .milkdrop, collection: .cream))
        let first = try VisualPack.install([archive], in: root, engine: .milkdrop)
        let second = try VisualPack.install([archive], in: root, engine: .milkdrop)
        XCTAssertNotEqual(first.name, second.name)
        XCTAssertEqual(VisualPack.installed(in: root, engine: .milkdrop).count, 2)
        XCTAssertEqual(scan().count, 4)
        let folder = root.appendingPathComponent(first.name)
        XCTAssertFalse(fm.fileExists(atPath: folder.appendingPathComponent("app.exe").path))
        let edited = folder.appendingPathComponent("one/item.milk")
        try Data("[preset00]\nchanged".utf8).write(to: edited)
        XCTAssertEqual(try first.remove(), 1)
        XCTAssertEqual(try second.remove(), 2)
        XCTAssertTrue(fm.fileExists(atPath: edited.path))
        XCTAssertEqual(scan().count, 1)
    }

    func testRefuseTraversalLinksAndCancelledInstall() throws {
        let archive = sandbox.appendingPathComponent("Pack.zip")
        for path in ["../other.milk", "/tmp/bad.milk", "folder\\other.milk", ".hidden/x.milk", "A:drive.milk"] {
            try ClassicSkinWriter.zip([(path, milk)]).write(to: archive)
            XCTAssertThrowsError(try VisualPack.install([archive], in: root, engine: .milkdrop))
        }
        let preset = source.appendingPathComponent("first.milk")
        try milk.write(to: preset)
        let link = source.appendingPathComponent("Alias.milk")
        try fm.createSymbolicLink(at: link, withDestinationURL: preset)
        XCTAssertThrowsError(try VisualPack.install([source], in: root, engine: .milkdrop))
        try fm.removeItem(at: link)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testCancelJustBeforePublish() async throws {
        let input = source.appendingPathComponent("first.milk")
        try milk.write(to: input)
        let destination = root
        let task = Task.detached {
            try VisualPack.install([input], in: destination, engine: .milkdrop) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do { _ = try await task.value; XCTFail("Cancelled install published") }
        catch is CancellationError {}
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
