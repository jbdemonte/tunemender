import SwiftUI
import Combine
import AVFoundation
import MetalKit
import TuneMenderCore

/// Whoever makes the sound when it is not the player: the scenes draw what it says was heard.
@MainActor
protocol LiveSound: AnyObject {
    var onAir: Bool { get }
    /// The last `count` frames the room heard.
    func heard(_ count: Int) -> (left: [Float], right: [Float], rate: Double)
    var words: (title: String, artist: String) { get }
    var clock: (position: Double, duration: Double) { get }
}

/// Reads the samples of the track being played, around the playhead, off the main thread.
/// The player itself is not touched: this is a second look at the same file.
final class Analyser: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "tunemender.analyser", qos: .userInitiated)
    private var ticket = 0
    private var file: AVAudioFile?
    /// The samples of a track ffmpeg decodes as it plays.
    private var piped: PipedSource?
    private weak var server: ServerAudio?
    private var rate: Double = 44_100
    private var start = 0
    private var left: [Float] = []
    private var right: [Float] = []
    private var filling = false
    /// True when the samples held go to the end of the file.
    private var reachesEnd = false

    /// The one copy made for a track that does not sit on a local disk.
    static var temporary: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("TuneMender/visual", isDirectory: true)
    }

    /// Removes what a previous run may have left.
    static func sweep() { try? FileManager.default.removeItem(at: temporary) }

    /// Opens `url`; `data` is its content when the player holds it in memory. `ffmpeg` decodes the
    /// formats macOS cannot read. `outline` receives the shape of the whole track, or nil.
    func open(_ url: URL, data: Data?, ffmpeg: URL?, retro: RetroTrack?, buckets: Int, outline: @escaping @Sendable ([Float]?) -> Void) {
        let asked: Int = lock.withLock {
            ticket += 1
            file = nil; piped?.close(); piped = nil; server = nil
            left = []; right = []; start = 0; filling = false; reachesEnd = false
            return ticket
        }
        queue.async { [self] in
            // A format macOS cannot read is decoded by an ffmpeg of its own, read as it plays.
            if OpenedFiles.isPiped(url), let ffmpeg {
                guard let source = try? PipedSource(file: url, ffmpeg: ffmpeg, retro: retro) else {
                    outline(nil)
                    return
                }
                let current: Bool = lock.withLock {
                    guard ticket == asked else { return false }
                    piped = source
                    rate = source.sampleRate
                    return true
                }
                guard current else { source.close(); return }
                // The shape is read from a second source, so that the playhead is served meanwhile.
                DispatchQueue.global(qos: .utility).async { [self] in
                    let shape = Analyser.outline(of: url, ffmpeg: ffmpeg, retro: retro, buckets: buckets) {
                        self.lock.withLock { self.ticket != asked }
                    }
                    if lock.withLock({ ticket == asked }) { outline(shape) }
                }
                return
            }
            guard let readable = Analyser.readable(url, data: data), let opened = try? AVAudioFile(forReading: readable) else {
                outline(nil)
                return
            }
            let current: Bool = lock.withLock {
                guard ticket == asked else { return false }
                file = opened
                rate = opened.processingFormat.sampleRate
                return true
            }
            guard current else { return }
            // The outline is read from a second handle, so that the playhead is served meanwhile.
            DispatchQueue.global(qos: .utility).async { [self] in
                let shape = Analyser.outline(of: readable, buckets: buckets) { self.lock.withLock { self.ticket != asked } }
                if lock.withLock({ ticket == asked }) { outline(shape) }
            }
        }
    }

    /// Lets go of the file: it may be deleted, rewritten or its drive ejected right after.
    func close() {
        let closing: PipedSource? = lock.withLock {
            ticket += 1
            let source = piped
            piped = nil
            file = nil; left = []; right = []; filling = false; server = nil
            return source
        }
        closing?.close()
        queue.sync {}
        Analyser.sweep()
    }

    func use(_ source: ServerAudio) {
        close()
        lock.withLock { server = source }
    }

    /// The `count` samples played at `seconds`, or nil while they are being read.
    func window(at position: VisualPosition, count: Int, external: Bool = false) -> VisualPCM? {
        lock.lock()
        defer { lock.unlock() }
        if let server { return server.window(at: position, count: count, external: external) }
        guard file != nil || piped != nil else { return nil }
        let wanted = external ? max(count, VisualPCM.needed(rate: rate)) : count
        guard let range = position.range(rate: rate, count: wanted) else { return nil }
        let frame = range.lowerBound, end = start + left.count
        let held = frame >= start && (range.upperBound <= end || reachesEnd)
        let nearEnd = range.upperBound + Int(rate) > end
        if !filling, !held || (nearEnd && !reachesEnd) {
            filling = true
            let asked = ticket
            queue.async { [self] in fill(from: max(0, frame - Int(rate * 0.2)), ticket: asked) }
        }
        guard held else { return nil }
        let offset = min(frame - start, left.count)
        let available = min(range.count, left.count - offset)
        func channel(_ data: [Float]) -> [Float] {
            var samples = Array(data[offset..<offset + available])
            if available < wanted { samples += repeatElement(0, count: wanted - available) }
            return samples
        }
        return VisualPCM(left: channel(left), right: channel(right), rate: rate)
    }

    private func fill(from frame: Int, ticket asked: Int) {
        var source: PipedSource?
        var opened: AVAudioFile?
        var heldStart = 0
        var held = 0
        let valid: Bool = lock.withLock {
            guard ticket == asked else { return false }
            source = piped
            opened = file
            heldStart = start
            held = left.count
            return true
        }
        guard valid else { return }
        if let source {
            fillPiped(source, from: frame, ticket: asked, start: heldStart, held: held)
        } else if let opened {
            fillFile(opened, from: frame, ticket: asked)
        } else {
            lock.withLock { if ticket == asked { filling = false } }
        }
    }

    /// Reads a whole file from `frame`, four seconds of it.
    private func fillFile(_ opened: AVAudioFile, from frame: Int, ticket asked: Int) {
        let wanted = AVAudioFrameCount(opened.processingFormat.sampleRate * 4)
        var newLeft: [Float] = [], newRight: [Float] = []
        var ended = false
        if let buffer = AVAudioPCMBuffer(pcmFormat: opened.processingFormat, frameCapacity: wanted), AVAudioFramePosition(frame) < opened.length {
            opened.framePosition = AVAudioFramePosition(frame)
            try? opened.read(into: buffer, frameCount: wanted)
            let count = Int(buffer.frameLength)
            if let channels = buffer.floatChannelData, count > 0 {
                newLeft = Array(UnsafeBufferPointer(start: channels[0], count: count))
                newRight = buffer.format.channelCount > 1 ? Array(UnsafeBufferPointer(start: channels[1], count: count)) : newLeft
            }
            ended = buffer.frameLength < wanted
        } else {
            ended = true
        }
        lock.withLock {
            guard ticket == asked else { return }
            start = frame; left = newLeft; right = newRight
            reachesEnd = ended
            filling = false
        }
    }

    /// Reads a source decoded by ffmpeg. The reading is sequential: what follows what is held is
    /// added to it, and a jump starts a new process at the frame, never one 0.2 s back.
    private func fillPiped(_ source: PipedSource, from frame: Int, ticket asked: Int, start heldStart: Int, held: Int) {
        let rate = source.sampleRate
        let wanted = Int(rate * 4)
        let end = heldStart + held
        // The frame asked for is this one, less the 0.2 s kept before it.
        let sequential = frame >= heldStart && frame <= end + Int(rate * 2)
        if !sequential { try? source.seek(to: Int64(max(0, frame))) }
        var newLeft: [Float] = [], newRight: [Float] = []
        var blockLeft = [Float](repeating: 0, count: 16_384)
        var blockRight = [Float](repeating: 0, count: 16_384)
        var ended = false
        while newLeft.count < wanted {
            if lock.withLock({ ticket != asked }) { return }
            let count = min(blockLeft.count, wanted - newLeft.count)
            let read = (try? source.read(count, left: &blockLeft, right: &blockRight)) ?? 0
            guard read > 0 else { ended = true; break }
            newLeft.append(contentsOf: blockLeft[0..<read])
            newRight.append(contentsOf: blockRight[0..<read])
        }
        lock.withLock {
            guard ticket == asked else { return }
            let combinedLeft = sequential ? left + newLeft : newLeft
            let combinedRight = sequential ? right + newRight : newRight
            // What precedes the wanted frame less 0.2 s is dropped; what was never held is not sought again.
            let floor = sequential ? heldStart : frame
            let trim = min(max(frame, floor), floor + combinedLeft.count)
            let offset = max(0, trim - floor)
            start = trim
            left = Array(combinedLeft[offset...])
            right = Array(combinedRight[offset...])
            reachesEnd = ended
            filling = false
        }
    }

    /// A file AVAudioFile can read in small pieces without stalling: the file itself on a local disk,
    /// else one copy in the caches, made from what the player already holds in memory.
    private static func readable(_ url: URL, data: Data?) -> URL? {
        let local = (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal ?? true
        guard !local, let data else { return url }
        let folder = temporary
        let free = (try? folder.deletingLastPathComponent().deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        guard free > 500_000_000 + Int64(data.count) else { return nil }
        try? FileManager.default.removeItem(at: folder)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent("current." + url.pathExtension)
            try data.write(to: copy)
            return copy
        } catch { return nil }
    }

    private static func outline(of url: URL, buckets: Int, cancelled: () -> Bool) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 16) else { return nil }
        var gatherer = Waveform.Gatherer(frames: Int(file.length), buckets: buckets)
        var block = [Float](repeating: 0, count: 1 << 16)
        while file.framePosition < file.length {
            if cancelled() { return nil }
            guard (try? file.read(into: buffer)) != nil, buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            let count = Int(buffer.frameLength)
            let stereo = buffer.format.channelCount > 1
            for index in 0..<count {
                block[index] = stereo ? max(abs(channels[0][index]), abs(channels[1][index])) : abs(channels[0][index])
            }
            gatherer.add(Array(block[0..<count]))
        }
        return gatherer.loudness
    }

    /// The shape of a track ffmpeg decodes: a second source, mono at 8 kHz, read to the end.
    private static func outline(of url: URL, ffmpeg: URL, retro: RetroTrack?, buckets: Int, cancelled: () -> Bool) -> [Float]? {
        guard let source = try? PipedSource(file: url, ffmpeg: ffmpeg, sampleRate: 8_000, mono: true, retro: retro) else { return nil }
        defer { source.close() }
        let frames = Int(source.frames)
        guard frames > 0 else { return nil }
        var gatherer = Waveform.Gatherer(frames: frames, buckets: buckets)
        var blockLeft = [Float](repeating: 0, count: 16_384)
        var blockRight = [Float](repeating: 0, count: 16_384)
        while true {
            if cancelled() { return nil }
            let read = (try? source.read(blockLeft.count, left: &blockLeft, right: &blockRight)) ?? 0
            guard read > 0 else { break }
            gatherer.add(Array(blockLeft[0..<read]))
        }
        return gatherer.loudness
    }
}

/// How scenes follow one another on their own.
enum SceneCycle: String, CaseIterable {
    case never, track, seconds, minute, two, five, ten

    /// Short enough for a row of choices: a word, or the time a scene stays, written as the system writes it.
    var title: String {
        switch self {
        case .never: return L("Never")
        case .track: return L("At each track")
        default: return Duration.seconds(interval ?? 0).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
        }
    }

    /// How long a scene stays, when the clock decides.
    var interval: TimeInterval? {
        switch self {
        case .seconds: return 30
        case .minute: return 60
        case .two: return 120
        case .five: return 300
        case .ten: return 600
        case .never, .track: return nil
        }
    }
}

/// A Classic skin just imported from the Finder, waiting for the settings to offer it: the
/// identifier it was kept under in the store, the name the list shows, and the report of the
/// import. The settings show its report with "Use this skin" and "Not now", then clear it.
struct ClassicSkinOffer: Identifiable, Sendable {
    let id = UUID()
    let skinID: String
    var name: String
    let report: ClassicSkinReport
}

enum ClassicImportMode { case useNow, offer, debug }

struct ClassicImportResult: Sendable {
    let id: String
    let report: ClassicSkinReport
    let ticket: Int
}

