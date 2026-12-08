import SwiftUI
import AVFoundation
import CoreAudio
import TuneMenderCore

// MARK: - The shape of a track

/// What a track looks like, a hundred and fifty times a second: how loud, and how much of it is low,
/// middle and high, to colour it. Written by the thread that decodes, read by the views.
final class WaveData: @unchecked Sendable {
    static let perSecond = 150.0
    private let lock = NSLock()
    private var loud: [UInt8] = [], low: [UInt8] = [], mid: [UInt8] = [], high: [UInt8] = []

    var count: Int { lock.withLock { loud.count } }

    func append(loud newLoud: [UInt8], low newLow: [UInt8], mid newMid: [UInt8], high newHigh: [UInt8]) {
        lock.withLock { loud += newLoud; low += newLow; mid += newMid; high += newHigh }
    }

    struct Slice { var loud: [UInt8], low: [UInt8], mid: [UInt8], high: [UInt8] }

    /// `count` slots from `start`; those before the track or not read yet are silent.
    func slice(from start: Int, count wanted: Int) -> Slice {
        lock.withLock {
            var result = Slice(loud: .init(repeating: 0, count: wanted), low: .init(repeating: 0, count: wanted),
                               mid: .init(repeating: 0, count: wanted), high: .init(repeating: 0, count: wanted))
            let from = max(0, start), to = min(loud.count, start + wanted)
            guard from < to else { return result }
            for index in from..<to {
                let slot = index - start
                result.loud[slot] = loud[index]; result.low[slot] = low[index]; result.mid[slot] = mid[index]; result.high[slot] = high[index]
            }
            return result
        }
    }

    /// The whole track in `columns` slots, each the loudest of what it covers.
    func overview(columns: Int, total: Int) -> Slice {
        lock.withLock {
            var result = Slice(loud: .init(repeating: 0, count: columns), low: .init(repeating: 0, count: columns),
                               mid: .init(repeating: 0, count: columns), high: .init(repeating: 0, count: columns))
            let all = max(total, loud.count, 1)
            for index in loud.indices {
                let slot = min(columns - 1, index * columns / all)
                result.loud[slot] = max(result.loud[slot], loud[index]); result.low[slot] = max(result.low[slot], low[index])
                result.mid[slot] = max(result.mid[slot], mid[index]); result.high[slot] = max(result.high[slot], high[index])
            }
            return result
        }
    }
}

/// The tempo of the tracks already listened to, kept in the app's own folder: a track is analysed once.
enum BeatCache {
    private static var file: URL { LibraryIndex.supportDirectory.appendingPathComponent("beats.json") }
    private static let lock = NSLock()
    private static var loaded: [String: BeatGrid]?

    private static func all() -> [String: BeatGrid] {
        if let loaded { return loaded }
        let read = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: BeatGrid].self, from: $0) } ?? [:]
        loaded = read
        return read
    }

    static func key(_ track: LibraryTrack) -> String { "\(track.path)|\(track.size)|\(Int(track.modified))" }

    static func grid(for key: String) -> BeatGrid? { lock.withLock { all()[key] } }

    private static var writing = false

    /// Kept in memory at once; the file is written a moment later, once for all that came meanwhile.
    /// Grows with every tempo kept: what is sorted by tempo knows when to sort again.
    private static var kept = 0
    static var revision: Int { lock.withLock { kept } }
    /// Tracks in which no beat was found, for as long as the app runs: they are not tried again and again.
    private static var none: Set<String> = []
    static func hopeless(_ key: String) -> Bool { lock.withLock { none.contains(key) } }
    static func giveUp(_ key: String) { lock.withLock { _ = none.insert(key) } }

    /// One write at a time, in the order they were asked for.
    private static let writer = DispatchQueue(label: "beats.write")
    private static var dirty = false

    private static func write() {
        let grids: [String: BeatGrid]? = lock.withLock { dirty ? { dirty = false; return all() }() : nil }
        guard let grids else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(grids).write(to: file, options: .atomic)
    }

    /// Writes at once what was waiting to be written, after any write under way: called as the app quits.
    static func flush() { writer.sync { write() } }

    /// Kept in memory at once; the file is written a moment later, once for all that came meanwhile.
    static func keep(_ grid: BeatGrid, for key: String) {
        let schedule: Bool = lock.withLock {
            var grids = all()
            grids[key] = grid
            loaded = grids
            kept += 1
            dirty = true
            if writing { return false }
            writing = true
            return true
        }
        guard schedule else { return }
        writer.asyncAfter(deadline: .now() + 1.5) {
            lock.withLock { writing = false }
            write()
        }
    }
}

// MARK: - Sound cards

/// The sound outputs and inputs of the Mac.
struct AudioDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let outputs: Int
    let inputs: Int
    /// Wireless: its sound comes late, too late to beat-match by ear.
    let wireless: Bool

    static func all() -> [AudioDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let uid = text(id, kAudioDevicePropertyDeviceUID), let name = text(id, kAudioObjectPropertyName) else { return nil }
            var transport: UInt32 = 0, transportSize = UInt32(MemoryLayout<UInt32>.size)
            var where_ = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(id, &where_, 0, nil, &transportSize, &transport)
            // Virtual devices are other apps' plumbing, not somewhere to listen.
            if transport == kAudioDeviceTransportTypeVirtual { return nil }
            // Nor is the passing device the system makes for itself while wireless headphones settle in.
            if uid.hasPrefix("CADefaultDeviceAggregate") || name.hasPrefix("CADefaultDeviceAggregate") { return nil }
            return AudioDevice(id: id, uid: uid, name: name, outputs: channels(id, kAudioObjectPropertyScopeOutput), inputs: channels(id, kAudioObjectPropertyScopeInput),
                               wireless: transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE || transport == kAudioDeviceTransportTypeAirPlay)
        }
    }

    private static func text(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func channels(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static var defaultOutput: AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }
}

// MARK: - The sound card side

/// Runs the mixer on the sound cards: the room on one output, the headphones on another, the
/// microphone from an input.
final class BoothAudio: @unchecked Sendable {
    let engine: MixEngine
    static let rate = 48_000.0
    private var main: AVAudioEngine?
    private var phones: AVAudioEngine?
    private var voice: AVAudioEngine?
    private let cueRing = SoundRing(capacity: 32_768)
    private let cueLeft: UnsafeMutablePointer<Float>, cueRight: UnsafeMutablePointer<Float>
    private static let most = 8192
    private var primed = false
    /// Screen captures make no sound.
    var silent = false
    /// How many times the mix took longer to compute than the time it lasts: each one may be heard as a click.
    private let late: UnsafeMutablePointer<Int>
    /// Guards `late`: the sound thread only ever tries it, and never waits.
    private let lateLock: UnsafeMutablePointer<os_unfair_lock>
    var dropouts: Int { os_unfair_lock_lock(lateLock); defer { os_unfair_lock_unlock(lateLock) }; return late.pointee }

    init(engine: MixEngine) {
        self.engine = engine
        cueLeft = .allocate(capacity: BoothAudio.most); cueRight = .allocate(capacity: BoothAudio.most)
        cueLeft.initialize(repeating: 0, count: BoothAudio.most); cueRight.initialize(repeating: 0, count: BoothAudio.most)
        late = .allocate(capacity: 1); late.initialize(to: 0)
        lateLock = .allocate(capacity: 1); lateLock.initialize(to: os_unfair_lock())
    }

    deinit { cueLeft.deallocate(); cueRight.deallocate(); late.deallocate(); lateLock.deallocate() }

    var running: Bool { main?.isRunning == true }
    var phonesRunning: Bool { phones?.isRunning == true }
    var voiceRunning: Bool { voice?.isRunning == true }

