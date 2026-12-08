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

    static func keep(_ grid: BeatGrid, for key: String) {
        lock.withLock {
            var grids = all()
            grids[key] = grid
            loaded = grids
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(grids).write(to: file, options: .atomic)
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

    init(engine: MixEngine) {
        self.engine = engine
        cueLeft = .allocate(capacity: BoothAudio.most); cueRight = .allocate(capacity: BoothAudio.most)
        cueLeft.initialize(repeating: 0, count: BoothAudio.most); cueRight.initialize(repeating: 0, count: BoothAudio.most)
    }

    deinit { cueLeft.deallocate(); cueRight.deallocate() }

    var running: Bool { main?.isRunning == true }
    var phonesRunning: Bool { phones?.isRunning == true }
    var voiceRunning: Bool { voice?.isRunning == true }

    private static var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)! }

    /// Starts the room on `room` (the output of the system when nil) and, when `headphones` names
    /// another output, the pre-listening there.
    func start(room: AudioDeviceID?, headphones: AudioDeviceID?) throws {
        stop()
        let mixer = engine, ring = cueRing, left = cueLeft, right = cueRight
        let made = AVAudioEngine()
        let source = AVAudioSourceNode(format: BoothAudio.format) { _, _, frames, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2, let one = buffers[0].mData, let two = buffers[1].mData else { return noErr }
            let count = min(Int(frames), BoothAudio.most)
            mixer.render(count: count, mainLeft: one.assumingMemoryBound(to: Float.self), mainRight: two.assumingMemoryBound(to: Float.self),
                         cueLeft: left, cueRight: right)
            ring.write(left: left, right: right, count: count)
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

    func add(_ tracks: [LibraryTrack], next: Bool = false) {
        let playable = tracks.filter { $0.kind != nil && $0.kind != .ogg }
        guard !playable.isEmpty else { booth.model?.message = L("No playable track."); return }
        let place = next ? (index.map { $0 + 1 } ?? 0) : list.count
        list.insert(contentsOf: playable, at: place)
        if track == nil { load(at: place) }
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

    func load(at target: Int, playing start: Bool = false, from seconds: Double? = nil) {
        guard list.indices.contains(target) else { return }
        index = target
        load(list[target], playing: start, from: seconds)
    }

    /// Puts a track on the deck. It can be played as soon as its first seconds are read.
    func load(_ new: LibraryTrack, playing start: Bool = false, from seconds: Double? = nil) {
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
        track = nil; cover = nil; wave = nil; samples = nil; grid = nil; loop = nil; playing = false; loading = false; index = nil
    }

    // MARK: Transport

    /// `atSpeed` starts at full speed at once, whatever the platter: for a start that must fall on a beat.
    func play(atSpeed: Bool = false) {
        guard track != nil else { return }
        booth.wake()
        booth.engine.setPlaying(number, true, atSpeed: atSpeed)
        playing = true
        booth.deckStarted()
    }

    func pause() {
        booth.engine.setPlaying(number, false)
        playing = false
    }

    func toggle() { if playing { pause() } else { play() } }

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
        if continues, !booth.auto, let next = following { load(at: next, playing: true) }
    }

    /// Takes the tempo of the other deck and falls in step with its beat.
    func sync() {
        let other = booth.decks[1 - number]
        guard let mine = grid, let theirs = other.bpm else { booth.model?.message = L("The tempo of one of the two tracks is not known yet."); return }
        let rate = BeatGrid.rate(from: mine.bpm, to: theirs)
        if abs(rate - 1) > range { range = abs(rate - 1) <= 0.16 ? 0.16 : 0.5 }
        pitch = min(1, max(-1, (rate - 1) / range))
        synced = true
        guard let their = other.grid, other.playing else { return }
        // In step: the same fraction of a beat on both.
        let here = status.position, there = other.status.position
        var apart = (their.beat(at: there) - their.beat(at: there).rounded(.down)) - (mine.beat(at: here) - mine.beat(at: here).rounded(.down))
        if apart > 0.5 { apart -= 1 } else if apart < -0.5 { apart += 1 }
        booth.engine.seek(number, to: max(0, here + apart * mine.period))
    }
}

/// Reads a file into samples, with its shape and what the tempo is found from.
enum BoothLoader {
    struct Result { var mono: [Float]; var rate: Double }

    /// `ready` is called once the first seconds are in `samples`; false from it gives up the reading.
    /// Raised from the main thread, read by the one that decodes.
    final class Flag: @unchecked Sendable { var cancelled = false }

    static func read(_ url: URL, into shape: WaveData, flag: Flag, ready: (TrackSamples) async -> Bool) async -> Result? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0, file.length > 0 else { return nil }
        // An hour and a half at most: a longer file is a recording of a set, not a track for a deck.
        let frames = min(Int(file.length) + Int(rate * 2), Int(rate * 5400))
        let samples = TrackSamples(rate: rate, capacity: frames)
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
        while samples.filled < frames {
            if flag.cancelled { return nil }
            do { try file.read(into: buffer, frameCount: chunk) } catch { break }
            let count = Int(buffer.frameLength)
            guard count > 0, let channels = buffer.floatChannelData else { break }
            let left = channels[0], right = format.channelCount > 1 ? channels[1] : channels[0]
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
    /// The two lists play by themselves, one deck fading into the other.
    @Published var auto = false { didSet { if !auto { fade = nil } } }
    @Published var autoBeats = 16.0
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
    private var fade: (from: Int, start: Date, seconds: Double)?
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
        #if DEBUG
        audio.silent = ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"] != nil
        #endif
        engine.update { $0 = mix }
        // A card plugged in or pulled out: the sound starts again on what is there.
        changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.outputsChanged() }
        }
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

    func refreshDevices() { devices = AudioDevice.all() }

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
            if let mine = deck.grid, let theirs = other.bpm {
                let wanted = (BeatGrid.rate(from: mine.bpm, to: theirs) - 1) / deck.range
                if abs(wanted) <= 1, abs(wanted - deck.pitch) > 0.0005 { deck.pitch = wanted }
            }
        }
        if auto { autoMix(states) }
        if recording != nil { drainTape() }

        // Nothing on screen and nothing playing for a while: the sound cards are let go.
        if shown || sounding || mix.micOn || recording != nil { idleSince = nil }
        else if let since = idleSince { if Date().timeIntervalSince(since) > 20 { sleep() } }
        else { idleSince = Date() }
    }

    // MARK: The mix that makes itself

    /// Feeds the deck that waits, and when the one playing nears its end, brings the other in on
    /// the beat, at the same tempo, while the crossfader goes across.
    private func autoMix(_ states: [DeckStatus]) {
        if let going = fade {
            let done = min(1, Date().timeIntervalSince(going.start) / max(0.5, going.seconds))
            let towards: Float = going.from == 0 ? 1 : 0
            mix.crossfader = going.from == 0 ? Float(done) : Float(1 - done)
            guard done >= 1 else { return }
            mix.crossfader = towards
            let old = decks[going.from], new = decks[1 - going.from]
            old.pause()
            // It is done with its track: left at its end, it is not brought in again.
            engine.seek(old.number, to: states[old.number].duration)
            fade = nil
            // The deck that came in goes back to its own tempo, little by little.
            new.synced = false
            Task { @MainActor [weak new] in
                for _ in 0..<60 {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard let new, abs(new.pitch) > 0.001 else { break }
                    new.pitch *= 0.92
                }
                new?.pitch = 0
            }
            feed(old, other: new)
            return
        }
        guard let playing = decks.first(where: { $0.playing }), decks.filter(\.playing).count == 1 else { return }
        let other = decks[1 - playing.number]
        let spent = other.track == nil || states[other.number].position >= states[other.number].duration - 0.1 && !other.loading
        if spent { feed(other, other: playing) }
        // Nothing left to bring in: the last track plays to its end.
        guard !spent || other.loading, other.track != nil, !other.loading || states[other.number].duration > 30 else { return }
        let status = states[playing.number]
        let period = playing.grid.map { $0.period / playing.tempo } ?? 0.5
        let seconds = autoBeats * period
        let left = (status.duration - status.position) / max(0.2, playing.tempo)
        guard status.duration > 0, left <= seconds + 0.3 else { return }
        // In: same tempo, on the beat, from its first beat.
        other.fader = 1; playing.fader = 1
        mix.crossfader = playing.number == 0 ? 0 : 1
        var start = other.cue
        if let mine = other.grid, let theirs = playing.grid {
            let rate = BeatGrid.rate(from: mine.bpm, to: theirs.bpm * playing.tempo)
            if abs(rate - 1) <= 0.5 {
                if abs(rate - 1) > other.range { other.range = abs(rate - 1) <= 0.16 ? 0.16 : 0.5 }
                other.pitch = (rate - 1) / other.range
            }
            let beat = theirs.beat(at: status.position)
            start = mine.first + (beat - beat.rounded(.down)) * mine.period
        }
        engine.seek(other.number, to: start)
        other.play(atSpeed: true)
        fade = (playing.number, Date(), seconds)
    }

    /// Puts the next track on a deck that has none to play: from its own list, else from the other's.
    private func feed(_ deck: BoothDeck, other: BoothDeck) {
        if let next = deck.following, next != deck.index { deck.load(at: next); return }
        guard deck.list.isEmpty || deck.following == nil, let next = other.following, other.list.count > (other.index ?? 0) + 1 else { return }
        // One list for two decks: the tracks are dealt in turn.
        let track = other.list.remove(at: next)
        deck.list.append(track)
        deck.load(at: deck.list.count - 1)
    }
}