private struct ClassicImportRequest {
    let urls: [URL]
    let mode: ClassicImportMode
    let refusal: ((String) -> Void)?
    let completion: ((Result<ClassicImportResult, Error>) -> Void)?
}

/// The state of the HD pictures of the Classic skin, published read-only for the settings (B1):
/// what was asked, what is being prepared, what the windows show, and the choices of the
/// preparation that produced the shown skin. Updated on every request, even when the composed
/// density and the prepared pictures stay the same (t may change without c).
struct ClassicHDState: Equatable {
    /// Whether a preparation is running: one at a time (B1).
    let preparing: Bool
    /// The last density asked: asked, composed, budget-limited (A6). The neutral one (one pixel
    /// per skin pixel) before any ask.
    let wanted: ClassicHDDensity
    /// The density of the skin the windows show now: 1 until a preparation is published, 1 again
    /// when it fell back.
    let shown: Int
    /// The choices of the shown skin's preparation, one per sheet with candidates; empty when the
    /// shown skin is the loaded one.
    let choices: [ClassicHDChoice]
    /// The bytes the shown preparation holds; 0 for the density-1 skin.
    let preparedBytes: Int
    /// The identifier of the skin this state describes — the one loaded, not the one being read
    /// after a new choice; nil when no skin is loaded.
    let skinID: String?
    /// The generation of the request: bumped each time the loaded skin changes, so a result of an
    /// older generation is dropped (B1).
    let generation: Int
}

/// The visualisations: the scenes found, the one shown, and what the music looks like at this instant.
/// Nothing here is published sixty times a second: views of the scenes draw on their own clock.
@MainActor
final class Visual: ObservableObject {
    enum FlyingQueue: String { case hidden, docked, free }
    typealias FlyingEqualiser = FlyingQueue

    /// The player shown large, in place of the content of the window.
    @Published var expanded = false
    /// A scene over the whole window, in full screen.
    @Published private(set) var stage = false
    @Published var picker = false
    @Published private(set) var scenes: [SceneFile] = []
    @Published private(set) var failures: [SceneFile.Failure] = []
    /// Scenes dropped on the app, shown before any is added: those found, those ticked, the files set aside.
    struct Incoming: Identifiable {
        let id = UUID()
        var candidates: [SceneImport.Candidate]
        var failures: [SceneFile.Failure]
        var chosen: Set<String>
        /// The name of what is being read, while it is: the sheet is up at once, with something turning.
        var reading: String?
        /// The names typed in place of those the scenes came with, by scene.
        var names: [String: String] = [:]
    }
    private var offers: [[URL]] = []
    // If cancelled before SwiftUI even displays the sheet, there will be no onDismiss.
    private var presentedOffer: UUID?
    @Published var incoming: Incoming?
    /// What the graphics card said of the scenes dropped that it refused.
    @Published private(set) var incomingRefused: [String: String] = [:]
    /// What the graphics card said of the scenes it refused, by scene.
    @Published private(set) var refused: [String: String] = [:]
    @Published var sceneID: String { didSet { UserDefaults.standard.set(sceneID, forKey: "visualScene") } }
    @Published var hidden: Set<String> { didSet { UserDefaults.standard.set(hidden.sorted(), forKey: "visualHidden") } }
    @Published var cycle: SceneCycle { didSet { UserDefaults.standard.set(cycle.rawValue, forKey: "visualCycle") } }
    /// How dark the list of tracks is over the scene in the large player, from 0 to 1.
    @Published var dim: Double { didSet { UserDefaults.standard.set(dim, forKey: "visualDim") } }
    /// Whether the list of the tracks shows in the column at the right of every page.
    @Published var queueShown: Bool { didSet { UserDefaults.standard.set(queueShown, forKey: "queueShown") } }
    /// The player is a floating window of its own, with its queue in a second module.
    @Published var playerDetached: Bool {
        didSet {
            UserDefaults.standard.set(playerDetached, forKey: "playerDetached")
            syncFlyingPlayer()
        }
    }
    /// The player alone, with no main window: decided at launch, never remembered.
    @Published var solo = false {
        didSet { syncFlyingPlayer() }
    }
    /// Whether the player was made alone by its own button rather than by a file at launch. The
    /// cross puts the reader away in both cases. Never remembered.
    @Published var soloByChoice = false
    /// A sheet hangs from the main window: told by the detached player, which must not ask over it.
    @Published var mainHasSheet = false
    /// The name of a preset is being typed: the keys of the player leave them alone.
    var presetNaming = false
    @Published var flyingQueue: FlyingQueue {
        didSet { UserDefaults.standard.set(flyingQueue.rawValue, forKey: "flyingQueue") }
    }
    /// Where the equaliser module of the detached player is.
    @Published var flyingEqualiser: FlyingEqualiser {
        didSet { UserDefaults.standard.set(flyingEqualiser.rawValue, forKey: "flyingEqualiser") }
    }
    /// Kept even while hidden or free. Only deliberate placements write these preferences.
    @Published var queueDock: Dock {
        didSet { UserDefaults.standard.set(queueDock.text, forKey: "flyingQueueDock") }
    }
    @Published var equaliserDock: Dock {
        didSet { UserDefaults.standard.set(equaliserDock.text, forKey: "flyingEqualiserDock") }
    }
    var chosenDocks: FlyingDock.Docks {
        var docks: FlyingDock.Docks = [:]
        if flyingQueue == .docked { docks[.queue] = queueDock }
        if flyingEqualiser == .docked { docks[.equaliser] = equaliserDock }
        return docks
    }

    /// The edges actually on screen. Never saved, even when a layout lasts until quit.
    @Published var effectiveDocks: FlyingDock.Docks = [:]
    var sharedEdges: [DockWindow: Set<DockSide>] { FlyingDock.sharedEdges(effectiveDocks) }

    /// The detached player stays above the other applications.
    @Published var flyingOnTop: Bool {
        didSet {
            UserDefaults.standard.set(flyingOnTop, forKey: "flyingOnTop")
            flyingPlayer?.applyTopLevel()
        }
    }
    /// The Classic skin chosen for the reader: its identifier in the folder, empty for the player of
    /// TuneMender.
    @Published private(set) var classicSkin: String = "" {
        didSet {
            guard classicSkin != oldValue else { return }
            UserDefaults.standard.set(classicSkin, forKey: "playerClassicSkin")
            // The reader follows when the skin is read (or at once, back to the player of
            // TuneMender): `loadedClassic` tells it.
            loadClassicSkin()
        }
    }
    /// Counts the requests to show the Classic skins' settings: the page of the visualisations
    /// scrolls down to them each time it changes.
    @Published var classicSettingsAsked = 0
    /// The last of those requests the page has answered.
    var classicSettingsShown = 0
    /// Where the page scrolls to: the section of the skins, or its size gauge (a debug script).
    var classicSettingsAnchor = "classic-skins"