    private static var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)! }

    /// Starts the room on `room` (the output of the system when nil) and, when `headphones` names
    /// another output, the pre-listening there.
    func start(room: AudioDeviceID?, headphones: AudioDeviceID?) throws {
        stop()
        let mixer = engine, ring = cueRing, left = cueLeft, right = cueRight, late = self.late, lateLock = self.lateLock
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let nanoseconds = Double(base.numer) / Double(base.denom)
        let made = AVAudioEngine()
        let source = AVAudioSourceNode(format: BoothAudio.format) { _, _, frames, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2, let one = buffers[0].mData, let two = buffers[1].mData else { return noErr }
            let count = min(Int(frames), BoothAudio.most)
            let began = mach_absolute_time()
            mixer.render(count: count, mainLeft: one.assumingMemoryBound(to: Float.self), mainRight: two.assumingMemoryBound(to: Float.self),
                         cueLeft: left, cueRight: right)
            ring.write(left: left, right: right, count: count)
            if Double(mach_absolute_time() - began) * nanoseconds > Double(count) / BoothAudio.rate * 1e9 {
                if os_unfair_lock_trylock(lateLock) { late.pointee += 1; os_unfair_lock_unlock(lateLock) }
            }
            return noErr
        }
        if let room { try? made.outputNode.auAudioUnit.setDeviceID(room) }
        made.attach(source)
        made.connect(source, to: made.mainMixerNode, format: BoothAudio.format)
        made.mainMixerNode.outputVolume = silent ? 0 : 1
        try made.start()
        main = made

        guard let headphones, headphones != (room ?? AudioDevice.defaultOutput) else { return }
        let other = AVAudioEngine()
        primed = false
        let listen = AVAudioSourceNode(format: BoothAudio.format) { [weak self] _, _, frames, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard let self, buffers.count >= 2, let one = buffers[0].mData, let two = buffers[1].mData else { return noErr }
            let outLeft = one.assumingMemoryBound(to: Float.self), outRight = two.assumingMemoryBound(to: Float.self)
            let count = Int(frames)
            // Two cards, two clocks: a little is kept waiting so that neither runs dry, and what
            // piles up when this one is the slower is let go.
            if !self.primed, ring.count >= 2048 { self.primed = true }
            if ring.count > 12_000 { ring.trim(to: 3000) }
            guard self.primed else { for index in 0..<count { outLeft[index] = 0; outRight[index] = 0 }; return noErr }
            if ring.read(left: outLeft, right: outRight, count: count) < count { self.primed = false }
            return noErr
        }
        do {
            try other.outputNode.auAudioUnit.setDeviceID(headphones)
            other.attach(listen)
            other.connect(listen, to: other.mainMixerNode, format: BoothAudio.format)
            other.mainMixerNode.outputVolume = silent ? 0 : 1
            try other.start()
            phones = other
        } catch {
            // The room plays on without pre-listening.
            phones = nil
        }
    }

    func stop() {
        main?.stop(); main = nil
        phones?.stop(); phones = nil
    }

    /// Opens the microphone, on `device` or on the input of the system.
    func startVoice(device: AudioDeviceID?) throws {
        stopVoice()
        let made = AVAudioEngine()
        if let device { try? made.inputNode.auAudioUnit.setDeviceID(device) }
        let format = made.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        engine.microphoneRate = format.sampleRate
        let ring = engine.microphone
        // A sink is handed the sound as the card gives it, a few milliseconds at a time: a tap would hold it back.
        let sink = AVAudioSinkNode { _, frames, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
            guard let first = buffers.first?.mData else { return noErr }
            let left = first.assumingMemoryBound(to: Float.self)
            let right = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) ?? left : left
            ring.write(left: left, right: right, count: Int(frames))
            return noErr
        }
        made.attach(sink)
        made.connect(made.inputNode, to: sink, format: format)
        try made.start()
        voice = made
    }

    func stopVoice() {
        voice?.stop()
        voice = nil
    }
}

// MARK: - One deck

/// One of the two players of the booth: its list, the track on it, and what the hands have set.
@MainActor
final class BoothDeck: ObservableObject {
    let number: Int
    unowned let booth: Booth
    var letter: String { number == 0 ? "A" : "B" }

    /// The tracks waiting on this deck, and which one is on it.
    @Published var list: [LibraryTrack] = []
    @Published var index: Int?
    @Published private(set) var track: LibraryTrack?
    @Published private(set) var cover: CGImage?
    @Published private(set) var loading = false
    @Published private(set) var wave: WaveData?
    @Published var grid: BeatGrid? { didSet { pushPeriod() } }
    /// At the end of a track, the next of the list starts by itself.
    @Published var continues = UserDefaults.standard.object(forKey: "boothContinues") as? Bool ?? true {
        didSet { UserDefaults.standard.set(continues, forKey: "boothContinues") }
    }

    /// The tempo slider, from -1 to 1 of its range.
    @Published var pitch = 0.0 { didSet { push() } }
    @Published var range = 0.08 { didSet { push() } }
    @Published var keylock = false { didSet { push() } }
    @Published var reverse = false { didSet { push() } }
    @Published var gain: Float = 1 { didSet { push() } }
    @Published var low: Float = 1 { didSet { push() } }
    @Published var mid: Float = 1 { didSet { push() } }
    @Published var high: Float = 1 { didSet { push() } }
    @Published var filter: Float = 0 { didSet { push() } }
    @Published var fader: Float = 1 { didSet { push() } }
    @Published var pfl = false { didSet { push() } }
    /// A vinyl record with its inertia, or a CD player that starts and stops at once.
    @Published var vinyl: Bool { didSet { UserDefaults.standard.set(vinyl, forKey: "boothVinyl\(number)"); push() } }
    @Published var loop: ClosedRange<Double>? { didSet { push() } }
    @Published var loopBeats = 4.0
    /// Where the cue button comes back to, and the four marks.
    @Published var cue = 0.0
    @Published var marks: [Double?] = [nil, nil, nil, nil]
    /// Follows the tempo of the other deck.
    @Published var synced = false
    @Published private(set) var playing = false
    /// The cue button held down plays from the cue point for as long as it is held.
    private var previewing = false
    private var loadTicket = 0
    /// Told to a reading that another track took the place of: it stops there.
    private var reading: BoothLoader.Flag?
    private var samples: TrackSamples?

    init(number: Int, booth: Booth) {
        self.number = number
        self.booth = booth
        vinyl = UserDefaults.standard.object(forKey: "boothVinyl\(number)") as? Bool ?? true
        range = UserDefaults.standard.object(forKey: "boothRange") as? Double ?? 0.08
    }

    var tempo: Double { 1 + pitch * range }
    /// The tempo as it is heard now, or nil when the beat of the track is not known.
    var bpm: Double? { grid.map { $0.bpm * tempo } }
    var status: DeckStatus { booth.engine.status(number) }
    var title: String { track.map { $0.title.isEmpty ? (($0.path as NSString).lastPathComponent as NSString).deletingPathExtension : $0.title } ?? "" }

    private func push() {
        let vinyl = self.vinyl
        booth.engine.update(number) { settings in
            settings.tempo = tempo; settings.keylock = keylock; settings.reverse = reverse
            settings.gain = gain; settings.low = low; settings.mid = mid; settings.high = high
            settings.filter = filter; settings.fader = fader; settings.cue = pfl
            settings.loop = loop
            settings.startTime = vinyl ? 0.22 : 0; settings.stopTime = vinyl ? 0.45 : 0
        }
        pushPeriod()
    }

    private func pushPeriod() {
        let period = grid.map { $0.period / max(0.2, tempo) } ?? 0.5
        booth.engine.update(number) { $0.period = period }
    }

    // MARK: The list

    /// True when something was added.
    @discardableResult
    func add(_ tracks: [LibraryTrack], next: Bool = false) -> Bool {
        let playable = tracks.filter { $0.kind != nil && $0.kind != .ogg }
        guard !playable.isEmpty else { booth.model?.message = L("No playable track."); return false }
        let place = next ? (index.map { $0 + 1 } ?? 0) : list.count
        list.insert(contentsOf: playable, at: place)
        if track == nil { load(at: place, forced: true) }
        return true
    }

    func remove(at target: Int) {
        guard list.indices.contains(target) else { return }
        list.remove(at: target)
        if let current = index {
            if target < current { index = current - 1 } else if target == current { index = nil }
        }
    }

    func move(from source: Int, to destination: Int) {
        let marks = PlayOrder.moved(Array(list.indices), from: source, to: destination)
        let current = index
        list = marks.map { list[$0] }
        index = current.flatMap { marks.firstIndex(of: $0) }
    }

    func clearList() { list = []; index = nil }

    /// The track that follows the one on the deck in its list.
    var following: Int? {
        let next = index.map { $0 + 1 } ?? 0
        return list.indices.contains(next) ? next : nil
    }

    // MARK: Loading

    /// The one door a track comes onto the deck by. A deck the room hears, or one in the middle of a
    /// transition, is not replaced by a slip of the hand: Option must be held. `forced` is for what
    /// the booth does by itself, which only ever loads a deck that is free.
    @discardableResult
    func load(at target: Int, playing start: Bool = false, from seconds: Double? = nil, forced: Bool = false) -> Bool {
        guard list.indices.contains(target) else { return false }
        if !forced, refuses() { return false }
        // Put by hand in the middle of a transition (the automation never loads during one): the transition ends there.
        booth.replacing(self)
        index = target
        load(list[target], playing: start, from: seconds)
        return true
    }

    /// Adds tracks to the list and puts the first of them on the deck, through the same door.
    /// `forced` is Option as it was when the gesture was made, for what arrives a moment later.
    /// `option` is Option as it was when the gesture was made, for what arrives a moment later; nil reads it now.
    func put(_ tracks: [LibraryTrack], option: Bool? = nil) {
        // Asked before anything is added: what is refused must not be left waiting in the list.
        guard !refuses(option) else { return }
        // Right after the track of the deck: what was already waiting behind it still waits, behind these.
        let place = track == nil ? list.count : (index.map { $0 + 1 } ?? 0)
        let before = list.count
        add(tracks, next: track != nil)
        guard list.count > before, index != place else { return }
        load(at: place, forced: true)
    }

    /// Says no, and why, when the track of this deck is not to be replaced without Option held.
    private func refuses(_ option: Bool? = nil) -> Bool {
        guard track != nil, booth.guards(self), !(option ?? NSEvent.modifierFlags.contains(.option)) else { return false }
        booth.model?.toast(L("Deck %@ is playing", letter), L("Hold Option to replace the track the room hears."), kind: .warning)
        return true
    }

