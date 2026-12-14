import Foundation
import XCTest
@testable import TuneMenderCore

final class ModuleTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1400, height: 900)
    private let reader = CGRect(x: 430, y: 430, width: 430, height: 210)

    func testEveryModuleCanFollowEveryEdgeAndDetach() throws {
        for module in FlyingDock.Module.allCases {
            for side in DockSide.allCases {
                let key = module.rawValue
                let target = FlyingDock.frame(size: CGSize(width: 240, height: 150), side: side, anchor: reader)
                var snap = FlyingDock.snap(key, proposed: target.offsetBy(dx: 4, dy: 2), anchors: ["reader": reader], places: [:])
                XCTAssertEqual(snap.side, side)
                XCTAssertEqual(snap.parent, "reader")
                snap.scale = 2
                XCTAssertEqual(snap.size(at: 1, minimum: .zero), CGSize(width: 120, height: 75))
                XCTAssertEqual(snap.size(at: 0.5, minimum: target.size), target.size)
                let data = try JSONEncoder().encode(snap)
                XCTAssertEqual(try JSONDecoder().decode(FlyingDock.Placement.self, from: data), snap)
                let moved = reader.offsetBy(dx: 20, dy: 40)
                let layout = FlyingDock.modules(anchors: ["reader": moved], places: [key: snap], screens: [screen])
                XCTAssertEqual(layout.frames[key], target.offsetBy(dx: 20, dy: 40))
                XCTAssertNil(FlyingDock.snap(key, proposed: target.offsetBy(dx: 80, dy: 80),
                                             anchors: ["reader": reader], places: [:]).parent)
            }
        }
    }

    func testCycleAndLostMonitorDoNotHideOtherWindowsOrOverlapTheOldThree() throws {
        let missing = CGRect(x: -4000, y: -300, width: 190, height: 120)
        let roots = ["reader": reader, "queue": reader.offsetBy(dx: 0, dy: -210), "equaliser": reader.offsetBy(dx: 0, dy: 210)]
        var places = [String: FlyingDock.Placement]()
        for module in FlyingDock.Module.allCases { places[module.rawValue] = .init(frame: missing) }
        places["artwork"]?.parent = "lyrics"
        places["artwork"]?.side = .left
        places["lyrics"]?.parent = "artwork"
        places["lyrics"]?.side = .right
        let layout = FlyingDock.modules(anchors: roots, places: places, screens: [screen])
        XCTAssertEqual(layout.frames.count, 8)
        XCTAssertLessThan(layout.parents.count, 2)
        for (key, area) in layout.frames {
            XCTAssertTrue(screen.contains(area))
            if let original = roots[key] { XCTAssertEqual(original, area) }
            for (other, frame) in layout.frames where key != other { XCTAssertTrue(frame.intersection(area).isEmpty) }
        }
        places["artwork"]?.visible = false
        let hidden = FlyingDock.modules(anchors: roots, places: places, screens: [screen])
        XCTAssertNil(hidden.frames["artwork"])
        XCTAssertNotNil(hidden.frames["lyrics"])
    }

    func testSleepDoesNotRequireAWindowAndOnlyFadeChangesVolume() {
        let start = Date()
        for action in SleepTimer.Action.allCases {
            let timer = SleepTimer(choice: .minutes(7), started: start, action: action)
            XCTAssertEqual(timer.fade(at: start.addingTimeInterval(410)), action == .fade ? 0.5 : 1)
            XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(422)), 0)
        }
        XCTAssertEqual(SleepTimer(choice: .minutes(3)).action, .fade)
    }

    func testOptInPlaybackAndStaleResults() throws {
        var gate = LyricLookupGate()
        var requests = 0
        for consent in [false, true] {
            for playing in [false, true] {
                for missing in [false, true] {
                    if gate.begin(manual: false, optedIn: consent, played: playing, missing: missing) != nil { requests += 1 }
                    XCTAssertEqual(requests, consent && playing && missing ? 1 : 0)
                }
            }
        }
        XCTAssertNil(gate.begin(manual: false, optedIn: true, played: true, missing: true))
        let ticket = try XCTUnwrap(gate.begin(manual: true, optedIn: false, played: false, missing: true))
        XCTAssertTrue(gate.accepts(ticket))
        gate.cancel()
        XCTAssertFalse(gate.accepts(ticket))
        gate = LyricLookupGate()
        XCTAssertFalse(gate.accepts(ticket))
    }

    func testLocalLyricsTakePriorityOverSidecar() throws {
        let scratch = Scratch()
        let song = scratch.add("cd.flac", to: scratch.url)
        try "[00:04]sidecar".write(to: song.deletingPathExtension().appendingPathExtension("lrc"), atomically: true, encoding: .utf8)
        XCTAssertEqual(Lyrics.read(for: song)?.lines.first?.text, "sidecar")
        setTags(["LYRICS": "embedded"], in: song)
        XCTAssertEqual(Lyrics.read(for: song)?.lines.first?.text, "embedded")
    }

    func testLyricMatchesInstrumentalsDuplicatesAndCache() throws {
        XCTAssertNil(LyricQuery(artist: "", title: "title", album: "", seconds: 100))
        XCTAssertNil(LyricQuery(artist: "X", title: "/Users/name/file.mp3", album: "", seconds: 100))
        let query = try XCTUnwrap(LyricQuery(artist: "A+B", title: "Blue", album: "/Users/name", seconds: 60))
        XCTAssertFalse(query.url.absoluteString.contains("Users"))
        XCTAssertTrue(query.url.absoluteString.contains("A%2BB"))
        let data = Data("""
        [
          {"id":1,"artistName":"a+b","trackName":"blue","duration":61,"instrumental":false,"syncedLyrics":"[00:04]X"},
          {"id":1,"artistName":"a+b","trackName":"blue","duration":61,"instrumental":false,"plainLyrics":"Y"},
          {"id":2,"artistName":"A+B","trackName":"Blue","duration":60,"instrumental":true},
          {"id":3,"artistName":"A+B","trackName":"Blue","duration":74,"instrumental":true},
          {"id":4,"artistName":"B","trackName":"Blue","duration":60,"instrumental":true}
        ]
        """.utf8)
        let found = try query.results(data)
        XCTAssertEqual(found.map(\.id), [1,2])
        XCTAssertEqual(found.first?.text, "[00:04]X")
        XCTAssertNil(found.last?.text)
        let scratch = Scratch(), first = try XCTUnwrap(found.first)
        let cache = LyricCache(folder: scratch.url)
        try cache.save(first, for: query)
        XCTAssertEqual(cache.read(query)?.id, 1)
        try cache.clear()
        XCTAssertNil(cache.read(query))
    }

    private func dword(_ i: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: i >> ($0 * 8)) } }

    private func cursor(x: UInt8) -> [UInt8] {
        var data: [UInt8] = [0,0,2,0,1,0,2,1,0,0,x,0,0,0]
        data += dword(52) + dword(22)
        data += dword(40) + dword(2) + dword(2)
        data += [1,0,24,0] + [UInt8](repeating: 0, count: 24)
        data += [0,0,255,0,255,0,0,0,64,0,0,0]
        return data
    }

    func testCursorMasksHotspotAnimationAndTruncation() throws {
        let icon = cursor(x: 1)
        let single = try ClassicCursor(data: Data(icon))
        let frame = try XCTUnwrap(single.frames.first)
        XCTAssertEqual(frame.x, 1)
        XCTAssertEqual(frame.image.pixels, [255,0,0,255,0,255,0,0])
        XCTAssertThrowsError(try ClassicCursor(data: Data(cursor(x: 2))))
        func chunk(_ name: String, _ bytes: [UInt8]) -> [UInt8] { Array(name.utf8) + dword(bytes.count) + bytes }
        let header = [36,2,2,0,0,0,0,6,3].flatMap(dword)
        let images = Array("fram".utf8) + chunk("icon", icon) + chunk("icon", cursor(x: 0))
        var bytes = Array("ACON".utf8) + chunk("anih", header) + chunk("LIST", images)
        bytes += chunk("rate", dword(3) + dword(12))
        bytes += chunk("seq ", dword(1) + dword(0))
        let ani = Data(chunk("RIFF", bytes))
        let animation = try ClassicCursor(data: ani)
        XCTAssertEqual(animation.frames.map(\.seconds), [0.05, 0.2])
        XCTAssertEqual(animation.frames.map(\.x), [0, 1])
        XCTAssertThrowsError(try ClassicCursor(data: ani, budget: 8))
        for end in 0..<ani.count { XCTAssertThrowsError(try ClassicCursor(data: ani.prefix(end))) }
    }

    func testMacAmpPicturesGenericFrameAndCorruptMain() throws {
        let main = TestImage.png(1100, 464, alpha: true)
        let files = ["main.png": main, "GEN.png": TestImage.png(776,436), "CLOSE.cur": Data(cursor(x: 1))]
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files)).withStandIns()
        XCTAssertEqual(skin.sheets[.main]?.width, 275)
        XCTAssertEqual(skin.sheets[.main]?.height, 116)
        XCTAssertEqual(skin.sheets[.main]?.pixel(x: 0, y: 0)?.alpha, 0)
        XCTAssertEqual(skin.hd?.largestDensity, 4)
        let density = ClassicHDDensity(asked: 4, composed: 4, budgetLimited: false, playlistArea: 0)
        let prepared = try skin.prepared(density: density)
        let full = try ClassicPNG.decode(main)
        XCTAssertTrue(prepared.skin.hdSheets[.main] == full, "MacAmp must not blend antialiasing into the preview")
        XCTAssertEqual(skin.frames["GEN"]?.width, 125)
        XCTAssertEqual(skin.cursors["CLOSE.CUR"]?.frames.first?.x, 1)
        XCTAssertThrowsError(try ClassicSkin.parse(ClassicMemorySource(files: ["MAIN.PNG": main.prefix(40)])))
        XCTAssertThrowsError(try ClassicSkin.parse(ClassicMemorySource(files: ["MAIN.PNG": TestImage.png(4,4)])))
    }

    func testPackChecksCombinedExpansionAndKeepsSameNameSkinsDistinct() throws {
        let scratch = Scratch()
        let main = TestImage.png(1100,464)
        let a = ClassicSkinWriter.zip([("MAIN.png",main)])
        let b = ClassicSkinWriter.zip([("MAIN.png",main),("README", Data([1]))])
        let first = "Skin.macampplugin/Contents/Resources/Same.msz"
        let zip = ClassicSkinWriter.zip([(first,a),("other/Same.msz",b),("duplicate.msz",a),
                                         ("bad.msz",Data()),("Info.plist",Data())])
        let file = scratch.url.appendingPathComponent("pack.zip")
        try zip.write(to: file)
        let pack = try ClassicSkinPack(url: file, installed: [])
        XCTAssertEqual(pack.entries.map(\.name), ["Same", "Same 2"])
        XCTAssertEqual(pack.duplicates, ["duplicate.msz"])
        XCTAssertEqual(pack.skipped, ["bad.msz","Info.plist"])
        var limits = ClassicArchiveLimits()
        limits.totalBytes = a.count * 2 + b.count + main.count
        XCTAssertThrowsError(try ClassicSkinPack(url: file, installed: [], limits: limits))
        let store = ClassicSkinStore(folder: scratch.folder("store"))
        try store.importPack(pack)
        try store.importPack(pack)
        XCTAssertEqual(store.items().map(\.name), ["Same","Same 2"])
        let folder = scratch.folder("extracted")
        let nested = folder.appendingPathComponent(first)
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try a.write(to: nested)
        XCTAssertEqual(try ClassicSkinPack(url: folder, installed: []).entries.map(\.name), ["Same"])
        XCTAssertEqual(try ClassicSkinPack(url: folder, installed: store.items()).duplicates, [first])
    }

    func testOptionalUpstreamPack() throws {
        guard let path = ProcessInfo.processInfo.environment["TUNEMENDER_TEST_MACAMP_PACK"] else { return }
        let pack = try ClassicSkinPack(url: URL(fileURLWithPath: path), installed: [])
        XCTAssertEqual(pack.entries.count, 2)
        let scratch = Scratch()
        let store = ClassicSkinStore(folder: scratch.url)
        try store.importPack(pack)
        for item in store.items() {
            let skin = try store.load(item.id)
            XCTAssertEqual(skin.hd?.largestDensity, 4)
            XCTAssertNotNil(skin.frames["GEN"])
            XCTAssertEqual(skin.report.status, .compatible)
            if item.name.contains("Graphite") { XCTAssertNotNil(skin.cursors["CLOSE.CUR"]) }
        }
    }
}