    /// The place asked for, once: the next request goes back to the section of the skins.
    func takeClassicSettingsAnchor() -> String {
        defer { classicSettingsAnchor = "classic-skins" }
        return classicSettingsAnchor
    }
    /// The scale of that window, in half steps from 0.5× to 4×: one skin pixel for one point at 1×,
    /// half a skin pixel for one point at 0.5× (a skin pixel then covers a whole Retina screen
    /// pixel). 1× by default: the size the skin was drawn for.
    @Published var classicScale: Double = 1 {
        didSet {
            // Snapped to the nearest half step and clamped: whatever writes a scale (the gauge, the
            // ⌘ keys, a script, an old default) has to land on one of the eight values.
            let snapped = (classicScale * 2).rounded() / 2
            let fitted = min(4, max(0.5, snapped))
            if fitted != classicScale { classicScale = fitted; return }
            guard classicScale != oldValue else { return }
            UserDefaults.standard.set(classicScale, forKey: "playerClassicScale")
            // The native reader has one size: only a Classic window changes.
            if loadedClassic != nil { flyingPlayer?.presentationChanged() }
        }
    }
    /// The playlist window of the Classic queue is shaded to its 14-pixel strip.
    @Published var classicPlaylistShaded: Bool = UserDefaults.standard.bool(forKey: "playerClassicPlaylistShade") {
        didSet {
            UserDefaults.standard.set(classicPlaylistShaded, forKey: "playerClassicPlaylistShade")
            // The strip has the width of the kept steps and 14 pixels of height.
            if loadedClassic != nil {
                flyingPlayer?.playlistPresentationChanged()
                // The strip changes the playlist's composed area: the density is asked again (B2).
                flyingPlayer?.classicDensityChanged()
            }
        }
    }
    /// The Classic main window is shaded to its 14-pixel strip.
    @Published var classicShaded: Bool = UserDefaults.standard.bool(forKey: "playerClassicShade") {
        didSet {
            UserDefaults.standard.set(classicShaded, forKey: "playerClassicShade")
            // The strip is 275 × 14 at the scale: the reader takes its other picture and its other
            // size, its top-left corner staying, and the docked modules follow.
            if loadedClassic != nil {
                flyingPlayer?.presentationChanged()
                // The shade changes the composed pictures: the density is asked again (B2).
                flyingPlayer?.classicDensityChanged()
            }
        }
    }
    /// The Classic equaliser window is shaded to its 14-pixel strip.
    @Published var classicEqualiserShaded: Bool = UserDefaults.standard.bool(forKey: "playerClassicEqualiserShade") {
        didSet {
            UserDefaults.standard.set(classicEqualiserShaded, forKey: "playerClassicEqualiserShade")
            // The equaliser changes height, and any attached queue follows.
            if loadedClassic != nil {
                flyingPlayer?.equaliserPresentationChanged()
                // The density is asked again after shade/unshade (B2).
                flyingPlayer?.classicDensityChanged()
            }
        }
    }
    /// The title of the main window is written with the font of the Mac instead of the skin's.
    @Published var classicSystemFont: Bool = UserDefaults.standard.bool(forKey: "playerClassicSystemFont") {
        didSet {
            UserDefaults.standard.set(classicSystemFont, forKey: "playerClassicSystemFont")
            // The reader redraws itself: it watches this object, and the title layer follows the state.
        }
    }
    /// Classic windows draw a dotted outline around the control the keyboard is on.
    @Published var classicFocusRing: Bool = UserDefaults.standard.bool(forKey: "playerClassicFocusRing") {
        didSet {
            UserDefaults.standard.set(classicFocusRing, forKey: "playerClassicFocusRing")
        }
    }
    /// The Classic windows may draw their pictures from the skin's HD files (A6): on by default.
    /// Switched off, the running preparation is cancelled and the windows go back to today's
    /// pictures at once; switched on, the density is asked again (B1).
    @Published var classicHD: Bool = UserDefaults.standard.object(forKey: "playerClassicHD") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(classicHD, forKey: "playerClassicHD")
            guard classicHD != oldValue else { return }
            // One publication, once the windows have the skin they show (B1).
            holdingClassicHDState {
                if !classicHD {
                    // Off: the request is cancelled and the prepared pictures released, so the
                    // windows show the density-1 skin at once.
                    classicHDRelease()
                }
                if loadedClassic != nil { flyingPlayer?.classicDensityChanged() }
            }
        }
    }
    /// The state of the HD pictures, read-only for the settings and the debug commands (B1).
    /// Published only when it changes.
    @Published private(set) var classicHDState = ClassicHDState(
        preparing: false, wanted: .one, shown: 1, choices: [], preparedBytes: 0, skinID: nil,
        generation: 0)
    /// The identifier of `loadedClassic`: set with it, so a skin chosen but still being read never
    /// lends its name to the pictures of the one loaded (B1, B3).
    private(set) var loadedClassicID: String?
    /// The skin read and ready, or nil: the reader is the native one.
    private(set) var loadedClassic: ClassicSkin? {
        didSet {
            // A new generation: the running preparation is cancelled and forgotten, and the kept
            // pictures released, before the reader is refreshed (B1). The cancelled task is still
            // waited for by the next one.
            // One publication, once the windows have the new skin (B1).
            holdingClassicHDState {
                classicHDGeneration += 1
                cancelClassicHDRequest()
                classicHDKept = nil
                classicHDShowsKept = false
                // The reader is up: its picture and its size change with the skin.
                if flyingPlayer != nil, loadedClassic != nil || oldValue != nil {
                    flyingPlayer?.presentationChanged()
                }
            }
        }
    }
    /// Why the chosen skin could not be read, in words; nil when there is nothing to say.
    @Published private(set) var classicProblem: String?
    /// A skin imported from the Finder, waiting for the settings to offer it: its report is shown
    /// with "Use this skin" and "Not now", and this goes back to nil when the sheet is answered.
    @Published private(set) var classicImported: ClassicSkinOffer?
    @Published private(set) var classicItems: [ClassicSkinStore.Item] = []
    @Published private(set) var classicImporting = false
    @Published var classicPickerOpen = false
    private var classicRequests: [ClassicImportRequest] = []
    private var classicThumbnails: [String: CGImage] = [:]
    private var classicLoadWaiter: CheckedContinuation<Void, Never>?
    #if DEBUG
    private var failNextSkinLoad = ProcessInfo.processInfo.environment["TUNEMENDER_SKIN_LOAD_FAIL"] == "1"
    #endif
    /// What the column of the queue takes of the right of the window, so that nothing is laid over it.
    @Published var queueWidth: CGFloat = 0
    /// The shape shown while that of a track is being read: the bar keeps its place and its height.
    static let flat = [Float](repeating: 0.02, count: 8)
    @Published var shuffles: Bool { didSet { UserDefaults.standard.set(shuffles, forKey: "visualShuffle") } }
    /// The shape of the track being played, once read.
    @Published private(set) var outline: [Float]?
    /// Said over the stage for a few seconds: the name of the scene, or why one was set aside.
    @Published private(set) var notice: String?

    /// The panels that are open: floating windows that show a scene (see Panels.swift).
    @Published var panels: [ScenePanel] = []
    /// The panel in which a scene is being chosen.
    @Published var panelPicker: UUID?
    /// The panels sent to black from the booth.
    @Published var dark: Set<UUID> = []
    /// Whether a panel goes from one scene to the next through a fade.
    @Published var fades = UserDefaults.standard.object(forKey: "panelFades") as? Bool ?? true {
        didSet { UserDefaults.standard.set(fades, forKey: "panelFades") }
    }
    var panelWindows: [UUID: PanelWindow] = [:]
    var panelWatches: [UUID: [NSObjectProtocol]] = [:]
    var panelCycled: [UUID: Date] = [:]
    var panelAwake: NSObjectProtocol?
    var screensWatch: NSObjectProtocol?
    /// The detached player, when it is up: it holds its three panels (see FlyingPlayer.swift).
    @Published var flyingPlayer: FlyingPlayerController?

    // MARK: The Classic skin

    /// The identifier of the built-in skin: the one the app draws itself, never a file of the
    /// store. Chosen like an imported skin, and never removed.
    nonisolated static let builtInClassicID = "builtin"

    /// The Classic skins imported, in the support folder; the same folder on every launch.
    var classicStore: ClassicSkinStore {
        ClassicSkinStore(folder: LibraryIndex.supportDirectory.appendingPathComponent("ClassicSkins", isDirectory: true))
    }

    /// A number that discards the answer of a load for a choice that has been replaced since.
    private(set) var classicLoad = 0
    /// The number of the last load that answered, read or failed: a debug script waits for its
    /// own load with it (`classic.import`).
    private(set) var classicLoadAnswered = 0

    /// Reads the chosen skin away from the main actor, then gives the reader its picture. A late
    /// answer for an older choice is dropped; a skin that cannot be read leaves the native reader.
    /// The built-in skin is read from the code; any other is read from the store, and its missing
    /// pictures are taken from the built-in skin before the reader sees it.
    private func loadClassicSkin() {
        classicLoadWaiter?.resume()
        classicLoadWaiter = nil
        classicLoad += 1
        let ticket = classicLoad
        guard !classicSkin.isEmpty else {
            loadedClassicID = nil
            loadedClassic = nil
            classicProblem = nil
            classicLoadAnswered = ticket
            return
        }
        let store = classicStore
        let id = classicSkin
        #if DEBUG
        let fail = failNextSkinLoad
        failNextSkinLoad = false
        let delay = Double(ProcessInfo.processInfo.environment["TUNEMENDER_SKIN_LOAD_DELAY"] ?? "") ?? 0
        #endif
        Task { @MainActor [weak self] in
            let read = await Task.detached(priority: .userInitiated) { () -> Result<ClassicSkin, Error> in
                do {
                    #if DEBUG
                    if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                    if fail { throw CocoaError(.fileReadCorruptFile) }
                    #endif
                    if id == Visual.builtInClassicID { return .success(ClassicSkin.builtIn) }
                    return .success(try store.load(id).withStandIns())
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, ticket == self.classicLoad else { return }
            self.classicLoadWaiter?.resume()
            self.classicLoadWaiter = nil
            self.classicLoadAnswered = ticket
            switch read {
            case .success(let skin):
                self.loadedClassicID = id
                self.loadedClassic = skin
                self.classicProblem = nil
            case .failure(let error):
                self.loadedClassicID = nil
                self.loadedClassic = nil
                self.classicProblem = L("This skin could not be read: %@", "\(error)")
            }
        }
    }

    // MARK: The HD pictures (B1)

    /// Bumped each time the loaded skin changes: a result of an older generation is dropped.
    private var classicHDGeneration = 0
    /// The request allowed to publish: the serial of its task, its generation and its composed
    /// density. Nil when none is: a cancelled request is forgotten at once, even while its task
    /// is still winding down, and never comes back (4 -> 6 -> 4 prepares 4 again unless 4 was
    /// published).
    private var classicHDRunning: (serial: Int, generation: Int, composed: Int)?
    /// The task of that request, kept to cancel it.
    private var classicHDTask: Task<ClassicHDPreparation, Error>?
    /// Ends when the last preparation started has returned, cancelled or not. The next one waits
    /// for it before it starts, so two preparations never hold their pictures at once — also
    /// after a cancel that forgot its request (HD off then on, a new skin, the reader closed then
    /// opened). It holds no picture itself.
    private var classicHDDone: Task<Void, Never>?
    /// Counts the preparations started: the serial of the next one.
    private var classicHDSerial = 0
    /// The kept result, a fallback to 1 included: reused by a request for its generation and
    /// composed density, released when another result is published, HD is switched off, density
    /// 1 is asked or the reader closes. It stays while another density is being prepared, so a
    /// request coming back to it needs no new preparation.
    private var classicHDKept: (generation: Int, composed: Int, preparation: ClassicHDPreparation)?
    /// Whether the windows were last given the kept result, not the loaded skin: the state reports
    /// what they show, never a result kept aside.
    private var classicHDShowsKept = false
    /// The last density asked.
    private var classicHDWanted = ClassicHDDensity.one
    /// While above 0, the state is not published: a transition (a request and the skin given to
    /// the windows, a result and the windows taking it) publishes once, at its end, so no
    /// subscriber sees a half-done state.
    private var classicHDStateHeld = 0

    /// The density asked last, as recorded now: during a held transition the published state
    /// may still carry the one before.
    var classicHDWantedNow: ClassicHDDensity { classicHDWanted }

    #if DEBUG
    /// Measurement and tests only (`classic.hd.wait`, B4): the preparation tasks started and not
    /// yet returned, cancelled ones included (a cancelled request is forgotten at once, its task
    /// is not).
    private(set) var classicHDTasksAlive = 0
    #endif

    /// Runs `body` with the state held, then publishes it once: a whole transition (a request,
    /// the skin given to the windows, the windows made again) shows no subscriber a half-done
    /// state. Holds nest; the outermost publishes.
    func holdingClassicHDState<T>(_ body: () -> T) -> T {
        classicHDStateHeld += 1
        let result = body()
        classicHDStateHeld -= 1
        updateClassicHDState()
        return result
    }

    /// The skin the windows show now: the kept preparation while they show it, else the loaded
    /// skin; nil without one. Unlike `classicSkin(for:)` it asks for nothing: the size preview of
    /// the settings reads it.
    var classicShownSkin: ClassicSkin? {
        if classicHD, classicHDShowsKept, let kept = classicHDKept,
           kept.generation == classicHDGeneration {
            return kept.preparation.skin
        }
        return loadedClassic
    }

    /// The skin the windows should show for the density asked (B1): nil without a loaded skin;
    /// composed 1 gives the loaded skin and cancels any running preparation; the kept result when
    /// its generation and composed density match; otherwise the preparation is asked for and the
    /// loaded skin is returned meanwhile. The controller gives what this returns to the three
    /// windows at once: the state reports it as shown.
    func classicSkin(for density: ClassicHDDensity) -> ClassicSkin? {
        guard let base = loadedClassic else { return nil }
        return holdingClassicHDState {
            refreshClassicHD(wanted: density, base: base)
            if density.composed > 1, classicHD, let kept = classicHDKept,
               kept.generation == classicHDGeneration, kept.composed == density.composed {
                classicHDShowsKept = true
                return kept.preparation.skin
            }
            classicHDShowsKept = false
            return base
        }
    }

    /// Records the density asked and keeps one preparation at a time (B1): the same generation and
    /// composed density keeps the running task; a density already published cancels a preparation
    /// of another one, of no use any more; composed 1 cancels it and releases the kept pictures;
    /// any other request cancels it (cooperatively) and the new preparation starts when the
    /// cancelled one has returned.
    private func refreshClassicHD(wanted: ClassicHDDensity, base: ClassicSkin) {
        classicHDWanted = wanted
        // HD off: the switch released everything already.
        guard classicHD else { return }
        let generation = classicHDGeneration
        let composed = wanted.composed
        if composed == 1 {
            // Density 1: today's path, byte for byte; the request is cancelled and the prepared
            // pictures released (B1).
            classicHDRelease()
            return
        }
        if let kept = classicHDKept, kept.generation == generation, kept.composed == composed {
            // Published already: what is being prepared for another density would replace it.
            cancelClassicHDRequest()
            return
        }
        if let running = classicHDRunning, running.generation == generation,
           running.composed == composed {
            // Already being prepared for this exact request: it keeps running (B1: the three
            // windows ask in turn).
            return
        }
        startClassicHDPreparation(base: base, wanted: wanted, generation: generation)
    }

    /// Starts one preparation away from the main actor, after the one started before has returned
    /// (B1: one at a time). Only this request may publish now.
    private func startClassicHDPreparation(base: ClassicSkin, wanted: ClassicHDDensity,
                                           generation: Int) {
        cancelClassicHDRequest()
        classicHDSerial += 1
        let serial = classicHDSerial
        classicHDRunning = (serial: serial, generation: generation, composed: wanted.composed)
        let previous = classicHDDone
        #if DEBUG
        ClassicHDProbe.shared.note(serial, "requested composed \(wanted.composed) generation \(generation)")
        #endif
        let task = Task.detached(priority: .userInitiated) { () async throws -> ClassicHDPreparation in
            // The one started before has returned, cancelled or not.
            await previous?.value
            #if DEBUG
            // Measurement and tests only: held here while `classic.hd.hold` says so (B4).
            await ClassicHDProbe.shared.gate(serial: serial, at: .start)
            ClassicHDProbe.shared.began(serial)
            do {
                try Task.checkCancellation()
                let prepared = try base.prepared(density: wanted, isCancelled: { Task.isCancelled })
                // A finished result held before it returns, to play a late success (B4).
                await ClassicHDProbe.shared.gate(serial: serial, at: .end)
                ClassicHDProbe.shared.ended(serial, "prepared")
                return prepared
            } catch {
                ClassicHDProbe.shared.ended(serial, error is CancellationError ? "cancelled" : "failed")
                throw error
            }
            #else
            try Task.checkCancellation()
            return try base.prepared(density: wanted, isCancelled: { Task.isCancelled })
            #endif
        }
        classicHDTask = task
        // The barrier for the next one: it ends with this task and keeps none of its pictures.
        let done = Task.detached { _ = try? await task.value }
        classicHDDone = done
        #if DEBUG
        classicHDTasksAlive += 1
        Task { @MainActor [weak self] in
            await done.value
            self?.classicHDTasksAlive -= 1
        }
        #endif
        Task { @MainActor [weak self] in
            // Cancelled, or the skin could not be prepared: no result.
            let result = try? await task.value
            self?.endClassicHDPreparation(serial: serial, result: result)
        }
        updateClassicHDState()
    }

    /// A preparation returned. Only the request still allowed to publish counts; its result is
    /// kept and published only if it is of the current generation and the density asked last
    /// (B1), with `classicPicturesChanged()`, never `presentationChanged()`; the previous kept
    /// result is released then.
    private func endClassicHDPreparation(serial: Int, result: ClassicHDPreparation?) {
        guard let running = classicHDRunning, running.serial == serial else { return }
        holdingClassicHDState {
            classicHDTask = nil
            classicHDRunning = nil
            guard let result, running.generation == classicHDGeneration, classicHD,
                  classicHDWanted.composed == running.composed else {
                #if DEBUG
                ClassicHDProbe.shared.note(serial, "dropped")
                #endif
                return
            }
            #if DEBUG
            ClassicHDProbe.shared.note(serial, "published")
            #endif
            classicHDKept = (generation: running.generation, composed: running.composed,
                             preparation: result)
            // The windows take it before the state says so: one publication, with what they
            // show.
            flyingPlayer?.classicPicturesChanged()
        }
    }

    /// Cancels the request: its task is told to stop and forgotten; the barrier still waits for it.
    private func cancelClassicHDRequest() {
        #if DEBUG
        if let running = classicHDRunning { ClassicHDProbe.shared.note(running.serial, "cancel asked") }
        #endif
        classicHDTask?.cancel()
        classicHDTask = nil
        classicHDRunning = nil
    }

    /// Cancels the request and releases the prepared pictures: the windows show the density-1
    /// skin, or are gone (B1: switching HD off, asking density 1, closing the reader).
    func classicHDRelease() {
        cancelClassicHDRequest()
        classicHDKept = nil
        classicHDShowsKept = false
        updateClassicHDState()
    }

    /// Publishes the state when it changed: the last density asked, whether a preparation is
    /// asked for, what the windows show and the choices and bytes of that, the skin loaded and the
    /// generation.
    private func updateClassicHDState() {
        guard classicHDStateHeld == 0 else { return }
        let shown = classicHDShowsKept ? classicHDKept?.preparation : nil
        let state = ClassicHDState(
            preparing: classicHDRunning != nil,
            wanted: classicHDWanted,
            shown: shown?.skin.density ?? 1,
            choices: shown?.choices ?? [],
            preparedBytes: shown?.preparedBytes ?? 0,
            skinID: loadedClassic == nil ? nil : loadedClassicID,
            generation: classicHDGeneration)
        if state != classicHDState { classicHDState = state }
    }

    /// The settings window, on the page of the visualisations, the way the Classic player's menu
    /// opens them: macOS 14 ignores `showSettingsWindow:` sent by an app, so the Settings item of
    /// the application menu (⌘,) is pressed instead.
    func openClassicSettings() {
        classicSettingsAsked += 1
        UserDefaults.standard.set(SettingsPane.visual.rawValue, forKey: SettingsPane.key)
        NSApp.activate(ignoringOtherApps: true)
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
              let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command })
        else { return }
        appMenu.performActionForItem(at: index)
    }

    weak var player: Player?
    /// The mixing booth, when it is the one making the sound: the scenes then follow what the room hears.
    weak var live: LiveSound?
    /// Something is there to be shown: a track in the player, or the booth on air.
    var sounding: Bool { player?.current != nil || live?.onAir == true }
    /// The cover of the track being played, asked now and then.
    var coverSource: (() -> CGImage?)?

    @Published var studioOpen = false
    @Published var studioDark = false
    var studioVisible = false
    let external = ExternalVisual()
    private var externalChanges: AnyCancellable?
    var currentTitle: String {
        if external.engine == .native { return scene(nil)?.name ?? "" }
        if let item = external.shown { return item.name }
        return external.engine.title
    }

    let analyser = Analyser()
    let graphics = Graphics()
    private var enteredFullScreen = false
    private var hidToolbar = false
    private var awake: NSObjectProtocol?
    private var signature = ""
    private var watcher: Timer?
    /// Views that want the folder watched: the stage, the large player, the settings.
    private var watchers = 0
    private var cycled = Date()
    private var noticeTicket = 0

    static let outlineSlices = 600
    static let fallback = "bars"

    /// The visualizations supplied with the application: in the Resources of the bundle; or, run
    /// from the repository with `swift run`, in its `Visualizations/` folder. Only the source of
    /// the install: the application never lists this folder.
    static var shippedFolder: URL? {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Visualizations", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        let near = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Visualizations", isDirectory: true)
        if FileManager.default.fileExists(atPath: near.path) { return near }
        return Bundle.main.resourceURL?.appendingPathComponent("Visualizations", isDirectory: true)
    }
    /// The one folder the application reads, and writes what the user adds.
    static var addedFolder: URL { LibraryIndex.supportDirectory.appendingPathComponent("Visualizations", isDirectory: true) }
    /// What the application last installed in the folder, by file name.
    static var ledger: URL { LibraryIndex.supportDirectory.appendingPathComponent("supplied-visualizations.json") }
    /// The bundled scene read when the folder holds no readable bars.
    static var fallbackScene: URL? { shippedFolder?.appendingPathComponent(fallback + "." + SceneFile.fileExtension) }

    init() {
        let defaults = UserDefaults.standard
        sceneID = defaults.string(forKey: "visualScene") ?? Visual.fallback
        hidden = Set(defaults.stringArray(forKey: "visualHidden") ?? [])
        cycle = SceneCycle(rawValue: defaults.string(forKey: "visualCycle") ?? "") ?? .never
        // At random unless told otherwise: the same order every time would soon be known by heart.
        shuffles = defaults.object(forKey: "visualShuffle") as? Bool ?? true
        dim = defaults.object(forKey: "visualDim") as? Double ?? 0.5
        queueShown = defaults.object(forKey: "queueShown") as? Bool ?? true
        playerDetached = defaults.object(forKey: "playerDetached") as? Bool ?? false
        let keys = ["flyingQueue", "flyingEqualiser", "flyingQueueLast", "flyingEqualiserLast",
                    "flyingQueueDock", "flyingEqualiserDock"]
        var raw: [String: String] = [:]
        for key in keys { raw[key] = defaults.string(forKey: key) }
        let places = FlyingDock.migrated(raw)
        for (key, value) in places where raw[key] != value { defaults.set(value, forKey: key) }
        let queuePlace = FlyingQueue(rawValue: places["flyingQueue"]!)!
        let eqPlace = FlyingEqualiser(rawValue: places["flyingEqualiser"]!)!
        let queueAnchor = Dock(text: places["flyingQueueDock"]!)!
        let eqAnchor = Dock(text: places["flyingEqualiserDock"]!)!
        var active: FlyingDock.Docks = [:]
        if queuePlace == .docked { active[.queue] = queueAnchor }
        if eqPlace == .docked { active[.equaliser] = eqAnchor }
        let repaired = FlyingDock.repaired(active, visible: Set(active.keys))
        flyingQueue = queuePlace
        flyingEqualiser = eqPlace
        queueDock = repaired[.queue] ?? queueAnchor
        equaliserDock = repaired[.equaliser] ?? eqAnchor
        defaults.set((repaired[.queue] ?? queueAnchor).text, forKey: "flyingQueueDock")
        defaults.set((repaired[.equaliser] ?? eqAnchor).text, forKey: "flyingEqualiserDock")
        flyingOnTop = defaults.object(forKey: "flyingOnTop") as? Bool ?? true
        classicItems = classicStore.items()
        classicSkin = defaults.string(forKey: "playerClassicSkin") ?? ""
        // An older version wrote this as an Int: that value reads back as the same Double.
        let storedScale = defaults.object(forKey: "playerClassicScale")
        classicScale = storedScale as? Double ?? (storedScale as? Int).map { Double($0) } ?? 1
        external.owner = self
        externalChanges = external.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        Analyser.sweep()
        // The copies ffmpeg made for an older version: that folder is not used any more.
        let oldDecoded = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TuneMender/decoded", isDirectory: true)
        try? FileManager.default.removeItem(at: oldDecoded)
        // Before the first list is built: what the application supplies is in the folder.
        Self.installSupplied()
        reload()
        // The skin of the last launch is read behind the window; the reader takes it when it is up.
        loadClassicSkin()
    }

    /// Installs the supplied visualizations into the folder, once, before the first list is built.
    /// About a few megabytes on a first launch: a single pass over the folder, then never again
    /// unless a supplied file is newer.
    private static func installSupplied() {
        guard let source = shippedFolder else { return }
        let outcome = SuppliedFiles.install(from: source, into: addedFolder, ledger: ledger,
                                            fileExtension: SceneFile.fileExtension)
        for failure in outcome.failures { NSLog("TuneMender: %@", failure.message) }
    }

    /// The supplied files whose copy in the folder the user changed.
    static func changedSupplied() -> [String] {
        guard let source = shippedFolder else { return [] }
        return SuppliedFiles.changed(from: source, in: addedFolder, fileExtension: SceneFile.fileExtension)
    }

    /// Puts the supplied visualizations back. `replacingChanged` writes over the files the user
    /// changed; without it, only the missing ones come back.
    func restoreSupplied(replacingChanged: Bool) {
        guard let source = Self.shippedFolder else { return }
        let outcome = SuppliedFiles.restore(from: source, into: Self.addedFolder, ledger: Self.ledger,
                                            fileExtension: SceneFile.fileExtension,
                                            replacingChanged: replacingChanged)
        for failure in outcome.failures { NSLog("TuneMender: %@", failure.message) }
        reload()
    }

    /// Only a file of the folder may be changed or removed: the bundled bars stays whole.
    func isEditable(_ scene: SceneFile) -> Bool {
        scene.url.deletingLastPathComponent().standardizedFileURL.path == Self.addedFolder.standardizedFileURL.path
    }

    // MARK: The scenes

    /// Scenes offered: those found, less the hidden ones and those the graphics card refused.
    var offered: [SceneFile] { scenes.filter { !hidden.contains($0.id) && refused[$0.id] == nil } }

    func scene(_ id: String?) -> SceneFile? {
        let wanted = id ?? sceneID
        if wanted.hasPrefix(SceneImport.mark), let dropped = incoming?.candidates.first(where: { $0.id == wanted }) { return dropped.scene }
        return scenes.first { $0.id == wanted } ?? offered.first { $0.id == Visual.fallback } ?? offered.first
    }

    /// Reads the one folder again when a file of it changed. The bundled bars is read only when
    /// the folder holds no readable one.
    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Visual.addedFolder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        let mark = files.filter { $0.pathExtension.lowercased() == SceneFile.fileExtension }.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(url.path)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? 0)"
        }.sorted().joined(separator: "\n")
        guard mark != signature || scenes.isEmpty else { return }
        signature = mark
        let found = SceneFile.load(in: Visual.addedFolder, ledger: Visual.ledger, fallback: Visual.fallbackScene)
        scenes = found.scenes
        failures = found.failures
        refused = refused.filter { id, _ in found.scenes.contains { $0.id == id } }
        graphics.forget(keeping: found.scenes + (incoming?.candidates.map(\.scene) ?? []))
        for scene in found.scenes { graphics.prepare(scene) { [weak self] id, error in self?.compiled(id, error) } }
    }

    private func compiled(_ id: String, _ error: String?) {
        if refused[id] != error { refused[id] = error }
    }

    func watch(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        if watchers > 0, watcher == nil {
            reload()
            watcher = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.reload() }
            }
        } else if watchers == 0 {
            watcher?.invalidate()
            watcher = nil
        }
    }

    func restartNativeCycle() { cycled = Date() }

    func show(_ id: String) {
        guard scenes.contains(where: { $0.id == id }) else { return }
        if external.engine != .native { external.choose(.native) }
        sceneID = id
        cycled = Date()
        if let scene = scene(id) { say(scene.name) }
    }

    /// The next or the previous scene offered, or one at random.
    func step(_ direction: Int, random: Bool = false) {
        if external.engine != .native { external.step(direction, random: random); return }
        let list = offered
        guard list.count > 1 else { return }
        if random, let other = list.filter({ $0.id != sceneID }).randomElement() { show(other.id); return }
        let index = list.firstIndex { $0.id == sceneID } ?? 0
        show(list[(index + direction + list.count) % list.count].id)
    }

    /// A scene too heavy for this Mac leaves the stage.
    func setAside(_ id: String) {
        // Only the scene of the player is set aside: a panel with a scene of its own keeps it, drawn smaller.
        guard let scene = scenes.first(where: { $0.id == id }), id != Visual.fallback, id == sceneID else { return }
        sceneID = Visual.fallback
        say(L("“%@” is too heavy for this Mac: back to the bars.", scene.name), seconds: 6)
    }

    private func say(_ text: String, seconds: Double = 2.5) {
        notice = text
        noticeTicket += 1
        let asked = noticeTicket
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if asked == self.noticeTicket { self.notice = nil }
        }
    }

    // MARK: The stage

    private var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }

    private var clearedTitle = false
    private var left: NSObjectProtocol?

    /// `windowed` keeps the window as it is: for screen captures while developing.
    func setStage(_ on: Bool, windowed: Bool = false) {
        guard on != stage, !on || sounding else { return }
        stage = on
        picker = false
        if on {
            cycled = Date()
            // The toolbar would stay over the scene: it is put away for the time of the show.
            hidToolbar = window?.toolbar?.isVisible == true
            if hidToolbar { window?.toolbar?.isVisible = false }
            // So would the bar of the title, when the window is not in full screen.
            clearedTitle = window?.titlebarAppearsTransparent == false
            if clearedTitle { window?.titlebarAppearsTransparent = true; window?.titleVisibility = .hidden }
            // Leaving full screen by the green button or the menu ends the show with it.
            left = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.setStage(false) }
            }
            if !windowed, let window, !window.styleMask.contains(.fullScreen) {
                enteredFullScreen = true
                window.toggleFullScreen(nil)
            }
            // The screen stays lit while a scene is watched.
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Visualisation")
        } else {
            if enteredFullScreen, let window, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
            enteredFullScreen = false
            if hidToolbar { window?.toolbar?.isVisible = true }
            hidToolbar = false
            if clearedTitle { window?.titlebarAppearsTransparent = false; window?.titleVisibility = .visible }
            clearedTitle = false
            if let left { NotificationCenter.default.removeObserver(left) }
            left = nil
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            awake = nil
            NSCursor.setHiddenUntilMouseMoves(false)
        }
    }

    /// A key pressed in the main window, outside any text: true when it was for the visualisations.
    func key(_ characters: String, code: UInt16) -> Bool {
        guard player?.current != nil else { return false }
        if code == 53 {         // Escape
            if panelPicker != nil { showPanelPicker(nil); return true }
            if leaveFullUnderPointer() { return true }
            if picker { picker = false; cycled = Date() } else if stage { setStage(false) } else if expanded { expanded = false } else { return false }
            return true
        }
        switch characters.lowercased() {
        case "v":
            if stage { setStage(false) } else { expanded.toggle() }
            return true
        case "f":
            setStage(!stage)
            return true
        case "s" where stage || expanded:
            picker.toggle()
            return true
        default: break
        }
        if stage, !picker, code == 126 || code == 125 {         // up, down
            step(code == 126 ? -1 : 1)
            return true
        }
        // In the large player the list of tracks is on the page: the same arrows walk it.
        if expanded, !stage, !picker, code == 126 || code == 125 {
            if code == 126 { player?.previous() } else { player?.next() }
            return true
        }
        return false
    }

    // MARK: The track

    /// `reading` is the file the samples are read from when it is not the track's own; a piped
    /// track has none, and the analyser decodes it itself. `url` stays the identity of the track.
    func trackStarted(_ url: URL, data: Data?, reading: URL? = nil, server: ServerAudio? = nil) {
        external.discontinuity()
        outline = nil
        if let server { analyser.use(server) }
        else { listen(to: reading ?? url, data: data, identity: player?.current?.id ?? url) }
        if external.engine == .native {
            if stage || expanded || panelFollows || studioVisible, cycle == .track {
                step(1, random: shuffles)
            }
        } else { external.trackStarted() }
        panelsTrackStarted()
    }

    private func listen(to url: URL, data: Data?, identity: URL) {
        analyser.open(url, data: data, ffmpeg: AppModel.current?.converter?.ffmpeg, retro: player?.current?.retro, buckets: Visual.outlineSlices) { [weak self] shape in
            Task { @MainActor in
                guard let self, self.player?.current?.id == identity else { return }
                self.outline = shape.flatMap { $0.isEmpty ? nil : $0 }
            }
        }
    }

    func trackEnded() {
        external.discontinuity()
        analyser.close()
        outline = nil
        expanded = false
        // The booth took over: the panels and the stage go on with what it plays.
        if live?.onAir == true { return }
        setStage(false)
        closePanels()
    }

    // MARK: The instant

    private let spectrum = Spectrum(size: 2048)
    private var smoother = Spectrum.Smoother(count: Graphics.bands)
    private var beat = Spectrum.Beat()
    private var channels = Spectrum.Channels()
    private var levels = SIMD4<Float>(repeating: 0)       // level, bass, mid, treble
    private var flow: Float = 0
    private var shownWords = ["", ""]
    private var clock: Float = 0
    private var lastTick = CACurrentMediaTime()
    private var lastHistory = CACurrentMediaTime()
    private var coverCheck = 0
    private var shownCover: CGImage?

    /// Brings the textures and the numbers handed to the scenes up to date. Called by every view that
    /// draws; the work is done once a frame.
    func tick() -> Graphics.Uniforms {
        let now = CACurrentMediaTime()
        let elapsed = Float(min(0.1, now - lastTick))
        guard elapsed > 0.004 else { return graphics.uniforms }
        lastTick = now

        let onAir = live?.onAir == true
        let playing = onAir || player?.isPlaying == true
        var bands = [Float](repeating: 0, count: Graphics.bands)
        var left = [Float](repeating: 0, count: Graphics.waveLength), right = left
        var loud: Float = 0
        var heard: (left: [Float], right: [Float]) = ([], [])
        let snapshot: VisualPCM?
        if onAir, let live {
            let sound = live.heard(external.wantsAudio ? VisualPCM.needed(rate: BoothAudio.rate) : spectrum.size)
            snapshot = VisualPCM(left: sound.left, right: sound.right, rate: sound.rate, trailing: true)
        } else if playing, let player {
            snapshot = analyser.window(at: player.analysisPosition, count: spectrum.size, external: external.wantsAudio)
        } else { snapshot = nil }
        if external.wantsAudio { external.snapshot = snapshot ?? .silence }
        if playing, let window = snapshot?.native {
            let mono = zip(window.left, window.right).map { ($0 + $1) * 0.5 }
            bands = spectrum.bands(mono, sampleRate: window.rate, count: Graphics.bands)
            left = Array(window.left.prefix(Graphics.waveLength))
            right = Array(window.right.prefix(Graphics.waveLength))
            loud = Spectrum.loudness(mono)
            heard = (window.left, window.right)
        }
        smoother.update(bands, elapsed: elapsed)
        let values = smoother.values
        func mean(_ range: Range<Int>) -> Float { range.reduce(Float(0)) { $0 + values[$1] } / Float(range.count) }
        let third = Graphics.bands / 3
        let target = SIMD4<Float>(loud, mean(0..<third), mean(third..<2 * third), mean(2 * third..<Graphics.bands))
        let rise = min(1, elapsed * 18), fall = min(1, elapsed * 4)
        for index in 0..<4 { levels[index] += (target[index] - levels[index]) * (target[index] > levels[index] ? rise : fall) }
        beat.update(bass: mean(0..<max(1, third / 2)), elapsed: elapsed)
        channels.update(left: heard.left, right: heard.right, elapsed: elapsed)
        if playing {
            clock += elapsed
            flow += elapsed * (0.15 + levels[0] * 1.6)
        }

        let advance = now - lastHistory >= 1.0 / 30
        if advance { lastHistory = now }
        graphics.upload(values: values, peaks: smoother.peaks, left: left, right: right, advance: advance && playing)

        coverCheck += 1
        if coverCheck % 30 == 1 {
            let image = coverSource?()
            if image !== shownCover { shownCover = image; graphics.setCover(image) }
            let track = player?.current
            let title = track.map { $0.title.isEmpty ? $0.url.deletingPathExtension().lastPathComponent : $0.title } ?? ""
            let words = onAir ? [live?.words.title ?? "", live?.words.artist ?? ""] : [title, track?.artist ?? ""]
            if words != shownWords { shownWords = words; graphics.setWords(title: words[0], artist: words[1]) }
        }
        // Scenes follow one another in the large player as in full screen, but not while one is being chosen.
        if !panels.isEmpty, coverCheck % 30 == 2 { panelsTick(playing: playing) }
        if external.engine == .native, stage || expanded || panelFollows || studioVisible, playing, !picker, let interval = cycle.interval, Date().timeIntervalSince(cycled) >= interval { step(1, random: shuffles) }

        let where_ = onAir ? live?.clock : nil
        graphics.uniforms = Graphics.Uniforms(time: clock, position: Float(where_?.position ?? player?.currentTime ?? 0), duration: Float(where_?.duration ?? player?.playhead.duration ?? 0),
                                              playing: playing ? 1 : 0, level: levels[0], bass: levels[1], mid: levels[2], treble: levels[3],
                                              beat: beat.pulse, flow: flow, head: Float(graphics.head), coverThere: shownCover == nil ? 0 : 1,
                                              delta: playing ? elapsed : 0, left: channels.left, right: channels.right,
                                              peakLeft: channels.peakLeft, peakRight: channels.peakRight,
                                              resolution: .zero)
        return graphics.uniforms
    }

    // MARK: Scenes dropped on the app

    /// Takes the scenes and the archives among the files dropped, and shows them before adding any.
    /// False when there is none among them: the drop is for someone else.
    func offer(_ urls: [URL]) -> Bool {
        let mine = urls.filter(SceneImport.reads)
        guard !mine.isEmpty else { return false }
        offers.append(mine)
        showNextOffer()
        return true
    }

    func offerPresented(_ id: UUID) {
        if incoming?.id == id { presentedOffer = id }
    }

    func offerDismissed() {
        presentedOffer = nil
        showNextOffer()
    }

    private func showNextOffer() {
        guard incoming == nil, presentedOffer == nil, !offers.isEmpty else { return }
        AppModel.current?.revealForOpen(needsSheet: true)
        let mine = offers.removeFirst()
        OpenJournal.log("offer \(mine.map(\.path))")
        // Shown at once: a large archive takes a moment to read.
        let waiting = Incoming(candidates: [], failures: [], chosen: [], reading: mine.count == 1 ? mine[0].lastPathComponent : "…")
        incoming = waiting
        incomingRefused = [:]
        Task {
            let found = await Task.detached { SceneImport.gather(mine) }.value
            // Closed meanwhile, or another drop took its place.
            guard incoming?.id == waiting.id else { return }
            // What is already in place, to the letter, is shown but not ticked.
            let fresh = found.candidates.filter { dropped in !scenes.contains { $0.id == dropped.stem && $0.source == dropped.scene.source } }
            incoming?.candidates = found.candidates
            incoming?.failures = found.failures
            incoming?.chosen = Set(fresh.map(\.id))
            incoming?.reading = nil
            for dropped in found.candidates {
                graphics.prepare(dropped.scene) { id, error in
                    guard let error, self.incoming?.id == waiting.id, self.incoming?.candidates.contains(where: { $0.id == id }) == true else { return }
                    self.incomingRefused[id] = error
                    self.incoming?.chosen.remove(id)
                }
            }
        }
    }

    /// The scene in place that a dropped one would take the place of.
    /// A scene given another name is added beside the one in place, never over it.
    func replaced(by dropped: SceneImport.Candidate) -> SceneFile? { renamed(dropped) == nil ? SceneImport.place(of: dropped, among: scenes) : nil }

    /// The name typed for a dropped scene, when it is one and not the name it came with.
    func renamed(_ dropped: SceneImport.Candidate) -> String? {
        guard let typed = incoming?.names[dropped.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty, typed != dropped.scene.name else { return nil }
        return typed
    }

    /// Writes the scenes ticked into the folder of the user, and shows the first of them.
    func addIncoming() {
        guard let batch = incoming else { return }
        let folder = Visual.addedFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var first: String?
        let kept = batch.candidates.filter { batch.chosen.contains($0.id) && incomingRefused[$0.id] == nil }
        // Names of files no renamed scene may take: those of the scenes in place, and of the others added with it.
        var taken = Set(scenes.map { $0.id.lowercased() }).union(kept.filter { renamed($0) == nil }.map { $0.stem.lowercased() })
        for dropped in kept {
            // Capitals do not make another scene: the one in place gives the name of the file.
            var stem = replaced(by: dropped)?.id ?? dropped.stem, source = dropped.scene.source
            if let name = renamed(dropped) {
                // Its file is called after its new name, and its header says that name.
                stem = SceneImport.stem(for: name, else: dropped.stem, taken: taken)
                taken.insert(stem.lowercased())
                source = SceneImport.named(source, name)
            }
            do {
                try source.write(to: folder.appendingPathComponent(stem + "." + SceneFile.fileExtension), atomically: true, encoding: .utf8)
                if first == nil { first = stem }
            } catch { say(error.localizedDescription, seconds: 5) }
        }
        incoming = nil
        incomingRefused = [:]
        reload()
        if let first { hidden.remove(first); show(first) }
        showNextOffer()
    }

    func dropIncoming() {
        guard incoming != nil else { return }
        incoming = nil
        incomingRefused = [:]
        graphics.forget(keeping: scenes)
        showNextOffer()
    }

    // MARK: Files

    static func openFolder() {
        try? FileManager.default.createDirectory(at: addedFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(addedFolder)
    }

    /// Asks for an image file and puts it into a scene of the folder, after its code.
    func addImage(to scene: SceneFile) {
        guard isEditable(scene), scene.images.count < SceneFile.mostImages else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let chosen = panel.url, let read = try? Data(contentsOf: chosen),
              let data = Visual.fitted(read, room: SceneFile.mostPoints - scene.images.reduce(0, { $0 + $1.width * $1.height })) else { say(L("Cannot get this picture."), seconds: 4); return }
        // Called after its file, in plain letters, and unlike the pictures already there.
        let plain = chosen.deletingPathExtension().lastPathComponent.folding(options: [.diacriticInsensitive], locale: nil)
        var base = String(String(plain.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }).prefix(28))
        if base.allSatisfy({ $0 == "_" }) { base = "image" }
        var name = base, number = 1
        while scene.images.contains(where: { $0.name == name }) { number += 1; name = "\(base)_\(number)" }
        write(SceneFile.attaching(data, named: name, to: scene.source), to: scene)
    }

    func removeImage(_ name: String, from scene: SceneFile) {
        guard isEditable(scene) else { return }
        write(SceneFile.removing(image: name, from: scene.source), to: scene)
    }

    /// Writes the file of a scene where the user says: to keep it, or to hand it to someone.
    func saveCopy(of scene: SceneFile) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = scene.id + "." + SceneFile.fileExtension
        guard panel.runModal() == .OK, let place = panel.url else { return }
        do { try (try Data(contentsOf: scene.url)).write(to: place, options: .atomic) }
        catch { say(error.localizedDescription, seconds: 5) }
    }

    /// Takes a scene of the folder away: its file goes to the Trash, from where it can be put back.
    /// Restore brings a supplied one back; the bundled bars is never deleted.
    func delete(_ scene: SceneFile) {
        guard isEditable(scene) else { return }
        do {
            try FileManager.default.trashItem(at: scene.url, resultingItemURL: nil)
            hidden.remove(scene.id)
            reload()
        } catch { say(error.localizedDescription, seconds: 5) }
    }

    private func write(_ text: String, to scene: SceneFile) {
        do { try text.write(to: scene.url, atomically: true, encoding: .utf8); reload() }
        catch { say(error.localizedDescription, seconds: 5) }
    }

    /// An image file as a scene may carry it: as it is when it fits, else drawn smaller and written again.
    /// `room` is how many points the scene may still carry.
    static func fitted(_ data: Data, room: Int) -> Data? {
        guard let size = SceneFile.pixels(of: data), room >= 256 * 256 else { return nil }
        let points = size.width * size.height
        // A picture a camera marked as turned is written again upright: the graphics card reads no such mark.
        if data.count <= SceneFile.heaviestImage, max(size.width, size.height) <= SceneFile.widestImage, points <= room, !SceneFile.turned(data) { return data }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var side = min(SceneFile.widestImage, max(size.width, size.height))
        if points > room { side = min(side, Int(Double(max(size.width, size.height)) * (Double(room) / Double(points)).squareRoot())) }
        while side >= 256 {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceCreateThumbnailWithTransform: true]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let clear = ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
            let out = NSMutableData()
            if let destination = CGImageDestinationCreateWithData(out, (clear ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
                if CGImageDestinationFinalize(destination), out.length <= SceneFile.heaviestImage { return out as Data }
            }
            side = side * 3 / 4
        }
        return nil
    }

    /// Copies a scene into the folder of the user under a new name, ready to be changed, and shows it.
    func duplicate(_ scene: SceneFile) {
        let folder = Visual.addedFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var number = 1
        var copy = folder.appendingPathComponent("\(scene.id)-copy.\(SceneFile.fileExtension)")
        while FileManager.default.fileExists(atPath: copy.path) {
            number += 1
            copy = folder.appendingPathComponent("\(scene.id)-copy-\(number).\(SceneFile.fileExtension)")
        }
        let suffix = number == 1 ? " (copy)" : " (copy \(number))"
        let lines = scene.source.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("//"), trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("name:") else { return line }
            return "// name: " + scene.name + suffix
        }
        do {
            try lines.joined(separator: "\n").write(to: copy, atomically: true, encoding: .utf8)
            reload()
            NSWorkspace.shared.activateFileViewerSelecting([copy])
        } catch {
            say(error.localizedDescription, seconds: 5)
        }
    }

    /// The guide to writing a scene, shipped with the app, in French when the app speaks French.
    static func openGuide() {
        let french = (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("fr")
        let names = french ? ["visualizations.fr", "visualizations"] : ["visualizations"]
        for name in names {
            if let url = Bundle.main.resourceURL?.appendingPathComponent("docs/\(name).html"), FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.open(url)
                return
            }
        }
    }
}