    /// Puts a track on the deck. It can be played as soon as its first seconds are read.
    private func load(_ new: LibraryTrack, playing start: Bool = false, from seconds: Double? = nil) {
        loadTicket += 1
        let ticket = loadTicket
        reading?.cancelled = true
        let flag = BoothLoader.Flag()
        reading = flag
        booth.engine.load(number, nil)
        track = new
        cover = booth.model.flatMap { model in model.playlists.album(ofPath: new.path).flatMap { model.library.image($0.coverHash) } }
        wave = nil; samples = nil; loop = nil; cue = 0; marks = [nil, nil, nil, nil]; playing = false; previewing = false
        let key = BeatCache.key(new)
        grid = BeatCache.grid(for: key)
        loading = true
        let shape = WaveData()
        wave = shape
        let url = new.url, number = self.number, engine = booth.engine
        let known = grid != nil
        Task.detached(priority: .userInitiated) { [weak self] in
            var started = false
            let result = await BoothLoader.read(url, into: shape, flag: flag) { samples in
                // The first seconds are there: the deck has its record.
                guard !started else { return true }
                started = true
                return await MainActor.run { [weak self] in
                    guard let self, self.loadTicket == ticket else { return false }
                    self.samples = samples
                    engine.load(number, samples)
                    self.push()
                    if let seconds { engine.seek(number, to: seconds) }
                    if start { self.play() }
                    return true
                }
            }
            let found = known || flag.cancelled ? nil : result.flatMap { BeatGrid.detect(mono: $0.mono, sampleRate: $0.rate) }
            if let found { BeatCache.keep(found, for: key) }
            await MainActor.run { [weak self] in
                guard let self, self.loadTicket == ticket else { return }
                self.loading = false
                if result == nil { self.booth.model?.message = L("Cannot play: %@.", url.lastPathComponent); self.unload(); return }
                if let found { self.grid = found }
                // Without a place asked for, the cue point is the first beat.
                if seconds == nil, !self.playing, let grid = self.grid, self.cue == 0 { self.cue = grid.first; if self.status.position == 0 { engine.seek(number, to: grid.first) } }
            }
        }
    }

    func unload() {
        loadTicket += 1
        reading?.cancelled = true; reading = nil
        booth.engine.load(number, nil)
        track = nil; cover = nil; wave = nil; samples = nil; grid = nil; loop = nil; playing = false; loading = false
    }

    // MARK: What is set

    /// A setting that is not where it rests: said on the deck, since it acts even when its control is hidden.
    enum Active: Hashable {
        case gain, low, mid, high, filter, loop, reverse, keylock, effect(Int)
    }

    var active: [Active] {
        var found: [Active] = []
        if abs(gain - 1) > 0.02 { found.append(.gain) }
        if abs(high - 1) > 0.02 { found.append(.high) }
        if abs(mid - 1) > 0.02 { found.append(.mid) }
        if abs(low - 1) > 0.02 { found.append(.low) }
        if abs(filter) > 0.02 { found.append(.filter) }
        if loop != nil { found.append(.loop) }
        if reverse { found.append(.reverse) }
        if keylock { found.append(.keylock) }
        for unit in 0..<2 where booth.effects[unit].on && booth.effects[unit].target == (number == 0 ? .a : .b) { found.append(.effect(unit)) }
        return found
    }

    func rest(_ setting: Active) {
        switch setting {
        case .gain: gain = 1
        case .low: low = 1
        case .mid: mid = 1
        case .high: high = 1
        case .filter: filter = 0
        case .loop: loop = nil
        case .reverse: reverse = false
        case .keylock: keylock = false
        case .effect(let unit): booth.effects[unit].on = false
        }
    }

    /// Tone, filter, gain and effects back to rest, over a fifth of a second so that the level does
    /// not jump; the tempo, the place and the volume stay as they are.
    func flatten() {
        let from = (gain, low, mid, high, filter)
        for unit in 0..<2 where booth.effects[unit].target == (number == 0 ? .a : .b) { booth.effects[unit].on = false }
        Task { @MainActor [weak self] in
            for step in 1...5 {
                guard let self else { return }
                let part = Float(step) / 5
                self.gain = from.0 + (1 - from.0) * part; self.low = from.1 + (1 - from.1) * part
                self.mid = from.2 + (1 - from.2) * part; self.high = from.3 + (1 - from.3) * part
                self.filter = from.4 * (1 - part)
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
        }
    }

    /// How this deck stands with the other one, from the two grids and the two places: nothing is guessed.
    enum SyncState { case off, unavailable, tempo, locked }

    var syncState: SyncState {
        let other = booth.decks[1 - number]
        guard let mine = grid, let theirs = other.grid, other.track != nil else { return .unavailable }
        guard synced else { return .off }
        // Asked for is not obtained: the two speeds are compared as they are now.
        let ratio = BeatGrid.rate(from: mine.bpm * tempo, to: theirs.bpm * other.tempo)
        guard abs(ratio - 1) < 0.004 else { return .off }
        guard playing, other.playing else { return .tempo }
        return abs(apart(mine, theirs, other)) / max(0.2, tempo) < 0.03 ? .locked : .tempo
    }

    // MARK: Transport

    /// `atSpeed` starts at full speed at once, whatever the platter: for a start that must fall on a beat.
    func play(atSpeed: Bool = false) {
        guard track != nil else { return }
        booth.wake()
        booth.engine.setPlaying(number, true, atSpeed: atSpeed)
        playing = true
        // Only what really started: a track whose first seconds are not read yet has not been played.
        if let track, status.loaded, !previewing, booth.played.last != track.path { booth.played.append(track.path); booth.playedTracks[track.path] = track }
        booth.deckStarted()
    }

    func pause() {
        booth.engine.setPlaying(number, false)
        playing = false
    }

    /// Started by hand while it follows the other deck: it comes in on the beat, not wherever the click fell.
    func toggle() { if playing { pause() } else {
        // Following a deck that plays, it starts at full speed: a record that winds up would already be late.
        let joining = synced && booth.decks[1 - number].playing
        // Set in step first, then started: nothing is heard from where it was.
        if joining { align() }
        play(atSpeed: joining)
    } }

    /// The cue button, as on a CD deck: while it plays, back to the cue point and stopped; stopped
    /// elsewhere, the cue point is put here; stopped on it, it plays for as long as the button is held.
    func cueDown() {
        guard track != nil else { return }
        let here = status.position
        if playing && !previewing {
            pause()
            booth.engine.seek(number, to: cue)
        } else if abs(here - cue) > 0.02 {
            cue = quantized(here)
            booth.engine.seek(number, to: cue)
        } else {
            previewing = true
            play()
        }
    }

    /// The booth starts this deck for good while Cue is held: letting go must not stop it.
    func keepPlaying() { previewing = false }

    /// The slow way back to its own tempo after a transition; anything that sets the tempo ends it.
    var settling: Task<Void, Never>? { willSet { settling?.cancel() } }

    func cueUp() {
        guard previewing else { return }
        previewing = false
        pause()
        booth.engine.seek(number, to: cue)
    }

    /// On the nearest beat when the beat is known and it is close.
    private func quantized(_ seconds: Double) -> Double {
        guard let grid else { return seconds }
        let beat = grid.nearest(to: seconds)
        return abs(beat - seconds) < grid.period * 0.25 ? beat : seconds
    }

    func seek(to seconds: Double) { booth.engine.seek(number, to: seconds) }

    /// A mark: put where the track is when it is free, gone back to when it is set.
    func mark(_ slot: Int) {
        guard track != nil, marks.indices.contains(slot) else { return }
        if let place = marks[slot] { booth.engine.seek(number, to: place) }
        else { marks[slot] = playing ? status.position : quantized(status.position) }
    }

    /// Starts a loop of so many beats from where the track is, or lets go of the one going.
    func toggleLoop() {
        guard track != nil else { return }
        if loop != nil { loop = nil; return }
        let period = grid?.period ?? 0.5
        let start = grid.map { $0.previous(before: status.position + $0.period * 0.1) } ?? status.position
        loop = start...(start + loopBeats * period)
    }

    func resizeLoop(_ factor: Double) {
        loopBeats = min(32, max(0.125, loopBeats * factor))
        if let loop {
            let period = grid?.period ?? 0.5
            self.loop = loop.lowerBound...(loop.lowerBound + loopBeats * period)
        }
    }

    func brake() { booth.engine.brake(number, over: 1.4); playing = false }
    func spinBack() { booth.engine.spinBack(number); playing = false }

    /// Called twenty times a second: what the engine did by itself is brought back here.
    func tick(_ status: DeckStatus) {
        if playing != status.playing { playing = status.playing }
        guard status.ended, track != nil else { return }
        booth.engine.seek(number, to: status.duration)        // forgets the end, stays there
        // While it is being faded out, or when the other deck is about to take over, it does not start again by itself.
        // One decision for the track that ended: either its own list carries on, or the booth sees what comes next.
        if continues, !booth.leaving(self), let next = following { booth.carriedOn(); load(at: next, playing: true, forced: true); return }
        booth.ended(self)
    }

    /// Takes the tempo of the other deck and falls in step with its beat.
    func sync() {
        let other = booth.decks[1 - number]
        guard let mine = grid, let theirs = other.bpm else { booth.model?.message = L("The tempo of one of the two tracks is not known yet."); return }
        let rate = BeatGrid.rate(from: mine.bpm, to: theirs)
        settling = nil
        if abs(rate - 1) > range { range = abs(rate - 1) <= 0.16 ? 0.16 : 0.5 }
        pitch = min(1, max(-1, (rate - 1) / range))
        synced = true
        align()
    }

    /// Slides this deck by less than half a beat so that its beats fall with those of the other one, when that one plays.
    private func align() {
        let other = booth.decks[1 - number]
        guard let mine = grid, let their = other.grid, other.playing else { return }
        var to = status.position + apart(mine, their, other)
        // Before the start of the track there is nothing: the same place one pulse later is as much in step.
        let pulse = their.bpm * other.tempo > mine.bpm * tempo * 1.5 ? mine.period / 2 : mine.period
        while to < 0, pulse > 0 { to += pulse }
        booth.engine.seek(number, to: to)
    }

    /// Seconds of this track by which it is behind (positive) or ahead of the other one, on the pulse they share:
    /// when one beats twice as fast as the other, on the faster of the two.
    private func apart(_ mine: BeatGrid, _ theirs: BeatGrid, _ other: BoothDeck) -> Double {
        let my = mine.bpm * tempo, their = theirs.bpm * other.tempo
        let twiceMe = their > my * 1.5 ? 2.0 : 1, twiceThem = my > their * 1.5 ? 2.0 : 1
        let here = mine.beat(at: status.position) * twiceMe, there = theirs.beat(at: other.status.position) * twiceThem
        var gap = (there - there.rounded(.down)) - (here - here.rounded(.down))
        if gap > 0.5 { gap -= 1 } else if gap < -0.5 { gap += 1 }
        return gap * mine.period / twiceMe
    }
}

/// Reads a file into samples, with its shape and what the tempo is found from.
enum BoothLoader {
    struct Result { var mono: [Float]; var rate: Double }

