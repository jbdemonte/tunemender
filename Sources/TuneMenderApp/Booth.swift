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
    /// Read and written by the thread of the headphones only.
    private var pace = PhonesPace()
    /// How many frames the room hands over at a time, as the thread of the headphones last read it; `piece` is
    /// where the room writes it, under the lock neither thread ever waits for.
    private var roomPiece = 0
    private let piece: UnsafeMutablePointer<Int> = { let made = UnsafeMutablePointer<Int>.allocate(capacity: 1); made.initialize(to: 0); return made }()
    /// Screen captures make no sound.
    var silent = false
    /// How many times the mix took longer to compute than the time it lasts: each one may be heard as a click.
    private let late: UnsafeMutablePointer<Int>
    /// Guards `late`: the sound thread only ever tries it, and never waits.
    private let lateLock: UnsafeMutablePointer<os_unfair_lock>
    var dropouts: Int { os_unfair_lock_lock(lateLock); defer { os_unfair_lock_unlock(lateLock) }; return late.pointee }
    /// What the sound thread measured of itself: how many times it was called, the longest and the summed time of a
    /// computing in milliseconds, the longest delay of a call on the one before, and the time a call stands for.
    struct Timing { var calls = 0.0, longest = 0.0, total = 0.0, lateness = 0.0, budget = 0.0, last = 0.0, lateCalls = 0.0, lateAt = 0.0
                    /// The headphones: how many times they ran dry, how many times waiting sound was thrown away, and how
                    /// much sound waited for them, in frames.
                    var dry = 0.0, thrown = 0.0, waitingLeast = Double.infinity, waitingMost = 0.0, waitingTotal = 0.0, listens = 0.0 }
    private let timing: UnsafeMutablePointer<Timing> = { let made = UnsafeMutablePointer<Timing>.allocate(capacity: 1); made.initialize(to: Timing()); return made }()
    /// Read, and started again from nothing.
    func takeTiming() -> Timing {
        os_unfair_lock_lock(lateLock); defer { os_unfair_lock_unlock(lateLock) }
        let read = timing.pointee
        timing.pointee = Timing(); timing.pointee.last = read.last; late.pointee = 0
        return read
    }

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
        let mixer = engine, ring = cueRing, left = cueLeft, right = cueRight, late = self.late, lateLock = self.lateLock, timing = self.timing
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let nanoseconds = Double(base.numer) / Double(base.denom)
        let made = AVAudioEngine()
        let piece = self.piece
        let source = AVAudioSourceNode(format: BoothAudio.format) { _, _, frames, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2, let one = buffers[0].mData, let two = buffers[1].mData else { return noErr }
            let count = min(Int(frames), BoothAudio.most)
            let began = mach_absolute_time()
            mixer.render(count: count, mainLeft: one.assumingMemoryBound(to: Float.self), mainRight: two.assumingMemoryBound(to: Float.self),
                         cueLeft: left, cueRight: right)
            ring.write(left: left, right: right, count: count)
            // Told to the thread of the headphones without ever waiting for it.
            if os_unfair_lock_trylock(lateLock) { piece.pointee = count; os_unfair_lock_unlock(lateLock) }
            let took = Double(mach_absolute_time() - began) * nanoseconds / 1e6, budget = Double(count) / BoothAudio.rate * 1e3
            if os_unfair_lock_trylock(lateLock) {
                if took > budget { late.pointee += 1 }
                let start = Double(began) * nanoseconds / 1e6
                if timing.pointee.last > 0, timing.pointee.calls > 0 {
                    let late = start - timing.pointee.last - budget
                    if late > 3 { timing.pointee.lateCalls += 1 }
                    if late > timing.pointee.lateness { timing.pointee.lateness = late; timing.pointee.lateAt = start }
                }
                timing.pointee.last = start
                timing.pointee.calls += 1; timing.pointee.total += took; timing.pointee.longest = max(timing.pointee.longest, took); timing.pointee.budget = budget
                os_unfair_lock_unlock(lateLock)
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
            let waiting = ring.count
            var thrown = false, dry = false
            defer {
                if os_unfair_lock_trylock(lateLock) {
                    timing.pointee.listens += 1; timing.pointee.waitingTotal += Double(waiting)
                    timing.pointee.waitingLeast = min(timing.pointee.waitingLeast, Double(waiting)); timing.pointee.waitingMost = max(timing.pointee.waitingMost, Double(waiting))
                    if thrown { timing.pointee.thrown += 1 }
                    if dry { timing.pointee.dry += 1 }
                    os_unfair_lock_unlock(lateLock)
                }
            }
            // Two cards, two clocks: just enough is kept waiting for neither to run dry, and it is held there, so
            // that the headphones stay as close behind the room as they can.
            var taken = count
            if os_unfair_lock_trylock(lateLock) { self.roomPiece = piece.pointee; os_unfair_lock_unlock(lateLock) }
            switch self.pace.step(waiting: waiting, count: count, written: self.roomPiece, primed: self.primed) {
            case .wait:
                for index in 0..<count { outLeft[index] = 0; outRight[index] = 0 }
                return noErr
            case .start(let keep): ring.trim(to: keep); self.primed = true
            case .jump(let keep): ring.trim(to: keep); thrown = true
            case .drop: ring.skip(1)
            case .stretch: taken = count - 1
            case .plain: break
            }
            if ring.read(left: outLeft, right: outRight, count: taken) < taken {
                self.primed = false; dry = true
                if taken < count { outLeft[count - 1] = 0; outRight[count - 1] = 0 }
            } else if taken < count { outLeft[count - 1] = outLeft[count - 2]; outRight[count - 1] = outRight[count - 2] }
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
    /// Sent to the headphones.
    @Published var pfl = false { didSet { push() } }
    /// Let into the room. Put out, the deck is heard in the headphones alone, whatever its volume.
    @Published var room = true { didSet { push() } }
    /// Without headphones there is nowhere else to be heard: the room has the deck whatever is set.
    var open: Bool { room || !booth.phonesOn }
    /// The outputs changed: what the engine was told may no longer hold.
    func refresh() { push() }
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
    private(set) var previewing = false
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
            settings.filter = filter; settings.fader = fader; settings.cue = pfl; settings.room = open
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
        let playable = tracks.filter { $0.kind != nil && !OpenedFiles.isPiped($0.url) }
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
    /// `lost`: too far apart to be brought back without a jump, which only a press asks for.
    enum SyncState { case off, unavailable, tempo, locked, lost }

    var syncState: SyncState {
        let other = booth.decks[1 - number]
        guard let mine = grid, let theirs = other.grid, other.track != nil else { return .unavailable }
        guard synced else { return .off }
        // Asked for is not obtained: the two speeds are compared as they are now.
        let ratio = BeatGrid.rate(from: mine.bpm * tempo, to: theirs.bpm * other.tempo)
        guard abs(ratio - 1) < 0.004 else { return .off }
        guard playing, other.playing else { return .tempo }
        // Told by what keeps the two in step: in step only once the beats have fallen together for a while.
        switch follow.state {
        case .inStep: return .locked
        case .lost: return .lost
        case .tempo, .apart: return .tempo
        }
    }

    /// What keeps this deck in step with the other one while Sync is lit.
    var follow = BeatFollower()

    /// The Sync button: lit and out of step, a press falls back in step; lit otherwise, it gives the tempo back.
    func syncPressed() {
        if synced, syncState == .lost { align() } else if synced { synced = false } else { sync() }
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
        // Started by hand over a deck the room hears: nothing forbids it, and what it means is said once.
        let over = track != nil && booth.inRoom(booth.decks[1 - number]) && booth.transition != .running && booth.through(self) > 0.004
        // Following a deck that plays, it starts at full speed: a record that winds up would already be late.
        let joining = synced && booth.decks[1 - number].playing
        // Set in step first, then started: nothing is heard from where it was.
        if joining { align() }
        play(atSpeed: joining)
        // Only once it really plays: a track whose first seconds are not read yet has not started.
        if over, !booth.toldBoth, booth.engine.status(number).playing {
            booth.toldBoth = true
            booth.model?.toast(L("Both decks are playing."), L("The crossfader chooses which one is heard."), kind: .info, lasting: 2)
        }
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
        // A track that came to its end is seen to by the booth, for both decks together.
    }

    /// Takes the tempo of the other deck and falls in step with its beat.
    func sync() {
        let other = booth.decks[1 - number]
        guard let mine = grid, let theirs = other.bpm else { booth.model?.message = L("The tempo of one of the two tracks is not known yet."); return }
        let rate = BeatGrid.rate(from: mine.bpm, to: theirs)
        settling = nil
        if abs(rate - 1) > range { range = abs(rate - 1) <= 0.16 ? 0.16 : 0.5 }
        pitch = min(1, max(-1, (rate - 1) / range))
        // One deck follows the other: never each the other.
        if other.synced { other.synced = false }
        synced = true
        align()
    }

    /// Slides this deck by less than half a pulse so that its beats fall with those of the other one, when that one
    /// plays: measured as what keeps the two in step measures it, on both decks read at the same instant.
    private func align() {
        let other = booth.decks[1 - number]
        guard other.playing else { return }
        let states = booth.engine.statuses()
        var me = BeatFollower.Deck(), them = BeatFollower.Deck()
        me.position = states[number].heard; me.tempo = tempo; me.grid = grid
        them.position = states[other.number].heard; them.tempo = other.tempo; them.grid = other.grid
        guard let measured = BeatFollower.apart(me, them) else { return }
        var to = states[number].position + measured.gap
        // Before the start of the track there is nothing: the same place one pulse later is as much in step.
        while to < 0, measured.pulse > 0 { to += measured.pulse }
        booth.engine.seek(number, to: to)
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
    @Published var auto = false { didSet { if director.auto != auto { director.setAuto(auto); publish() } } }
    /// One transition is asked for, at the end of the track that plays.
    @Published private(set) var once = false
    @Published var autoBeats = (UserDefaults.standard.object(forKey: "boothAutoBeats") as? Double) ?? 16 {
        didSet { UserDefaults.standard.set(autoBeats, forKey: "boothAutoBeats") }
    }
    /// A deck whose Sync is lit is kept on the beat of the other one, not only at its tempo.
    @Published var follows = (UserDefaults.standard.object(forKey: "boothFollows") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(follows, forKey: "boothFollows") }
    }
    private var trims = [0.0, 0.0]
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
    @Published var keymap = BoothKeymap(defaults: .standard) {
        didSet { keymap.save(to: .standard) }
    }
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
    /// Decides how the booth goes from one deck to the other; the booth only does what it says.
    private var director = MixDirector()
    /// The deck a transition waits for while its file is read.
    @Published private(set) var urgent: Int?
    /// The automation itself is putting a track on a deck: not a hand replacing one.
    private var feeding = false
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
        #if DEBUG
        // To look at the booth as it is with headphones, on a Mac that has none.
        if ProcessInfo.processInfo.environment["TUNEMENDER_BOOTH_PHONES"] != nil { phonesOn = true }
        #endif
        decks.forEach { $0.refresh() }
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

    /// A deck starts: the player gives way, its panels and its scenes stay. Its queue stays too, in pause.
    func deckStarted() {
        onAir = true
        if model?.player.current != nil, carried == nil { model?.player.giveWay() }
    }

    /// The player starts: the decks give way.
    func playerStarted() {
        guard carried == nil else { return }
        // The player has the sound now: nothing the booth was waiting to start comes in over it.
        director.playerStarted(); publish()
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
        // The same reading of the mixer as the transitions: the only deck that plays, or of two the one the room
        // hears most, by the curve of the crossfader and the way of each to the room.
        decks[snapshot(light: true).outgoing ?? 0]
    }

    func heard(_ count: Int) -> (left: [Float], right: [Float], rate: Double) {
        let sound = engine.heard(count)
        return (sound.left, sound.right, BoothAudio.rate)
    }

    var words: (title: String, artist: String) { (live.title, live.track?.artist ?? "") }
    var clock: (position: Double, duration: Double) { let status = live.status; return (status.position, status.duration) }

    // MARK: Twenty times a second

    private func tick() {
        // Both read at the same instant: what keeps them in step compares their places.
        let states = engine.statuses()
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
                // The queue of the player is still there, in pause, when the Player page is come back to.
                player.giveWay()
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
        keepInStep(states)
        carry(out: director.tick(snapshot(states)))
        if recording != nil { drainTape() }

        // Nothing on screen and nothing playing for a while: the sound cards are let go.
        if shown || sounding || mix.micOn || recording != nil { idleSince = nil }
        else if let since = idleSince { if Date().timeIntervalSince(since) > 20 { sleep() } }
        else { idleSince = Date() }
    }

    /// The deck whose Sync is lit is played a touch faster or slower so that its beats stay on those of the other.
    private func keepInStep(_ states: [DeckStatus]) {
        func seen(_ deck: BoothDeck) -> BeatFollower.Deck {
            var one = BeatFollower.Deck(), status = states[deck.number]
            one.position = status.heard; one.speed = status.speed; one.playing = status.playing
            one.handled = status.handled; one.jumps = status.jumps
            one.tempo = deck.tempo; one.grid = deck.grid
            // In a loop or backwards it is no longer on the way the beats are counted.
            // Nor while Cue is held: what plays then is only being listened to.
            if deck.loop != nil || deck.reverse || deck.previewing { one.handled = true }
            return one
        }
        let now = ProcessInfo.processInfo.systemUptime
        for deck in decks {
            let trim: Double
            if deck.synced {
                trim = deck.follow.step(now: now, follower: seen(deck), leader: seen(decks[1 - deck.number]), follows: follows)
            } else {
                if deck.follow.state != .apart || deck.follow.trim != 0 { deck.follow.reset() }
                trim = 0
            }
            // Sent every time it is not nil: the engine drops it by itself the instant a hand takes the record.
            if trim != trims[deck.number] || trim != 0 { trims[deck.number] = trim; engine.setTrim(deck.number, trim) }
        }
    }

    // MARK: From one deck to the other

    /// How much of a deck the room is let to hear, from its fader and the crossfader: an estimate
    /// from what is set, not a measure of the sound.
    func through(_ deck: BoothDeck) -> Float { snapshot(light: true).through(deck.number) }

    /// Heard, however quietly: only what is shut does not count.
    func inRoom(_ deck: BoothDeck) -> Bool { deck.playing && through(deck) > 0.004 }

    /// The two decks as the director of transitions is shown them.
    /// `light`: only what the levels need, without asking the engine anything.
    private func snapshot(_ states: [DeckStatus]? = nil, light: Bool = false) -> MixView {
        var view = MixView()
        view.crossfader = mix.crossfader; view.sharp = mix.sharp; view.beats = autoBeats
        view.now = ProcessInfo.processInfo.systemUptime
        for deck in decks {
            var one = MixDeckView()
            one.path = deck.track?.path
            one.playing = deck.playing
            one.fader = deck.fader; one.room = deck.open
            if !light {
                let status = states?[deck.number] ?? deck.status
                one.loaded = status.loaded; one.buffered = status.buffered
                one.position = status.position; one.duration = status.duration; one.ended = states != nil && status.ended
                one.loading = deck.loading
                one.tempo = deck.tempo; one.grid = deck.grid; one.cue = deck.cue
                one.looping = deck.loop != nil; one.reverse = deck.reverse
                one.index = deck.index; one.count = deck.list.count; one.continues = deck.continues
                one.nextGrid = deck.following.flatMap { BeatCache.grid(for: BeatCache.key(deck.list[$0])) }
                one.nextPath = deck.following.map { deck.list[$0].path }
            }
            view.decks[deck.number] = one
        }
        return view
    }

    /// Does what the director decided, in the order it gave, then shows where things stand.
    private func carry(out orders: [MixOrder]) {
        for order in orders {
            switch order {
            case .seek(let deck, let seconds): engine.seek(deck, to: seconds)
            case .play(let deck, let atSpeed, let keeps):
                if keeps { decks[deck].keepPlaying() }
                decks[deck].play(atSpeed: atSpeed)
            case .pause(let deck): decks[deck].pause()
            case .crossfader(let value): if mix.crossfader != value { mix.crossfader = value }
            case .fader(let deck, let value): if decks[deck].fader != value { decks[deck].fader = value }
            case .room(let deck, let open): if decks[deck].room != open { decks[deck].room = open }
            case .tempo(let deck, let rate):
                let one = decks[deck]
                if abs(rate - 1) > one.range { one.range = abs(rate - 1) <= 0.16 ? 0.16 : 0.5 }
                one.pitch = (rate - 1) / one.range
            case .synced(let deck, let on): if decks[deck].synced != on { decks[deck].synced = on }
            case .cancelSettle(let deck): decks[deck].settling = nil
            case .settleTempo(let deck):
                let new = decks[deck]
                // The deck that came in goes back to its own tempo, little by little.
                new.settling = Task { @MainActor [weak new] in
                    for _ in 0..<60 {
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        guard !Task.isCancelled, let new, abs(new.pitch) > 0.001 else { return }
                        new.pitch *= 0.92
                    }
                    if !Task.isCancelled { new?.pitch = 0 }
                }
            case .loadNext(let deck, let start):
                guard let next = decks[deck].following else { break }
                feeding = true; decks[deck].load(at: next, playing: start, forced: true); feeding = false
            case .deal(let from, let to):
                // One list for two decks: the tracks are dealt in turn.
                guard let next = decks[from].following else { break }
                let track = decks[from].list.remove(at: next)
                decks[to].list.append(track)
                feeding = true; decks[to].load(at: decks[to].list.count - 1, forced: true); feeding = false
            case .endsSoon(let deck, let ready):
                model?.toast(L("“%@” ends in 30 seconds", decks[deck].title), ready ? L("Deck %@ is ready: “Mix now” brings it in.", decks[1 - deck].letter) : L("No next track."), kind: .warning)
            }
        }
        publish()
    }

    /// What the screen reads of the director, told only when it changed.
    private func publish() {
        if once != director.once { once = director.once }
        if auto != director.auto { auto = director.auto }
        if abs(progress - director.progress) > 0.0001 { progress = director.progress }
        let now: Transition
        switch director.phase {
        case .idle: now = .idle
        case .preparing: now = .preparing
        case .armed: now = .armed
        case .running: now = .running
        case .done: now = .done
        case .cancelled: now = .cancelled
        case .failed(.noNext): now = .failed(L("No next track."))
        case .failed(.notReady(let playing)): now = .failed(L("The next track is not ready: “%@” plays to its end.", decks[playing].title))
        }
        if transition != now { transition = now }
        if urgent != director.pending { urgent = director.pending }
    }

    /// A deck whose track is not to be replaced by a slip of the hand.
    /// The deck about to come in is kept too, in the last seconds before a transition asked for starts.
    func guards(_ deck: BoothDeck) -> Bool { director.guards(deck.number, snapshot()) }

    /// The deck the room listens to, when there is one.
    var outgoing: BoothDeck? { snapshot(light: true).outgoing.map { decks[$0] } }

    /// What a transition from the deck that plays would be: how long, and whether the two tempos can be married,
    /// never longer than what the track coming in has to play from its starting point.
    func plan() -> MixDirector.Plan? { director.plan(snapshot()) }

    /// Why a transition cannot start now, or nil when it can.
    var obstacle: String? {
        switch director.obstacle(snapshot()) {
        case nil: return nil
        case .nothingPlays: return L("Start a track first.")
        case .noTrack(let deck): return L("Put a track on deck %@ first.", decks[deck].letter)
        case .stillReading(let deck): return L("The track of deck %@ is still being read.", decks[deck].letter)
        case .bothPlay: return L("Both decks are playing: the crossfader is yours.")
        }
    }

    /// What a deck that waits says while the other one has the room: it can be brought in, it is being read
    /// for a transition already asked for, or something stands in the way.
    /// `reading`: it can be asked for, and will come in once more of its file is read.
    /// `queued`: left at the end of its track, with the next of its list to bring in.
    enum Waiting: Equatable { case ready, queued, reading, preparing, blocked(String) }

    func waiting(_ deck: BoothDeck) -> Waiting? {
        guard deck.track != nil, !deck.playing, inRoom(decks[1 - deck.number]), transition != .running else { return nil }
        if urgent == deck.number { return .preparing }
        if let obstacle { return .blocked(obstacle) }
        if spent(deck) { return .queued }
        return director.startsNow(snapshot()) ? .ready : .reading
    }

    /// The deck “Mix now” would bring in, when it has something to bring.
    var incoming: BoothDeck? {
        // While a fade runs the louder deck changes sides: nothing is named until a new one can be asked for.
        guard transition != .running, let from = outgoing else { return nil }
        let other = decks[1 - from.number]
        // Left at its end, what it brings is the next of its list; with none, there is nowhere to go.
        return spent(other) ? (other.following != nil ? other : nil) : other
    }

    /// Said once since the app started: two decks playing together is a choice, not a mistake.
    var toldBoth = false

    /// Goes to the other deck now.
    func mixNow() { carry(out: director.mixNow(snapshot())) }

    /// Asks for one transition at the end of the track, or takes the request back.
    func arm() { director.arm(snapshot()); publish() }

    /// Before it starts, the transition asked for is dropped. While it runs, the deck that was
    /// leaving comes back, unless it has nothing left to play.
    func cancelTransition() { director.cancel(snapshot()); publish() }

    /// Nothing left to bring in from this deck: empty, or left at the end of its track.
    func spent(_ deck: BoothDeck) -> Bool { snapshot().decks[deck.number].spent }

    /// A track is put by hand on a deck a transition was using: the transition is over, where it stands.
    func replacing(_ deck: BoothDeck) {
        guard !feeding else { return }
        carry(out: director.replaced(snapshot(), deck: deck.number))
    }

    /// A hand on the crossfader takes over: the automation stops where the crossfader is, both decks play on.
    func takeCrossfader(_ value: Float) {
        // Only the two tracks are looked at, and only when a fade is there to be taken over: a slider dragged asks the engine nothing.
        if director.fading { director.crossfaderTaken(snapshot(light: true)) }
        mix.crossfader = value
        publish()
    }

    /// Seconds before the transition asked for starts, when one is.
    var countdown: Double? { director.countdown(snapshot()) }

    // MARK: Tempos found ahead of time

    /// Finds the tempo of tracks that were never on a deck, one after the other, in the background.
    func analyse(_ tracks: [LibraryTrack]) {
        let wanted = tracks.filter { $0.kind != nil && !OpenedFiles.isPiped($0.url) && BeatCache.grid(for: BeatCache.key($0)) == nil && !BeatCache.hopeless(BeatCache.key($0)) }.prefix(500)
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