/// What belongs to the graphics card: the compiled scenes and the textures that carry the music.
@MainActor
final class Graphics {
    struct Uniforms {
        var time: Float = 0
        var position: Float = 0
        var duration: Float = 0
        var playing: Float = 0
        var level: Float = 0
        var bass: Float = 0
        var mid: Float = 0
        var treble: Float = 0
        var beat: Float = 0
        var flow: Float = 0
        var head: Float = 0
        var coverThere: Float = 0
        var delta: Float = 0
        var left: Float = 0
        var right: Float = 0
        var peakLeft: Float = 0
        var peakRight: Float = 0
        var resolution: SIMD2<Float> = .zero
    }

    static let bands = 64
    static let waveLength = 1024
    static let historyRows = 128
    /// Scenes are drawn in this format, so that a trail fed back for minutes does not band.
    static let sceneFormat = MTLPixelFormat.rgba16Float

    let device: MTLDevice?
    let commands: MTLCommandQueue?
    var uniforms = Uniforms()
    private(set) var head = 0
    private(set) var spectrumTexture: MTLTexture?
    private(set) var waveTexture: MTLTexture?
    private(set) var historyTexture: MTLTexture?
    private(set) var coverTexture: MTLTexture?
    /// The title of the track and the name of who plays it, written by hand: two strips, one above the other.
    private(set) var wordsTexture: MTLTexture?
    static let wordsWidth = 2048, wordsHeight = 256
    private(set) var sampler: MTLSamplerState?
    private(set) var blit: MTLRenderPipelineState?
    /// A picture of nothing, handed to a scene for each picture it does not carry.
    private(set) var blankImage: MTLTexture?
    /// The pictures of the scenes shown lately, ready for the graphics card; nil while one is being made ready.
    private var pictures: [String: (source: String, textures: [MTLTexture?], used: Int, weight: Int)] = [:]
    private var picturesUsed = 0
    /// The memory the pictures kept at hand may take on the graphics card, in bytes.
    static let picturesBudget = 256 << 20
    private lazy var picturesQueue = device?.makeCommandQueue()