    /// `ready` is called once the first seconds are in `samples`; false from it gives up the reading.
    /// Raised from the main thread, read by the one that decodes.
    /// Raised from the main thread, read by the one that decodes.
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false
        var cancelled: Bool {
            get { lock.withLock { raised } }
            set { lock.withLock { raised = newValue } }
        }
    }

    static func read(_ url: URL, into shape: WaveData, flag: Flag, tempoOnly: Bool = false, ready: (TrackSamples) async -> Bool) async -> Result? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0, file.length > 0 else { return nil }
        // An hour and a half at most: a longer file is a recording of a set, not a track for a deck.
        // To find a tempo, the first four minutes are all that is listened to.
        let frames = min(Int(file.length) + Int(rate * 2), Int(rate * (tempoOnly ? 242 : 5400)))
        // To find a tempo nothing is kept to be played or drawn: only the thinned sound the detection listens to.
        let samples = TrackSamples(rate: rate, capacity: tempoOnly ? 1 : frames)
        var done = 0
        let chunk: AVAudioFrameCount = 32_768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        let every = max(1, Int(rate / WaveData.perSecond))
        // Three one-pole filters set the lows and the highs apart: enough to colour a shape.
        let lowPole = Float(1 - exp(-2 * Double.pi * 180 / rate)), midPole = Float(1 - exp(-2 * Double.pi * 2200 / rate))
        var lowState: Float = 0, midState: Float = 0
        var slotLoud: Float = 0, slotLow: Float = 0, slotMid: Float = 0, slotHigh: Float = 0, inSlot = 0
        let thin = max(1, Int(rate / 11_025))
        var mono: [Float] = [], sum: Float = 0, inSum = 0
        let monoMost = 11_025 * 240
        mono.reserveCapacity(min(monoMost, frames / thin + 1))
        var told = false
        func byte(_ value: Float) -> UInt8 { UInt8(min(255, max(0, value.squareRoot() * 255))) }
        while done < frames {
            if flag.cancelled { return nil }
            // Read for its tempo, a file that fails half-way gives nothing rather than a wrong answer.
            do { try file.read(into: buffer, frameCount: chunk) } catch { if tempoOnly { return nil }; break }
            let count = Int(buffer.frameLength)
            guard count > 0, let channels = buffer.floatChannelData else { break }
            let left = channels[0], right = format.channelCount > 1 ? channels[1] : channels[0]
            done += count
            if tempoOnly {
                for index in 0..<count {
                    sum += (left[index] + right[index]) * 0.5; inSum += 1
                    if inSum == thin { if mono.count < monoMost { mono.append(sum / Float(thin)) }; sum = 0; inSum = 0 }
                }
                if count < Int(chunk) { break }
                continue
            }
            samples.append(left: left, right: right, count: count)
            var loud: [UInt8] = [], low: [UInt8] = [], mid: [UInt8] = [], high: [UInt8] = []
            for index in 0..<count {
                let value = (left[index] + right[index]) * 0.5
                lowState += (value - lowState) * lowPole
                midState += (value - midState) * midPole
                slotLoud = max(slotLoud, abs(value)); slotLow = max(slotLow, abs(lowState))
                slotMid = max(slotMid, abs(midState - lowState)); slotHigh = max(slotHigh, abs(value - midState))
                inSlot += 1
                if inSlot == every {
                    loud.append(byte(slotLoud)); low.append(byte(slotLow)); mid.append(byte(slotMid)); high.append(byte(min(1, slotHigh * 1.6)))
                    slotLoud = 0; slotLow = 0; slotMid = 0; slotHigh = 0; inSlot = 0
                }
                sum += value; inSum += 1
                if inSum == thin {
                    if mono.count < monoMost { mono.append(sum / Float(thin)) }
                    sum = 0; inSum = 0
                }
            }
            shape.append(loud: loud, low: low, mid: mid, high: high)
            if !told, samples.filled >= Int(rate * 3) || count < Int(chunk) {
                told = true
                if await !ready(samples) { return nil }
            }
            if count < Int(chunk) { break }
        }
        if tempoOnly { return Result(mono: mono, rate: rate / Double(thin)) }
        samples.finish()
        if !told, await !ready(samples) { return nil }
        return Result(mono: mono, rate: rate / Double(thin))
    }
}

// MARK: - The booth

/// The mixing booth: two decks, the mixer between them, what the room and the headphones hear.
@MainActor
final class Booth: ObservableObject, LiveSound {
    let engine = MixEngine(sampleRate: BoothAudio.rate)
    let audio: BoothAudio
    private(set) var decks: [BoothDeck] = []
    weak var model: AppModel?

    /// The page of the booth is on screen.
    @Published var shown = false { didSet { if shown { wake() } } }
    @Published var mix = MixSettings() { didSet { engine.update { $0 = mix } } }
    @Published var effects = [EffectSettings(), EffectSettings()] {
        didSet { for unit in 0..<2 where effects[unit] != oldValue[unit] { engine.setEffect(unit, effects[unit]) } }
    }
    /// The two lists play by themselves, one deck fading into the other, track after track.
    @Published var auto = false { didSet { if auto { handed = [] }; if !auto, !once, fade == nil { transition = .idle } } }
    /// One transition is asked for, at the end of the track that plays.
    @Published private(set) var once = false
    @Published var autoBeats = (UserDefaults.standard.object(forKey: "boothAutoBeats") as? Double) ?? 16 {
        didSet { UserDefaults.standard.set(autoBeats, forKey: "boothAutoBeats") }
    }
    /// Where the transition from one deck to the other stands.
    enum Transition: Equatable { case idle, preparing, armed, running, done, cancelled, failed(String) }
    @Published private(set) var transition = Transition.idle
    /// How far the transition going is, from 0 to 1.
    @Published private(set) var progress = 0.0
    var automatic: Bool { auto || once }
    /// The tracks played since the app started, by their path.
    @Published var played: [String] = []
    /// What they were, kept with the session: a track from another collection, or from the player, stays listed.
    var playedTracks: [String: LibraryTrack] = [:]
    /// Tempos being found ahead of time: how many are done, out of how many.
    @Published private(set) var analysis: (done: Int, total: Int)?
    private var analysing: BoothLoader.Flag?

    // What the booth looks like, kept from one launch to the next.
    @Published var simple = UserDefaults.standard.object(forKey: "boothSimple") as? Bool ?? true { didSet { UserDefaults.standard.set(simple, forKey: "boothSimple") } }
    @Published var hints = UserDefaults.standard.object(forKey: "boothHints") as? Bool ?? true { didSet { UserDefaults.standard.set(hints, forKey: "boothHints") } }
    /// 0.85 is compact; 1, 1.25 and 1.5 the three sizes.
    @Published var scale = (UserDefaults.standard.object(forKey: "boothScale") as? Double) ?? 1 { didSet { UserDefaults.standard.set(scale, forKey: "boothScale") } }
    /// Seconds of a track across the two waveforms at the top.
    @Published var span = (UserDefaults.standard.object(forKey: "boothSpan") as? Double) ?? 8 { didSet { UserDefaults.standard.set(span, forKey: "boothSpan") } }
    /// Counts the times the effects were asked to be shown.
    @Published var showEffects = 0
    /// Asked for in a window too small for it at the size chosen: the music is shown and the booth drawn smaller.
    @Published var libraryForced = false
    func showLibrary() { libraryShown = true; libraryForced = true }
    @Published var libraryShown = UserDefaults.standard.object(forKey: "boothLibrary") as? Bool ?? true { didSet { UserDefaults.standard.set(libraryShown, forKey: "boothLibrary") } }
    @Published var listShown = [UserDefaults.standard.object(forKey: "boothList0") as? Bool ?? true, UserDefaults.standard.object(forKey: "boothList1") as? Bool ?? true] {
        didSet { for side in 0..<2 { UserDefaults.standard.set(listShown[side], forKey: "boothList\(side)") } }
    }
    /// The height of what is under the decks.
    @Published var lowerHeight = (UserDefaults.standard.object(forKey: "boothLower") as? Double) ?? 260 { didSet { UserDefaults.standard.set(lowerHeight, forKey: "boothLower") } }
    @Published private(set) var onAir = false
    @Published private(set) var problem: String?
    /// Where the room and the headphones are heard; nil is the output of the system.
    @Published var roomDevice: String? = UserDefaults.standard.string(forKey: "boothRoom") {
        didSet { UserDefaults.standard.set(roomDevice, forKey: "boothRoom"); restart() }
    }
    @Published var phonesDevice: String? = UserDefaults.standard.string(forKey: "boothPhones") {
        didSet { UserDefaults.standard.set(phonesDevice, forKey: "boothPhones"); restart() }
    }
    @Published private(set) var devices: [AudioDevice] = []
    @Published private(set) var phonesOn = false
    @Published var skinID = UserDefaults.standard.string(forKey: "boothSkin") ?? BoothSkin.night.id {
        didSet { UserDefaults.standard.set(skinID, forKey: "boothSkin") }
    }
    /// The input the microphone is heard from; nil is that of the system.
    @Published var micDevice: String? = UserDefaults.standard.string(forKey: "boothMic") {
        didSet { UserDefaults.standard.set(micDevice, forKey: "boothMic"); if mix.micOn { openMicrophone() } }
    }
    /// macOS refused the microphone to the app.
    @Published private(set) var micRefused = false
    /// The file the mix is being recorded in, and since when.
    @Published private(set) var recording: (url: URL, since: Date)?
    private var tape: SoundRing?
    private var tapeFile: AVAudioFile?

    private var timer: Timer?
    /// `level` is where the volume of the deck coming in was set, when it is led up from silence; nil when it is left alone.
    private var fade: (from: Int, start: Date, seconds: Double, startValue: Float, endValue: Float, back: Bool, level: Float?)?
    /// The track a hand took over from the automation: nothing is started by itself again while it plays.
    /// The two tracks of a transition a hand took over: nothing is started by itself again while either plays.
    private var handed: Set<String> = []
    private func kept(_ deck: BoothDeck) -> Bool { deck.track.map { handed.contains($0.path) } ?? false }
    /// “Mix now” was pressed while the next track still had to be read: it starts as soon as it can.
    private(set) var urgent: Int?
    /// The track coming in ran out by itself during the fade: it is left at its end, not set back to be played again.
    private var ranOut = false
    /// Where the fade last put the volume it leads: found elsewhere, a hand has taken it.
    private var driven: Float?
    /// The wait for a track being read was started by the automation, not by “Mix now”: it ends with it.
    private var urgentAsked = false
    /// How far the transition was when it was called back: the bar comes back from there.
    private var backFrom = 1.0
    /// The track “At the end of the track” was asked for: the request does not pass on to another one.
    private var onceFor: String?
    /// The deck coming in had its volume shut before the transition opened it: cancelled, it is shut again.
    private var shut: Int?
    /// The automation itself is putting a track on a deck: not a hand replacing one.
    private var feeding = false
    /// The volume the deck coming in was set to before it was led up from silence: given back however the transition ends.
    private var raised: (deck: Int, level: Float)?

    private func settle() {
        if let raised { decks[raised.deck].fader = raised.level }
        raised = nil
    }
    private var warned: String?
    private var doneAt: Date?
    private var idleSince: Date?
    private var changes: NSObjectProtocol?
    /// The sound cards are meant to run, whatever they do at this instant.
    private var wanted = false
    private var settling = false
    /// The microphone is asked for: by its button, or by the one held to talk.
    private var micWanted = false
    /// A track of the player waiting to be carried on by deck A without a gap.
    private var carried: (url: URL, wasPlaying: Bool)?