    /// The pictures a scene carries, in their order. They are made ready the first time the scene is
    /// drawn, away from the main thread, and those of a dozen scenes are kept at hand.
    func images(for scene: SceneFile) -> [MTLTexture?] {
        guard !scene.images.isEmpty else { return [] }
        picturesUsed += 1
        if let known = pictures[scene.id], known.source == scene.source {
            pictures[scene.id]?.used = picturesUsed
            return known.textures
        }
        // Kept at hand while they weigh little together on the card (four bytes a point, and a third more
        // for the smaller copies); past that, those shown longest ago go first. Each is weighed as it comes
        // in, a scene only offered like one in place.
        let weight = scene.images.reduce(0) { $0 + $1.width * $1.height * 16 / 3 }
        pictures[scene.id] = (scene.source, Array(repeating: nil, count: scene.images.count), picturesUsed, weight)
        var held = pictures.values.reduce(0) { $0 + $1.weight }
        while held > Graphics.picturesBudget, let oldest = pictures.filter({ $0.key != scene.id }).min(by: { $0.value.used < $1.value.used }) {
            held -= oldest.value.weight
            pictures[oldest.key] = nil
        }
        let id = scene.id, source = scene.source
        for (number, picture) in scene.images.enumerated() {
            guard let device, let queue = picturesQueue else { break }
            nonisolated(unsafe) let card = device, line = queue
            DispatchQueue.global(qos: .userInitiated).async {
                nonisolated(unsafe) let made = picture.texture(on: card, with: line)
                Task { @MainActor in
                    guard let made, self.pictures[id]?.source == source else { return }
                    self.pictures[id]?.textures[number] = made
                }
            }
        }
        return pictures[scene.id]?.textures ?? []
    }

    private enum Compiled { case pending, ready(MTLRenderPipelineState), refused }
    private var compiled: [String: (source: String, state: Compiled)] = [:]

    init() {
        device = MTLCreateSystemDefaultDevice()
        commands = device?.makeCommandQueue()
        guard let device else { return }
        func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.usage = .shaderRead
            return device.makeTexture(descriptor: descriptor)
        }
        spectrumTexture = texture(.r32Float, Graphics.bands, 2)
        waveTexture = texture(.rg32Float, Graphics.waveLength, 1)
        historyTexture = texture(.r32Float, Graphics.bands, Graphics.historyRows)
        coverTexture = texture(.rgba8Unorm, 1, 1)
        blankImage = texture(.rgba8Unorm, 1, 1)
        blankImage?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 4), bytesPerRow: 4)
        wordsTexture = texture(.r8Unorm, Graphics.wordsWidth, Graphics.wordsHeight * 3)
        setWords(title: "", artist: "")
        let zeros = [Float](repeating: 0, count: Graphics.bands * Graphics.historyRows)
        historyTexture?.replace(region: MTLRegionMake2D(0, 0, Graphics.bands, Graphics.historyRows), mipmapLevel: 0, withBytes: zeros, bytesPerRow: Graphics.bands * 4)
        let look = MTLSamplerDescriptor()
        look.minFilter = .linear; look.magFilter = .linear
        look.sAddressMode = .clampToEdge; look.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: look)
        if let library = try? device.makeLibrary(source: Graphics.blitSource, options: nil) {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "blit_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "blit_fragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            blit = try? device.makeRenderPipelineState(descriptor: descriptor)
        }
    }

    /// Copies a finished scene to the screen, mixed with the last picture of the scene it replaces.
    private static let blitSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct BlitVertex { float4 position [[position]]; float2 uv; };
    vertex BlitVertex blit_vertex(uint id [[vertex_id]]) {
        float2 corner = float2(float((id << 1) & 2), float(id & 2));
        BlitVertex out;
        out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(corner.x, 1.0 - corner.y);
        return out;
    }
    fragment float4 blit_fragment(BlitVertex in [[stage_in]], constant float &mixing [[buffer(0)]],
                                  texture2d<float> now [[texture(0)]], texture2d<float> before [[texture(1)]], sampler s [[sampler(0)]]) {
        float3 a = clamp(now.sample(s, in.uv).rgb, 0.0, 1.0);
        float3 b = clamp(before.sample(s, in.uv).rgb, 0.0, 1.0);
        return float4(mix(b, a, mixing), 1.0);
    }
    """

    func pipeline(for scene: SceneFile) -> MTLRenderPipelineState? {
        if case .ready(let state)? = compiled[scene.id]?.state, compiled[scene.id]?.source == scene.source { return state }
        return nil
    }

    func forget(keeping scenes: [SceneFile]) {
        compiled = compiled.filter { id, entry in scenes.contains { $0.id == id && $0.source == entry.source } }
    }

    /// Compiles a scene off the main thread; `done` receives nil, or the words of the compiler.
    func prepare(_ scene: SceneFile, done: @escaping @MainActor (String, String?) -> Void) {
        guard let device else { done(scene.id, L("This Mac has no graphics card that can draw the visualizations.")); return }
        if let entry = compiled[scene.id], entry.source == scene.source { return }
        compiled[scene.id] = (scene.source, .pending)
        let id = scene.id, source = scene.source, format = Graphics.sceneFormat
        // The pipeline is not built inside the answer of the compiler: that answer comes on the
        // compiler's own queue, and building there while the main thread also waits for the
        // compiler locks both for good.
        let building = Graphics.building
        device.makeLibrary(source: scene.metalSource, options: nil) { library, error in
            let failure = error?.localizedDescription
            building.async {
                var state: MTLRenderPipelineState?
                var words: String?
                if let library, let vertex = library.makeFunction(name: "tm_vertex"), let fragment = library.makeFunction(name: "tm_fragment") {
                    let descriptor = MTLRenderPipelineDescriptor()
                    descriptor.vertexFunction = vertex
                    descriptor.fragmentFunction = fragment
                    descriptor.colorAttachments[0].pixelFormat = format
                    do { state = try device.makeRenderPipelineState(descriptor: descriptor) } catch { words = error.localizedDescription }
                } else {
                    words = Graphics.readable(failure ?? "")
                }
                let result = state, said = words
                Task { @MainActor in
                    guard self.compiled[id]?.source == source else { return }
                    if let result { self.compiled[id] = (source, .ready(result)) } else { self.compiled[id] = (source, .refused) }
                    done(id, result == nil ? (said ?? "") : nil)
                }
            }
        }
    }

    private nonisolated static let building = DispatchQueue(label: "tunemender.scenes", qos: .userInitiated)

    /// The compiler's message, without what it says of our own wrapping.
    nonisolated static func readable(_ text: String) -> String {
        text.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "program_source:", with: L("line") + " ") }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .prefix(6).joined(separator: "\n")
    }

    func upload(values: [Float], peaks: [Float], left: [Float], right: [Float], advance: Bool) {
        var rows = values + peaks
        spectrumTexture?.replace(region: MTLRegionMake2D(0, 0, Graphics.bands, 2), mipmapLevel: 0, withBytes: &rows, bytesPerRow: Graphics.bands * 4)
        var pairs = [Float](repeating: 0, count: Graphics.waveLength * 2)
        for index in 0..<min(Graphics.waveLength, left.count, right.count) {
            pairs[index * 2] = left[index]
            pairs[index * 2 + 1] = right[index]
        }
        waveTexture?.replace(region: MTLRegionMake2D(0, 0, Graphics.waveLength, 1), mipmapLevel: 0, withBytes: &pairs, bytesPerRow: Graphics.waveLength * 8)
        if advance { head = (head + 1) % Graphics.historyRows }
        var row = values
        historyTexture?.replace(region: MTLRegionMake2D(0, head, Graphics.bands, 1), mipmapLevel: 0, withBytes: &row, bytesPerRow: Graphics.bands * 4)
    }

    /// Writes the two names in a hand, each in the middle of its strip, as large as fits.
    func setWords(title: String, artist: String) {
        let width = Graphics.wordsWidth, strip = Graphics.wordsHeight, height = strip * 3
        var bytes = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            // Three strips, from the top: the title and the artist written by hand, then the title in printed capitals.
            for (index, text) in [title, artist, title.uppercased()].enumerated() where !text.isEmpty {
                let written: (String, CGFloat) -> NSAttributedString = index == 2 ? Graphics.printed : Graphics.written
                var size = CGFloat(strip) * (index == 2 ? 0.50 : 0.62)
                var line = CTLineCreateWithAttributedString(written(text, size))
                let wide = CTLineGetTypographicBounds(line, nil, nil, nil)
                if wide > Double(width - 40) {
                    size *= max(0.45, CGFloat(Double(width - 40) / wide))
                    line = CTLineCreateWithAttributedString(written(text, size))
                    // Still too long: the end is cut, with three dots.
                    if CTLineGetTypographicBounds(line, nil, nil, nil) > Double(width - 40) {
                        let dots = CTLineCreateWithAttributedString(written("…", size))
                        line = CTLineCreateTruncatedLine(line, Double(width - 40), .end, dots) ?? line
                    }
                }
                // The first row of the bytes is the top of the picture: the title goes in the upper strip.
                let across = (Double(width) - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2
                context.textPosition = CGPoint(x: max(20, across), y: CGFloat((2 - index) * strip) + CGFloat(strip) * 0.30)
                CTLineDraw(line, context)
            }
        }
        wordsTexture?.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width)
    }

    /// Capitals as they are printed on the front of a machine: heavy, slanted, set a little apart.
    private static func printed(_ text: String, size: CGFloat) -> NSAttributedString {
        let name = ["HelveticaNeue-BoldItalic", "Helvetica-BoldOblique", "HelveticaNeue-CondensedBlack"].first { NSFont(name: $0, size: size) != nil }
        let font = name.flatMap { NSFont(name: $0, size: size) } ?? NSFont.boldSystemFont(ofSize: size)
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white, .kern: size * 0.06])
    }

    private static func written(_ text: String, size: CGFloat) -> NSAttributedString {
        // A hand that every Mac has; the next ones stand in if it is ever missing.
        let name = ["BradleyHandITCTT-Bold", "Noteworthy-Bold", "MarkerFelt-Thin"].first { NSFont(name: $0, size: size) != nil }
        let font = name.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
    }

    func setCover(_ image: CGImage?) {
        guard let device, let image else { return }
        let loader = MTKTextureLoader(device: device)
        if let texture = try? loader.newTexture(cgImage: image, options: [.SRGB: false, .generateMipmaps: false]) { coverTexture = texture }
    }
}

/// Draws one scene in one view, at the pace of the screen.
@MainActor
final class SceneRenderer: NSObject, MTKViewDelegate {
    private let visual: Visual
    /// The scene of this view; nil follows the one chosen.
    var fixed: String? {
        didSet {
            // A cut discards the old picture and both feedback textures, even while paused.
            if !fades, oldValue != fixed {
                targets.removeAll()
                before = nil
                shown = nil
            }
        }
    }
    var fades = true
    /// Whether a fixed scene runs on the clock of the music, as the scene of the player does, and
    /// not on one of its own: two panels that show the same scene are then in step.
    var sharesClock = false
    /// A thumbnail: drawn on few points, so that a grid of them leaves the graphics card to the screens.
    var small = false
    /// Whether this view watches how long the scene takes, and sets a heavy one aside.
    var guarded = false
    /// Told once, when the first picture of this view has gone to the screen.
    var presented: (() -> Void)?
    private var untimed = 0

    private var targets: [MTLTexture] = []
    private var drawnAt = CACurrentMediaTime()
    private var before: MTLTexture?
    private var current = 0
    private var shown: String?
    private var fadeStart = CACurrentMediaTime() - 10
    private var scale: Double = 1
    private var slowFrames = 0
    private var slowTime: Double = 0
    /// Which scene at which size of view the scale in force was worked out for.
    private var measuredFor = ""
    /// The scale each scene was found to need at each size of view, so that a heavy scene is not
    /// slow again every time it comes back.
    private static var learned: [String: Double] = [:]
    private let began = CACurrentMediaTime()

    /// Scenes are drawn on at most this many points, then stretched: enough for a 6K screen at its
    /// own definition, so that fine lines stay sharp on it.
    static let budget: Double = 6016 * 3384

    init(visual: Visual) { self.visual = visual }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render(view) }
    }

    private func texture(_ device: MTLDevice, _ width: Int, _ height: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Graphics.sceneFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    private func clear(_ texture: MTLTexture, _ buffer: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
    }

    private func render(_ view: MTKView) {
        let scene = visual.scene(fixed)
        // The list can change between SwiftUI updates. Never draw the fallback under a stale name.
        if !fades, let fixed, scene?.id != fixed || visual.refused[fixed] != nil { return }
        let graphics = visual.graphics
        guard let device = graphics.device, let buffer = graphics.commands?.makeCommandBuffer(),
              let drawable = view.currentDrawable, let screen = view.currentRenderPassDescriptor else { return }
        #if DEBUG
        Measure.shared.frame(self, preview: !fades)
        #endif
        var uniforms = visual.tick()

        // The size the scene is drawn at: that of the view, within the budget, smaller when the scene is slow.
        let size = view.drawableSize
        let key = "\(scene?.id ?? "")/\(Int(size.width))x\(Int(size.height))"
        if key != measuredFor {
            measuredFor = key
            scale = SceneRenderer.learned[key] ?? 1
            slowFrames = 0; slowTime = 0
        }
        let fit = min(1, ((small ? 480 * 270 : SceneRenderer.budget) / max(1, Double(size.width * size.height))).squareRoot()) * scale
        let width = max(16, Int(Double(size.width) * fit)), height = max(16, Int(Double(size.height) * fit))
        if targets.count != 2 || targets[0].width != width || targets[0].height != height {
            targets = [texture(device, width, height), texture(device, width, height)].compactMap { $0 }
            before = texture(device, width, height)
            guard targets.count == 2, let before else { return }
            targets.forEach { clear($0, buffer) }
            clear(before, buffer)
            shown = scene?.id
        }
        guard var before else { return }

        // Another scene: the last picture of the old one stays under the new one while it fades in.
        if scene?.id != shown {
            // The textures change roles; nothing is copied (a copy makes the driver build a
            // program of its own, on this thread, the first time).
            let last = targets[current]
            targets[current] = before
            before = last
            self.before = last
            targets.forEach { clear($0, buffer) }
            shown = scene?.id
            fadeStart = CACurrentMediaTime()
        }

        let target = targets[1 - current], previous = targets[current]
        var sceneEncoded = false, drewScene = false
        if let scene, let pipeline = graphics.pipeline(for: scene) {
            uniforms.resolution = SIMD2(Float(width), Float(height))
            let ownClock = !(fixed == nil || sharesClock), instant = CACurrentMediaTime()
            uniforms.time = ownClock ? Float(instant - began) : uniforms.time
            // A scene on a clock of its own counts its own time between two pictures.
            if ownClock { uniforms.delta = Float(min(0.1, max(0, instant - drawnAt))) }
            drawnAt = instant
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            if let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) {
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Graphics.Uniforms>.stride, index: 0)
                encoder.setFragmentTexture(graphics.spectrumTexture, index: 0)
                encoder.setFragmentTexture(graphics.waveTexture, index: 1)
                encoder.setFragmentTexture(graphics.historyTexture, index: 2)
                encoder.setFragmentTexture(graphics.coverTexture, index: 3)
                encoder.setFragmentTexture(previous, index: 4)
                encoder.setFragmentTexture(graphics.wordsTexture, index: 5)
                let carried = graphics.images(for: scene)
                for number in 0..<SceneFile.mostImages {
                    encoder.setFragmentTexture((number < carried.count ? carried[number] : nil) ?? graphics.blankImage, index: 6 + number)
                }
                encoder.setFragmentSamplerState(graphics.sampler, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
                sceneEncoded = true
            }
            current = 1 - current
        } else {
            clear(target, buffer)
            current = 1 - current
        }

        if let blit = graphics.blit, let encoder = buffer.makeRenderCommandEncoder(descriptor: screen) {
            var mixing: Float = fades ? Float(min(1, max(0, (CACurrentMediaTime() - fadeStart) / 0.8))) : 1
            encoder.setRenderPipelineState(blit)
            encoder.setFragmentBytes(&mixing, length: MemoryLayout<Float>.stride, index: 0)
            encoder.setFragmentTexture(targets[current], index: 0)
            encoder.setFragmentTexture(before, index: 1)
            encoder.setFragmentSamplerState(graphics.sampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            drewScene = sceneEncoded
        }

        #if DEBUG
        if !guarded { buffer.addCompletedHandler { done in Measure.shared.drawn(done.gpuEndTime - done.gpuStartTime) } }
        #endif
        if guarded, let id = scene?.id {
            buffer.addCompletedHandler { [weak self] done in
                let seconds = done.gpuEndTime - done.gpuStartTime
                #if DEBUG
                Measure.shared.drawn(seconds)
                #endif
                Task { @MainActor in self?.measured(seconds, scene: id) }
            }
        }
        // Told when a picture of the scene, not a cleared one, is really on screen.
        // A drawable the system skipped says a time of zero: each one is asked until one answers. A view taken away
        // has dropped `presented` meanwhile, and tells nothing.
        if drewScene, presented != nil {
            drawable.addPresentedHandler { [weak self] shown in
                let time = shown.presentedTime
                Task { @MainActor in
                    guard let self else { return }
                    // Some windows never get a time, one covered by another for instance: the third picture
                    // sent without one is taken as shown, so that the bars do not stay for ever.
                    if time <= 0 { self.untimed += 1 }
                    if time > 0 || self.untimed >= 3, let told = self.presented { self.presented = nil; told() }
                }
            }
        }
        buffer.present(drawable)
        buffer.commit()
    }

    /// A third of a second of pictures that each take most of a frame's time: the scene is drawn
    /// smaller at once, by as much as the time measured says it needs, down to four tenths; a scene
    /// still slow at that size is set aside. A picture's time goes with its number of points.
    private func measured(_ seconds: Double, scene id: String) {
        guard id == shown else { return }
        if seconds > 0.0125 { slowFrames += 1; slowTime += seconds } else { slowFrames = max(0, slowFrames - 2); if slowFrames == 0 { slowTime = 0 } }
        guard slowFrames >= 20 else { return }
        let usual = slowTime / Double(slowFrames)
        slowFrames = 0; slowTime = 0
        if scale > 0.4 {
            scale = max(0.4, scale * min(0.9, (0.010 / usual).squareRoot()))
            SceneRenderer.learned[measuredFor] = scale
        } else {
            visual.setAside(id)
        }
    }
}

/// The view a scene is drawn in. One made while its sheet is still opening gets its size and its window
/// late, and would stay undrawn: it takes the size it is given each time it is laid out, and starts
/// drawing when it reaches a window.
final class SceneSurface: MTKView {
    /// A held surface keeps its last picture and draws nothing more.
    var held = false

    override func layout() {
        super.layout()
        let size = convertToBacking(bounds).size
        if size.width >= 1, size.height >= 1, drawableSize != size { drawableSize = size }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        isPaused = held
        needsLayout = true
        needsDisplay = true
    }
}

/// A scene, drawn by the graphics card.
struct SceneView: NSViewRepresentable {
    @EnvironmentObject var visual: Visual
    /// nil shows the scene chosen.
    var scene: String?
    var framesPerSecond = 60
    var guarded = false
    var sharesClock = false
    var small = false
    /// A paused scene keeps its last picture and leaves the graphics card alone.
    var paused = false
    var fades = true
    /// Called once the view has shown a first picture.
    var firstFrame: (() -> Void)?

    func makeCoordinator() -> SceneRenderer { SceneRenderer(visual: visual) }

    func makeNSView(context: Context) -> MTKView {
        let view = SceneSurface(frame: .zero, device: visual.graphics.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = framesPerSecond
        view.delegate = context.coordinator
        view.held = paused
        view.isPaused = paused
        context.coordinator.fades = fades
        context.coordinator.fixed = scene
        context.coordinator.guarded = guarded
        context.coordinator.sharesClock = sharesClock
        context.coordinator.small = small
        context.coordinator.presented = firstFrame
        return view
    }

    static func dismantleNSView(_ view: MTKView, coordinator: SceneRenderer) {
        view.isPaused = true
        coordinator.presented = nil
    }

    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.fades = fades
        context.coordinator.fixed = scene
        context.coordinator.guarded = guarded
        context.coordinator.sharesClock = sharesClock
        context.coordinator.small = small
        view.preferredFramesPerSecond = framesPerSecond
        (view as? SceneSurface)?.held = paused
        view.isPaused = paused
    }
}

// MARK: - Changes to the Classic skins

extension Visual {
    func useClassicSkin(_ id: String) {
        if classicSkin != id {
            classicSkin = id
        } else if !id.isEmpty, loadedClassicID != id, classicLoadAnswered >= classicLoad {
            loadClassicSkin()
        }
    }

    func answerClassicOffer(_ id: UUID, use: Bool) {
        guard let offer = classicImported, offer.id == id else { return }
        classicImported = nil
        if use, classicStore.items().contains(where: { $0.id == offer.skinID }) {
            useClassicSkin(offer.skinID)
        }
    }

    /// The caller presents errors in its own window, keeping the settings and solo player separate.
    func renameClassicSkin(_ id: String, to name: String) -> String? {
        guard !classicImporting else { return L("A job is running") }
        do {
            try renameStoredSkin(id, to: name)
            return nil
        } catch ClassicSkinStoreError.nameTaken {
            return L("This name is already used by another skin.")
        } catch ClassicSkinStoreError.badName {
            return L("Enter a skin name.")
        } catch {
            return L("The skin could not be renamed.")
        }
    }

    private func renameStoredSkin(_ id: String, to name: String) throws {
        try classicStore.rename(id, to: name)
        classicItems = classicStore.items()
        if classicImported?.skinID == id { classicImported?.name = ClassicSkinStore.normalizedName(name) }
    }

    func removeClassicSkin(_ id: String) -> String? {
        guard !classicImporting else { return L("A job is running") }
        do {
            try removeStoredSkin(id)
            return nil
        } catch {
            return L("The skin could not be removed.")
        }
    }

    private func removeStoredSkin(_ id: String) throws {
        do { try classicStore.remove(id) }
        catch ClassicSkinStoreError.nameLeft { /* Only the harmless sidecar remains. */ }
        if classicSkin == id { useClassicSkin("") }
        if classicImported?.skinID == id { classicImported = nil }
        classicThumbnails[id] = nil
        classicItems = classicStore.items()
    }

    func classicThumbnail(_ id: String) async -> CGImage? {
        if let image = classicThumbnails[id] { return image }
        let store = classicStore
        let image = await Task.detached(priority: .utility) { () -> CGImage? in
            guard let skin = id == Visual.builtInClassicID ? ClassicSkin.builtIn
                    : try? store.load(id).withStandIns() else { return nil }
            return ClassicSkinSettings.idlePicture1x(skin)
        }.value
        guard let image, id == Self.builtInClassicID || classicItems.contains(where: { $0.id == id })
        else { return nil }
        if classicThumbnails.count >= 200, let first = classicThumbnails.keys.first {
            classicThumbnails.removeValue(forKey: first)
        }
        classicThumbnails[id] = image
        return image
    }

    func importClassicPack(_ url: URL) {
        guard !classicImporting else { return }
        classicImporting = true
        let store = classicStore
        Task {
            do {
                let pack = try await Task.detached(priority: .userInitiated) {
                    try ClassicSkinPack(url: url, installed: store.items())
                }.value
                if confirmClassicPack(pack) {
                    try await Task.detached(priority: .userInitiated) { try store.importPack(pack) }.value
                }
            } catch { skinAlert(classicSkinImportMessage(error)) }
            classicItems = store.items()
            await drainClassicImports()
        }
    }

    /// Only the drain starts work. A modal question can spin the run loop and enqueue more batches.
    func importClassicSkins(_ urls: [URL], mode: ClassicImportMode,
                            refusal: ((String) -> Void)? = nil,
                            completion: ((Result<ClassicImportResult, Error>) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        classicRequests.append(ClassicImportRequest(urls: urls, mode: mode, refusal: refusal, completion: completion))
        guard !classicImporting else { return }
        classicImporting = true
        Task { await drainClassicImports() }
    }

    private func drainClassicImports() async {
        while !classicRequests.isEmpty {
            await resolve(classicRequests.removeFirst())
        }
        classicImporting = false
    }

    private enum ImportProblem: Error { case rename, remove }

    private func resolve(_ request: ClassicImportRequest) async {
        let store = classicStore
        var offer: ClassicSkinOffer?
        for url in request.urls {
            do {
                let imported = try await Task.detached(priority: .userInitiated) {
                    try store.importSkin(from: url)
                }.value
                let item = imported.item
                let matches = imported.alreadyPresent ? [] : store.others(named: item.name, besides: item.id)
                var replacing: String?
                var name = item.name
                if !matches.isEmpty {
                    switch clashChoice(item.name, mode: request.mode, canReplace: matches.count == 1) {
                    case .cancel:
                        do { try removeStoredSkin(item.id) }
                        catch { throw ImportProblem.remove }
                        request.completion?(.failure(CancellationError()))
                        continue
                    case .both:
                        name = try keepBoth(item)
                    case .replace:
                        replacing = matches[0].id
                    }
                }
                classicItems = store.items()
                if request.mode == .offer {
                    offer = ClassicSkinOffer(skinID: item.id, name: name, report: imported.report)
                    continue
                }

                useClassicSkin(item.id)
                let ticket = classicLoad
                request.completion?(.success(ClassicImportResult(id: item.id, report: imported.report, ticket: ticket)))
                // The debug script owns its 30-second wait. A replacement always needs a verdict
                // before either file can be removed or the next import can start.
                if request.mode == .useNow || replacing != nil {
                    if classicLoadAnswered < ticket {
                        await withCheckedContinuation { classicLoadWaiter = $0 }
                    }
                    if let replacing {
                        finishReplacement(item, of: replacing, ticket: ticket, mode: request.mode)
                    } else if classicLoad == ticket, loadedClassicID != item.id {
                        skinAlert(classicProblem ?? L("This file could not be read as a Classic skin."))
                    }
                }
            } catch {
                classicItems = store.items()
                let message: String
                switch error {
                case ImportProblem.rename: message = L("The skin could not be renamed.")
                case ImportProblem.remove: message = L("The skin could not be removed.")
                default: message = classicSkinImportMessage(error)
                }
                switch request.mode {
                case .debug: request.completion?(.failure(error))
                case .useNow: skinAlert(message)
                case .offer:
                    if let refusal = request.refusal { refusal(message) }
                    else { classicProblem = message }
                }
            }
        }
        if let offer { classicImported = offer }
        if request.mode == .offer, request.refusal == nil { openClassicSettings() }
    }

    private func keepBoth(_ item: ClassicSkinStore.Item) throws -> String {
        let name = classicStore.uniqueName(item.name, besides: item.id)
        do { try renameStoredSkin(item.id, to: name) }
        catch { throw ImportProblem.rename }
        return name
    }

    private func finishReplacement(_ item: ClassicSkinStore.Item, of old: String, ticket: Int,
                                   mode: ClassicImportMode) {
        var message = L("The skin could not be replaced.")
        if classicLoad == ticket, classicLoadAnswered == ticket, loadedClassicID == item.id {
            do {
                try removeStoredSkin(old)
                return
            } catch {
                message = L("The skin could not be removed.")
            }
        }
        do { _ = try keepBoth(item) }
        catch { message += "\n" + L("The skin could not be renamed.") }
        if mode == .useNow { skinAlert(message) }
    }

    private enum ClashChoice { case replace, both, cancel }

    private func clashChoice(_ name: String, mode: ClassicImportMode, canReplace: Bool) -> ClashChoice {
        if mode == .offer { return .both }
        #if DEBUG
        switch ProcessInfo.processInfo.environment["TUNEMENDER_SKIN_CLASH"] {
        case "replace": return canReplace ? .replace : .both
        case "both": return .both
        case "cancel": return .cancel
        default: break
        }
        #endif
        if mode == .debug { return .both }
        let alert = NSAlert()
        alert.messageText = L("A skin named “%@” is already there.", name)
        if canReplace { alert.addButton(withTitle: L("Replace")) }
        alert.addButton(withTitle: L("Keep both"))
        alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: return canReplace ? .replace : .both
        case .alertSecondButtonReturn where canReplace: return .both
        default: return .cancel
        }
    }

    func skinAlert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: L("OK"))
        alert.runModal()
    }
}