    init() {
        audio = BoothAudio(engine: engine)
        decks = [BoothDeck(number: 0, booth: self), BoothDeck(number: 1, booth: self)]
        mix.sharp = UserDefaults.standard.bool(forKey: "boothSharp")
        #if DEBUG
        audio.silent = ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"] != nil
        #endif
        engine.update { $0 = mix }
        // A card plugged in or pulled out: the sound starts again on what is there.
        changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.outputsChanged() }
        }
        // Headphones switched on, a card plugged in: the lists of outputs follow at once, settings open or not.
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in BeatCache.flush() }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshDevices()
                // Wireless headphones give their name and their channels a moment after they appear.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.refreshDevices()
            }
        }
    }

    // MARK: Set once

    /// How far the tempo sliders go, on both decks: each keeps the tempo it plays at.
    var tempoRange: Double {
        get { UserDefaults.standard.object(forKey: "boothRange") as? Double ?? 0.08 }
        set {
            UserDefaults.standard.set(newValue, forKey: "boothRange")
            for deck in decks {
                let tempo = deck.pitch * deck.range
                deck.range = max(newValue, abs(tempo))
                deck.pitch = deck.range > 0 ? tempo / deck.range : 0
            }
            objectWillChange.send()
        }
    }

    /// The crossfader cuts from one deck to the other instead of fading.
    var sharp: Bool {
        get { mix.sharp }
        set { mix.sharp = newValue; UserDefaults.standard.set(newValue, forKey: "boothSharp") }
    }

    // MARK: Sound on and off

    /// Starts the sound cards when they are not running.
    func wake() {
        idleSince = nil
        if timer == nil {
            // In every mode of the run loop: an open menu must not hold the decks, the automatic mix or the recording.
            let made = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
            RunLoop.main.add(made, forMode: .common)
            timer = made
        }
        guard !audio.running else { return }
        restart(force: true)
    }

    /// A sound engine stops by itself when its card changes: once things have settled, what was
    /// running is started again, the microphone too.
    private func outputsChanged() {
        guard wanted, !settling else { return }
        settling = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            self.restart(force: true)
            if self.mix.micOn { self.openMicrophone() }
            // What starting again says of itself is let go by.
            try? await Task.sleep(nanoseconds: 400_000_000)
            self.settling = false
        }
    }

    private func restart(force: Bool = false) {
        guard force || wanted else { return }
        wanted = true
        devices = AudioDevice.all()
        let room = devices.first { $0.uid == roomDevice && $0.outputs > 0 }?.id
        let phones = devices.first { $0.uid == phonesDevice && $0.outputs > 0 }?.id
        do {
            try audio.start(room: room, headphones: phones)
            // The output chosen for the room is gone: the music goes on, on that of the system, and it is said.
            problem = roomDevice != nil && room == nil ? L("The output of the room is unplugged: the sound plays on that of the system.") : nil
        } catch {
            problem = L("The sound output cannot be opened: %@", error.localizedDescription)
        }
        phonesOn = audio.phonesRunning
    }

    private func sleep() {
        wanted = false
        timer?.invalidate(); timer = nil
        audio.stop()
        audio.stopVoice()
    }

    func refreshDevices() {
        let chosen = [roomDevice, phonesDevice].compactMap { $0 }
        // Usable means with channels to play on: wireless headphones show up a moment before theirs.
        let before = Set(devices.filter { $0.outputs > 0 }.map(\.uid)).intersection(chosen)
        let found = AudioDevice.all()
        if found != devices { devices = found }
        // An output that was chosen came back, or left: the sound moves to what is there now.
        if Set(found.filter { $0.outputs > 0 }.map(\.uid)).intersection(chosen) != before { outputsChanged() }
    }

    // MARK: The microphone

    /// Turns the microphone on or off. The first time, macOS asks whether the app may listen.
    func setMicrophone(_ on: Bool) {
        micWanted = on
        guard on else { mix.micOn = false; audio.stopVoice(); return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: openMicrophone()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
                Task { @MainActor in
                    guard let self else { return }
                    if !allowed { self.micRefused = true } else if self.micWanted { self.openMicrophone() }
                }
            }
        default: micRefused = true
        }
    }

    /// The button held to talk: on while it is down, then back to what the microphone was.
    func talk(_ down: Bool) {
        if down { micBeforeTalk = mix.micOn; if !mix.micOn { setMicrophone(true) } }
        else if !micBeforeTalk { setMicrophone(false) }
    }
    private var micBeforeTalk = false

    private func openMicrophone() {
        wake()
        devices = AudioDevice.all()
        let input = devices.first { $0.uid == micDevice && $0.inputs > 0 }
        do {
            try audio.startVoice(device: input?.id)
            micRefused = false
            mix.micOn = true
            // The microphone of the Mac beside its own loudspeakers hears itself: it howls.
            let room = devices.first { $0.uid == roomDevice } ?? devices.first { $0.id == AudioDevice.defaultOutput }
            if let room, room.inputs == 0, room.name.localizedCaseInsensitiveContains("MacBook"), input == nil || input?.name.localizedCaseInsensitiveContains("MacBook") == true {
                model?.toast(L("Mind the feedback"), L("The microphone of the Mac hears its own loudspeakers: keep the voice low, or use headphones or another output."), kind: .warning, lasting: 2)
            }
        } catch {
            mix.micOn = false
            model?.message = L("The microphone cannot be opened: %@", error.localizedDescription)
        }
    }

    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(url) }
    }

    // MARK: Recording the mix

    /// Starts recording what the room hears in a file the user chooses, or ends the recording going.
    func toggleRecording() {
        if recording != nil { stopRecording(); return }
        let panel = NSSavePanel()
        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        panel.nameFieldStringValue = "Mix \(stamp).m4a"
        panel.allowedContentTypes = [.mpeg4Audio, .wav]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let wav = url.pathExtension.lowercased() == "wav"
        let settings: [String: Any] = wav
            ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: BoothAudio.rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
            : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: BoothAudio.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000]
        do {
            tapeFile = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let ring = SoundRing(capacity: Int(BoothAudio.rate) * 30)
            tape = ring
            engine.recorder = ring
            recording = (url, Date())
            wake()
        } catch {
            tapeFile = nil
            model?.message = L("The recording cannot be started: %@", error.localizedDescription)
        }
    }

    /// Ends the recording going and closes its file: also when the app quits.
    func stopRecording() {
        guard recording != nil else { return }
        engine.recorder = nil
        drainTape()
        let url = recording?.url
        tapeFile = nil; tape = nil; recording = nil
        if let url { model?.toast(L("Mix recorded"), url.lastPathComponent) }
    }

    /// Writes to the file what the mixer set aside since the last time.
    private func drainTape() {
        guard let tape, let file = tapeFile, let format = AVAudioFormat(standardFormatWithSampleRate: BoothAudio.rate, channels: 2) else { return }
        let waiting = tape.count
        guard waiting > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(waiting)), let channels = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(tape.read(left: channels[0], right: channels[1], count: waiting))
        do { try file.write(from: buffer) } catch {
            stopRecording()
            model?.message = L("The recording stopped: %@", error.localizedDescription)
        }
    }

    // MARK: Who makes the sound

    /// A deck starts: the player gives way, its panels and its scenes stay.
    func deckStarted() {
        onAir = true
        if model?.player.current != nil, carried == nil { model?.player.stop() }
    }

    /// The player starts: the decks give way.
    func playerStarted() {
        guard carried == nil else { return }
        // The player has the sound now: nothing the booth was waiting to start comes in over it.
        if urgent != nil { urgent = nil; transition = .idle }
        for deck in decks where deck.playing { deck.pause() }
    }

    /// Opens the booth. What the player was playing goes on, on deck A.
    func open() {
        shown = true
        model?.player.visual.expanded = false
        guard let player = model?.player, let track = player.current, decks.allSatisfy({ $0.track == nil }) else { return }
        let path = track.url.path
        let found = model?.library.tracks.first { $0.path == path }
            ?? LibraryTrack(path: path, size: track.fileSize, title: track.title, artist: track.artist, album: track.album, duration: track.lengthMilliseconds)
        carried = (track.url, player.isPlaying)
        decks[0].list = [found]
        decks[0].load(at: 0)
    }

    var live: BoothDeck {
        func heard(_ deck: BoothDeck) -> Float { deck.playing ? deck.fader * (deck.number == 0 ? 1 - mix.crossfader : mix.crossfader) + 0.001 : 0 }
        return heard(decks[1]) > heard(decks[0]) ? decks[1] : decks[0]
    }

    func heard(_ count: Int) -> (left: [Float], right: [Float], rate: Double) {
        let sound = engine.heard(count)
        return (sound.left, sound.right, BoothAudio.rate)
    }

    var words: (title: String, artist: String) { (live.title, live.track?.artist ?? "") }
    var clock: (position: Double, duration: Double) { let status = live.status; return (status.position, status.duration) }

    // MARK: Twenty times a second

    private func tick() {
        let states = decks.map(\.status)
        for (deck, status) in zip(decks, states) { deck.tick(status) }
        let sounding = states.contains { $0.playing || abs($0.speed) > 0.001 }
        if sounding != onAir { onAir = sounding }

        // The track of the player is on deck A: it takes over where the player is, and the player stops.
        if let waiting = carried, let player = model?.player {
            if player.current?.url != waiting.url { carried = nil }
            else if states[0].loaded, !decks[0].loading || states[0].buffered > player.currentTime + 4 {
                engine.seek(0, to: player.currentTime)
                if waiting.wasPlaying { decks[0].play(atSpeed: true) }
                carried = nil
                player.stop()
            }
        }

        for deck in decks where deck.synced {
            let other = decks[1 - deck.number]
            // It follows a deck that plays: a track merely put on the other deck does not pull its tempo.
            if let mine = deck.grid, other.playing, let theirs = other.bpm {
                let wanted = (BeatGrid.rate(from: mine.bpm, to: theirs) - 1) / deck.range
                if abs(wanted) <= 1, abs(wanted - deck.pitch) > 0.0005 { deck.pitch = wanted }
            }
        }
        autoMix(states)
        warn(states)
        if recording != nil { drainTape() }

        // Nothing on screen and nothing playing for a while: the sound cards are let go.
        if shown || sounding || mix.micOn || recording != nil { idleSince = nil }
        else if let since = idleSince { if Date().timeIntervalSince(since) > 20 { sleep() } }
        else { idleSince = Date() }
    }

    // MARK: From one deck to the other

    /// How much of a deck the room is let to hear, from its fader and the crossfader: an estimate
    /// from what is set, not a measure of the sound.
    func through(_ deck: BoothDeck) -> Float {
        let x = min(max(mix.crossfader, 0), 1)
        let side: Float = mix.sharp ? min(1, (deck.number == 0 ? 1 - x : x) * 12) : (deck.number == 0 ? cos(x * .pi / 2) : sin(x * .pi / 2))
        return deck.fader * side
    }

    /// Heard, however quietly: only what is shut does not count.
    func inRoom(_ deck: BoothDeck) -> Bool { deck.playing && through(deck) > 0.004 }

    /// A deck whose track is not to be replaced by a slip of the hand.
    /// The deck about to come in is kept too, in the last seconds before a transition asked for starts.
    func guards(_ deck: BoothDeck) -> Bool {
        if inRoom(deck) || fade != nil { return true }
        // The deck a transition asked for is waiting on, as the automation itself sees it.
        if let urgent { return urgent == deck.number }
        if automatic, let from = outgoing, from !== deck, deck.track != nil, !kept(from), !kept(deck) {
            // A deck left at the end of its track waits for nothing: it takes the next one freely.
            // One whose track is still being read is waited for like any other.
            return !spent(deck)
        }
        return false
    }

    /// The deck the room listens to, when there is one.
    var outgoing: BoothDeck? {
        let playing = decks.filter(\.playing)
        return playing.count == 1 ? playing[0] : playing.count == 2 ? live : nil
    }

    /// What a transition from the deck that plays would be: how long, and whether the two tempos can be married.
    struct Plan { let from: Int; let seconds: Double; let beats: Double?; let rate: Double? }

    /// The plan, never longer than what the track coming in has to play from its starting point.
    func plan() -> Plan? {
        guard let rough = rough(), let playing = outgoing else { return nil }
        let other = decks[1 - playing.number], status = other.status
        guard other.track != nil, status.loaded, !spent(other), status.duration > 0 else { return rough }
        let ahead = (status.duration - other.cue) / max(0.2, rough.rate ?? 1) - 1
        return Plan(from: rough.from, seconds: min(rough.seconds, max(0.5, ahead)), beats: rough.beats, rate: rough.rate)
    }

    private func rough() -> Plan? {
        guard let playing = outgoing else { return nil }
        let other = decks[1 - playing.number]
        // Married on the beat only when both tempos are known and the track coming in keeps close to its own speed.
        // Left at the end of its track, what it brings in is the next of its list: that one is what is planned for.
        let coming = spent(other) ? other.following.flatMap { BeatCache.grid(for: BeatCache.key(other.list[$0])) } : other.grid
        if let theirs = playing.grid, let mine = coming {
            let rate = BeatGrid.rate(from: mine.bpm, to: theirs.bpm * playing.tempo)
            let period = theirs.period / max(0.2, playing.tempo)
            if abs(rate - 1) <= 0.08 { return Plan(from: playing.number, seconds: autoBeats * period, beats: autoBeats, rate: rate) }
            return Plan(from: playing.number, seconds: autoBeats * period, beats: nil, rate: nil)
        }
        return Plan(from: playing.number, seconds: autoBeats * 0.5, beats: nil, rate: nil)
    }

    /// Why a transition cannot start now, or nil when it can.
    var obstacle: String? {
        guard let playing = outgoing else { return L("Start a track first.") }
        let other = decks[1 - playing.number]
        if spent(other), other.following == nil { return L("Put a track on deck %@ first.", other.letter) }
        if !spent(other), !ready(other, from: other.cue) { return L("The track of deck %@ is still being read.", other.letter) }
        if other.playing, fade == nil { return L("Both decks are playing: the crossfader is yours.") }
        return nil
    }

    /// Goes to the other deck now.
    func mixNow() {
        guard fade == nil, obstacle == nil, let playing = outgoing else { return }
        handed = []
        let other = decks[1 - playing.number]
        // Left at the end of its track, with another one waiting in its list: that one is read first, then brought in.
        if spent(other), let next = other.following {
            other.load(at: next, forced: true)
            urgent = other.number; urgentAsked = false; transition = .preparing
            return
        }
        guard let plan = plan() else { return }
        // Not read far enough yet to last the fade: the request is kept and starts as soon as it is.
        if !begin(plan), other.loading { urgent = other.number; urgentAsked = false; transition = .preparing; doneAt = nil }
    }

    /// Asks for one transition at the end of the track, or takes the request back.
    func arm() {
        // Asked of a track that plays: with none, there is nothing to ask it of.
        guard once || outgoing != nil else { return }
        once.toggle()
        // Asked for again: what a hand had taken over is given back to the automation.
        if once { handed = [] }
        onceFor = once ? outgoing?.track?.path : nil
        if !once, !auto, fade == nil { transition = .idle }
    }

    /// Before it starts, the transition asked for is dropped. While it runs, the deck that was
    /// leaving comes back, unless it has nothing left to play.
    func cancelTransition() {
        guard let going = fade else {
            once = false; auto = false; urgent = nil
            transition = .cancelled; doneAt = Date()
            return
        }
        // Either way nothing more is asked for after this one.
        once = false; auto = false
        let old = decks[going.from], status = old.status
        // It comes back as long as the deck that was leaving has more than the second of the return left to play.
        guard !going.back, old.playing, (status.duration - status.position) / max(0.2, old.tempo) > 1.3 else { return }
        // The one that was coming in is led down to silence over that second, whatever let it through, and gets
        // its volume back once it has stopped.
        let coming = decks[1 - going.from]
        backFrom = progress
        if shut == coming.number { raised = (coming.number, 0) } else if raised == nil { raised = (coming.number, coming.fader) }
        driven = nil
        fade = (going.from, Date(), 1, mix.crossfader, going.startValue, true, coming.fader)
    }

    /// True when this deck is being faded out, or is about to be by a transition that can start:
    /// its own list must not start its next track under the one coming in.
    func leaving(_ deck: BoothDeck) -> Bool {
        // While a transition runs it decides what each deck does next: neither starts a track by itself.
        if fade != nil { return true }
        // “Mix now” waits for the other deck to be read: this one is its to hand over, it starts nothing else.
        if let urgent, urgent != deck.number { return true }
        // Taken over by hand: no transition will come for it, its own list carries on.
        guard automatic, !kept(deck) else { return false }
        let other = decks[1 - deck.number]
        // With both decks playing no transition can start: nothing is coming to take over.
        return !other.playing && ready(other, from: other.cue) && !spent(other)
    }

    /// Nothing left to bring in from this deck: empty, or left at the end of its track.
    func spent(_ deck: BoothDeck) -> Bool {
        let status = deck.status
        return deck.track == nil || status.loaded && status.position >= status.duration - 0.1 && !deck.loading && !deck.playing
    }

    /// Read far enough to come in from `start` without falling into what is not read yet.
    func ready(_ deck: BoothDeck, from start: Double) -> Bool {
        let status = deck.status
        return deck.track != nil && status.loaded && (!deck.loading || status.buffered >= start + 4)
    }

    /// A track reached its end: a single transition asked for and never started is forgotten.
    func ended(_ deck: BoothDeck) {
        guard fade == nil else { return }
        let other = decks[1 - deck.number]
        // The end came before the transition asked for could start (a jump to the end, say): the track that
        // waits takes the room at once rather than leave a silence.
        if automatic, !kept(deck), !kept(other), !other.playing, ready(other, from: other.cue), !spent(other) {
            takeOver(other)
            return
        }
        // The one that waits is still being read: it takes the room as soon as it can, unless that is cancelled.
        if automatic, !kept(deck), !kept(other), !other.playing, other.track != nil, other.loading, !spent(other) {
            urgent = other.number; urgentAsked = true; transition = .preparing
            return
        }
        guard once, !auto else { return }
        once = false
        transition = .failed(L("No next track.")); doneAt = Date()
    }

    /// The list of a deck carried on by itself: a single transition asked for the track that just ended is over.
    func carriedOn() {
        guard once, !auto, fade == nil else { return }
        once = false
        transition = .idle
    }

    /// A track is put by hand on a deck a transition was using: the transition is over, where it stands.
    func replacing(_ deck: BoothDeck) {
        guard !feeding else { return }
        if urgent != nil { urgent = nil; transition = .idle }
        guard fade != nil else { return }
        settle()
        fade = nil; once = false; progress = 0; driven = nil
        transition = .idle
    }

    /// The room is silent and this deck is ready: it starts from its cue point with the room to itself.
    private func takeOver(_ other: BoothDeck) {
        mix.crossfader = other.number == 0 ? 0 : 1
        if other.fader < 0.02 { other.fader = 1 }
        engine.seek(other.number, to: other.cue)
        other.play(atSpeed: true)
        once = false
        transition = .done; doneAt = Date()
    }

    /// Gives a deck the volume it had before it was led up from silence, once it has stopped sounding, unless
    /// a hand moved that volume meanwhile.
    private func settleLater() {
        guard let back = raised else { return }
        raised = nil
        let left = decks[back.deck].fader
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.raised == nil, abs(self.decks[back.deck].fader - left) < 0.001 else { return }
            self.decks[back.deck].fader = back.level
        }
    }

    /// A hand on the crossfader takes over: the automation stops where the crossfader is, both decks play on.
    func takeCrossfader(_ value: Float) {
        if let going = fade {
            // Both decks play on, at the levels they were meant to have; the automation waits for the next track.
            // Both decks play on exactly as they sound now: no level jumps as the hand arrives.
            raised = nil
            handed = Set(decks.compactMap { $0.track?.path })
            fade = nil; once = false; transition = .idle; progress = 0
        }
        mix.crossfader = value
    }

    /// True when the transition really started.
    @discardableResult
    private func begin(_ plan: Plan) -> Bool {
        let playing = decks[plan.from], other = decks[1 - plan.from]
        // The one leaving is never cut before the one coming in sounds.
        guard other.track != nil, other.status.loaded else {
            transition = .failed(L("The next track is not ready: “%@” plays to its end.", playing.title)); doneAt = Date()
            return false
        }
        // Levels set by hand are left alone; only a deck shut all the way is opened, or nothing would come in.
        var start = other.cue
        let married = plan.rate != nil && other.grid != nil && playing.grid != nil
        if married, let mine = other.grid, let theirs = playing.grid {
            // On the pulse the two share: when one beats twice as fast as the other, half a beat of the slow one
            // is a whole beat of the fast one.
            let ratio = theirs.bpm * playing.tempo / max(1, mine.bpm)
            let beat = theirs.beat(at: playing.status.position) * (ratio > 1.5 ? 0.5 : ratio < 0.67 ? 2 : 1)
            start = mine.first + (beat - beat.rounded(.down)) * mine.period
        }
        // Still being read, and not yet as far as where it starts: it would come in as silence.
        // Read far enough to last the whole fade: on a slow disk the deck that leaves is not let go for a silence.
        // Counted at the speed it will play at during the fade, not the one it was left at.
        if !ready(other, from: start + plan.seconds * (married ? plan.rate ?? 1 : 1)) {
            transition = .failed(L("The next track is not ready: “%@” plays to its end.", playing.title)); doneAt = Date()
            return false
        }
        shut = other.fader < 0.02 ? other.number : nil
        if other.fader < 0.02 { other.fader = 1 }
        // With the crossfader already letting it through, it would burst in: its volume is led up from silence instead.
        let level: Float? = through(other) > 0.004 ? other.fader : nil
        if let level { raised = (other.number, level); other.fader = 0 }
        other.keepPlaying()
        playing.settling = nil; other.settling = nil
        if married, let rate = plan.rate {
            if abs(rate - 1) > other.range { other.range = abs(rate - 1) <= 0.16 ? 0.16 : 0.5 }
            other.pitch = (rate - 1) / other.range
        } else {
            // No marrying of the tempos: each keeps the speed it has, and the two simply cross.
            other.synced = false; playing.synced = false
            other.pitch = 0
        }
        engine.seek(other.number, to: start)
        other.play(atSpeed: true)
        // Never longer than what the track that leaves has left to play.
        let left = (playing.status.duration - playing.status.position) / max(0.2, playing.tempo)
        // Nor longer than what the one coming in has to play from where it starts.
        let ahead = (other.status.duration - start) / max(0.2, other.tempo)
        fade = (plan.from, Date(), min(plan.seconds, max(0.5, left - 0.2), max(0.5, ahead - 1)), mix.crossfader, plan.from == 0 ? 1 : 0, false, level)
        transition = .running
        progress = 0
        ranOut = false
        driven = nil
        return true
    }

    /// Feeds the deck that waits and, when a transition is asked for, starts it as the track that
    /// plays nears its end; then leads the crossfader across.
    private func autoMix(_ states: [DeckStatus]) {
        if let going = fade {
            // The deck the fade goes towards was stopped by hand: the other one is not taken away from the room.
            let towards = going.back ? going.from : 1 - going.from
            if !decks[towards].playing {
                // Stopped by hand, the automation steps aside; a short track that simply ended is no such thing.
                let ran = states[towards].duration > 0 && states[towards].position >= states[towards].duration - 0.1
                // A record stopped by hand still sounds as it slows down: its volume comes back once it is silent.
                driven = nil
                // A return that lost the deck it was going back to: the one that still plays keeps the room, and
                // the volume it was being led down from.
                if going.back, decks[1 - going.from].playing {
                    let coming = decks[1 - going.from], level = raised?.level ?? going.level ?? coming.fader
                    raised = nil; shut = nil
                    coming.fader = level > 0.02 ? level : 1
                    mix.crossfader = going.from == 0 ? 1 : 0
                    fade = nil; progress = 0; once = false
                    transition = .done; doneAt = Date()
                    return
                }
                if ran { settle() } else { settleLater() }
                ranOut = ran
                if !ran { handed = Set(decks.compactMap { $0.track?.path }) }
                if !going.back, decks[going.from].playing {
                    backFrom = progress
                    fade = (going.from, Date(), 1, mix.crossfader, going.startValue, true, nil)
                } else {
                    fade = nil; progress = 0
                    transition = .cancelled; doneAt = Date()
                    // Both ran out within the same second: with the mix left to itself, a list carries on.
                    if auto, ran, !decks.contains(where: \.playing) {
                        for deck in [decks[going.from], decks[1 - going.from]] {
                            guard let next = deck.following, next != deck.index else { continue }
                            feeding = true; deck.load(at: next, playing: true, forced: true); feeding = false
                            mix.crossfader = deck.number == 0 ? 0 : 1
                            break
                        }
                    }
                }
                once = false
                return
            }
            var done = min(1, Date().timeIntervalSince(going.start) / max(0.5, going.seconds))
            // The one that was leaving stopped before the end of the fade: the other one has the room at once.
            if !going.back, !decks[going.from].playing { done = 1 }
            mix.crossfader = going.startValue + (going.endValue - going.startValue) * Float(done)
            if let level = going.level {
                let coming = decks[1 - going.from]
                // Up over the first third of the way, and back down with a return.
                let part = Float(going.back ? 1 - done : min(1, done * 3))
                if let driven, abs(coming.fader - driven) > 0.015 {
                    // A hand is on that volume: it is theirs from here on.
                    fade?.level = nil; raised = nil; self.driven = nil
                } else if !going.back, part >= 1 {
                    // Up where it was set: from here on it is left alone.
                    coming.fader = level
                    fade?.level = nil; raised = nil; driven = nil
                } else {
                    coming.fader = level * part
                    driven = coming.fader
                }
            }
            progress = going.back ? backFrom * (1 - done) : done
            guard done >= 1 else { return }
            mix.crossfader = going.endValue
            let old = decks[going.from], new = decks[1 - going.from]
            fade = nil
            progress = 0
            if going.back {
                // Called back: the one that was coming in waits at its cue point again.
                new.pause()
                // A record takes a moment to stop: it is kept silent until then, and only then set back and given its volume.
                settleLater()
                let path = new.track?.path, place = new.status.position, finished = ranOut
                ranOut = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    // Only what the hand has not touched meanwhile; and a track that ran out stays at its end.
                    guard let self, !finished, !new.playing, new.track?.path == path, abs(new.status.position - place) < 1 else { return }
                    self.engine.seek(new.number, to: new.cue)
                }
                new.pitch = 0
                transition = .cancelled; doneAt = Date()
                return
            }
            settle()
            old.pause()
            // It is done with its track: left at its end, it is not brought in again.
            engine.seek(old.number, to: states[old.number].duration)
            once = false
            transition = .done; doneAt = Date()
            // The deck that came in goes back to its own tempo, little by little.
            new.synced = false
            new.settling = Task { @MainActor [weak new] in
                for _ in 0..<60 {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard !Task.isCancelled, let new, abs(new.pitch) > 0.001 else { return }
                    new.pitch *= 0.92
                }
                if !Task.isCancelled { new?.pitch = 0 }
            }
            if auto { feed(old, other: new) }
            return
        }
        // What was said of the last transition stays a moment, then gives way.
        if let since = doneAt, Date().timeIntervalSince(since) > 4 { doneAt = nil; if transition != .running { transition = .idle } }
        if urgent != nil, urgentAsked, !automatic { urgent = nil; transition = .idle }
        if let target = urgent {
            let other = decks[target], from = decks[1 - target]
            let ended = states[from.number].duration > 0 && states[from.number].position >= states[from.number].duration - 0.1
            // Started by hand meanwhile, or the track that played stopped by hand: nothing is waited for any more.
            if other.playing || !from.playing && !ended { urgent = nil; transition = .idle; return }
            if ready(other, from: other.cue), !spent(other) {
                // The request is kept until the fade has really started: read a little further, it will.
                if from.playing, let plan = plan() { if begin(plan) { urgent = nil } else { transition = .preparing; doneAt = nil } }
                else { urgent = nil; takeOver(other) }
            } else if other.track == nil || !other.loading && spent(other) {
                // That one could not be read: the next of its list is tried, as long as there is one.
                if let next = other.following, next != other.index {
                    feeding = true; other.load(at: next, forced: true); feeding = false
                } else {
                    urgent = nil; transition = .failed(L("No next track.")); doneAt = Date()
                }
            }
            return
        }
        guard automatic else { return }
        guard let playing = decks.first(where: { $0.playing }), decks.filter(\.playing).count == 1 else { return }
        // A hand took this one over: the automation comes back with the next track.
        if !handed.isEmpty { if kept(playing) { return } else { handed = [] } }
        if once, !auto {
            // Asked for one track: started by hand on the other deck, or replaced, the request is dropped.
            if onceFor == nil { onceFor = playing.track?.path }
            if onceFor != playing.track?.path { once = false; onceFor = nil; transition = .idle; return }
        }
        let other = decks[1 - playing.number]
        let spent = other.track == nil || states[other.number].position >= states[other.number].duration - 0.1 && !other.loading
        if spent { feed(other, other: playing, own: !auto) }
        if doneAt == nil {
            let waiting: Transition = other.track == nil || spent ? .failed(L("No next track.")) : !states[other.number].loaded ? .preparing : .armed
            if transition != waiting { transition = waiting }
        }
        // Nothing left to bring in: the last track plays to its end.
        guard !spent || other.loading, other.track != nil, states[other.number].loaded, let plan = plan() else { return }
        let status = states[playing.number]
        let left = (status.duration - status.position) / max(0.2, playing.tempo)
        // In a loop or played backwards, it is not on its way to its end.
        guard status.duration > 0, left <= plan.seconds + 0.3, playing.loop == nil, !playing.reverse else { return }
        begin(plan)
    }

    /// Seconds before the transition asked for starts, when one is.
    var countdown: Double? {
        guard automatic, fade == nil, let plan = plan() else { return nil }
        let playing = decks[plan.from], status = playing.status
        // Taken over by hand, or nothing to bring in: no transition is coming.
        guard !kept(playing), !spent(decks[1 - plan.from]), playing.loop == nil, !playing.reverse else { return nil }
        guard status.duration > 0 else { return nil }
        return max(0, (status.duration - status.position) / max(0.2, playing.tempo) - plan.seconds)
    }

    /// Puts the next track on a deck that has none to play: from its own list, else from the other's.
    /// `own`: only what waits in its own list, for a single transition asked for; the other list is left alone.
    private func feed(_ deck: BoothDeck, other: BoothDeck, own: Bool = false) {
        feeding = true
        defer { feeding = false }
        if let next = deck.following, next != deck.index { deck.load(at: next, forced: true); return }
        if own { return }
        guard deck.list.isEmpty || deck.following == nil, let next = other.following, other.list.count > (other.index ?? 0) + 1 else { return }
        // One list for two decks: the tracks are dealt in turn.
        let track = other.list.remove(at: next)
        deck.list.append(track)
        deck.load(at: deck.list.count - 1, forced: true)
    }

    /// Told once, thirty seconds before a track the room hears ends with nothing asked to follow it.
    private func warn(_ states: [DeckStatus]) {
        guard fade == nil, urgent == nil, let deck = outgoing, inRoom(deck), let track = deck.track else { return }
        // With a transition asked for, only the very last track of the set is worth a warning.
        if automatic, !spent(decks[1 - deck.number]) || decks[1 - deck.number].following != nil || (auto || deck.continues) && deck.following != nil { return }
        let status = states[deck.number]
        let left = (status.duration - status.position) / max(0.2, deck.tempo)
        let other = decks[1 - deck.number]
        // Far from its end again, it will be warned about again: the same track played twice is two tracks.
        if left > 31, warned == track.path { warned = nil }
        guard status.duration > 31, left < 30, left > 20, warned != track.path, !other.playing else { return }
        let ready = other.track != nil && states[other.number].loaded && !spent(other)
        // Its own list carries on by itself: nothing to worry about. A track still being read is waited for.
        if !ready, deck.continues && deck.following != nil || other.track != nil && !spent(other) { return }
        warned = track.path
        model?.toast(L("“%@” ends in 30 seconds", deck.title), ready ? L("Deck %@ is ready: “Mix now” brings it in.", other.letter) : L("No next track."), kind: .warning)
    }

    // MARK: Tempos found ahead of time

    /// Finds the tempo of tracks that were never on a deck, one after the other, in the background.
    func analyse(_ tracks: [LibraryTrack]) {
        let wanted = tracks.filter { $0.kind != nil && $0.kind != .ogg && BeatCache.grid(for: BeatCache.key($0)) == nil && !BeatCache.hopeless(BeatCache.key($0)) }.prefix(500)
        guard analysis == nil, !wanted.isEmpty else { return }
        let flag = BoothLoader.Flag()
        analysing = flag
        analysis = (0, wanted.count)
        let list = Array(wanted)
        Task.detached(priority: .utility) { [weak self] in
            for (offset, track) in list.enumerated() {
                if flag.cancelled { break }
                let result = await BoothLoader.read(track.url, into: WaveData(), flag: flag, tempoOnly: true) { _ in true }
                // A file that could not be read is tried again another time; one read through without a beat is not.
                if let result {
                    if let found = BeatGrid.detect(mono: result.mono, sampleRate: result.rate) { BeatCache.keep(found, for: BeatCache.key(track)) }
                    else if !flag.cancelled { BeatCache.giveUp(BeatCache.key(track)) }
                }
                await MainActor.run { [weak self] in self?.analysis = (offset + 1, list.count) }
            }
            await MainActor.run { [weak self] in self?.analysis = nil; self?.analysing = nil }
        }
    }

    func stopAnalysis() { analysing?.cancelled = true }
}
