import SwiftUI
import AVFoundation
import CoreAudio
import UniformTypeIdentifiers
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

    /// The last overview made: the same width and length asked again only adds what was read since.
    private var kept: (columns: Int, all: Int, read: Int, slice: Slice)?

    /// The whole track in `columns` slots, each the loudest of what it covers.
    func overview(columns: Int, total: Int) -> Slice {
        lock.withLock {
            let all = max(total, loud.count, 1)
            var result: Slice, from = 0
            // The view asks many times a second. Going through a long track each time kept the main
            // thread busy and made the thread that reads the file wait for the lock.
            if let kept, kept.columns == columns, kept.all == all, kept.read <= loud.count {
                result = kept.slice; from = kept.read
            } else {
                result = Slice(loud: .init(repeating: 0, count: columns), low: .init(repeating: 0, count: columns),
                               mid: .init(repeating: 0, count: columns), high: .init(repeating: 0, count: columns))
            }
            for index in from..<loud.count {
                let slot = min(columns - 1, index * columns / all)
                result.loud[slot] = max(result.loud[slot], loud[index]); result.low[slot] = max(result.low[slot], low[index])
                result.mid[slot] = max(result.mid[slot], mid[index]); result.high[slot] = max(result.high[slot], high[index])
            }
            kept = (columns, all, loud.count, result)
            return result
        }
    }
}

/// What the booth remembers of each track, kept in the app's own folder and never in the music:
/// its tempo, its key, its cue point, its marks, its last loop, its note and its balance.
enum BeatCache {
    private static let store = BoothTrackStore(file: LibraryIndex.supportDirectory.appendingPathComponent("beats.json"))

    /// The same key the tempo cache has always used: a moved or changed file is another track.
    static func key(_ track: LibraryTrack) -> String { BoothTrackFile.id(track) }

    static func file(for key: String) -> BoothTrackFile? { store.record(key) }
    static func file(for track: LibraryTrack) -> BoothTrackFile? { store.record(key(track)) }
    static func grid(for key: String) -> BeatGrid? { store.record(key)?.grid }

    static func update(_ track: LibraryTrack, _ edit: (inout BoothTrackFile) -> Void) {
        store.update(key(track), edit)
    }

    static func update(for key: String, _ edit: (inout BoothTrackFile) -> Void) {
        store.update(key, edit)
    }

    /// Grows with every sheet kept: what is sorted by tempo or key knows when to sort again.
    static var revision: Int { store.revision }

    /// Tracks in which no beat was found, for as long as the app runs: they are not tried again and again.
    private static let lock = NSLock()
    private static var none: Set<String> = []
    static func hopeless(_ key: String) -> Bool { lock.withLock { none.contains(key) } }
    static func giveUp(_ key: String) { lock.withLock { _ = none.insert(key) } }

    /// Keeps a tempo, found or corrected by hand, with the rest of the track's sheet.
    static func keep(_ grid: BeatGrid, for key: String) {
        store.update(key) { $0.grid = grid; $0.beatChecked = true }
    }

    /// Writes at once what was waiting to be written, after any write under way: called as the app quits.
    static func flush() { store.flush() }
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
    private var roomNodes: RoomNodes?

    /// Downstream of the mix, its recording and the feed to the headphones.
    @MainActor private final class RoomNodes {
        let eq = AVAudioUnitEQ.playbackEqualiser()
        let limiter = AVAudioUnitEffect.peakLimiter()
        let master = AVAudioMixerNode()

        private var equaliser: Equaliser?

        func apply(_ player: Player?) {
            let sound = player?.equaliser ?? Equaliser()
            if sound != equaliser {
                // Engage protection before enabling gain, release it only after bypassing the EQ.
                if !sound.bypassed { limiter.bypass = false }
                eq.apply(sound)
                if sound.bypassed { limiter.bypass = true }
                equaliser = sound
            }
            master.pan = Float(player?.shaping.balance ?? 0)
            master.outputVolume = player?.volume ?? 1
        }
    }

    @MainActor func applyPlayerSound(_ player: Player) {
        roomNodes?.apply(player)
    }

    private var phones: AVAudioEngine?
    private var voice: AVAudioEngine?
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
    /// With one output, the room on the left and the pre-listening on the right. Read on the sound thread,
    /// written only by `start` once the previous engine is stopped.
    private let split: UnsafeMutablePointer<Bool>
    /// What the booth asks for; `start` decides whether it applies (one output only).
    var splitCue = false
    /// Whether the room and the pre-listening share the one output now, as `start` set it.
    var splitInEffect: Bool { split.pointee }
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
        split = .allocate(capacity: 1); split.initialize(to: false)
    }

    deinit {
        // The sound threads read what follows: they are stopped first.
        stop(); voice?.stop()
        cueLeft.deallocate(); cueRight.deallocate(); late.deallocate(); lateLock.deallocate(); split.deallocate()
        piece.deinitialize(count: 1); piece.deallocate()
        timing.deinitialize(count: 1); timing.deallocate()
    }

    var running: Bool { main?.isRunning == true }
    /// One of the booth's own engines (room, headphones, microphone).
    func owns(_ engine: ObjectIdentifier) -> Bool {
        [main, phones, voice].contains { $0.map(ObjectIdentifier.init) == engine }
    }
    var phonesRunning: Bool { phones?.isRunning == true }
    var voiceRunning: Bool { voice?.isRunning == true }

    private static var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)! }

    /// Starts the room on `room` (the output of the system when nil) and, when `headphones` names
    /// another output, the pre-listening there.
    /// What a start really opened: the room's output (after any fall back), the headphones' when their
    /// engine runs, and whether a second output asked for would not open.
    struct Opened: Equatable {
        var room: AudioDeviceID?
        var phones: AudioDeviceID?
        var phonesFailed = false
    }

    @MainActor @discardableResult
    func start(room: AudioDeviceID?, headphones: AudioDeviceID?, following player: Player?) throws -> Opened {
        stop()
        let made = AVAudioEngine()
        // The room's output, as it really is: the one asked for, or the system's when it would not open.
        var roomOutput = room ?? AudioDevice.defaultOutput
        if let room {
            do { try made.outputNode.auAudioUnit.setDeviceID(room) } catch { roomOutput = AudioDevice.defaultOutput }
        }
        if made.outputNode.auAudioUnit.deviceID != 0 { roomOutput = made.outputNode.auAudioUnit.deviceID }
        // Two outputs only when the headphones are really another one; otherwise the pre-listening is
        // in the room's output (split) or nowhere: never a second engine on the same card.
        let twoOutputs = headphones != nil && headphones != roomOutput
        // Split cue is for one output alone: a second output always hears the pre-listening whole.
        let splitBox = split
        splitBox.pointee = splitCue && !twoOutputs
        // A ring of its own for each pair of engines: nothing of a former set-up is ever heard, and
        // nothing is written when no second output reads it.
        let ring: SoundRing? = twoOutputs ? SoundRing(capacity: 32_768) : nil
        let mixer = engine, left = cueLeft, right = cueRight, late = self.late, lateLock = self.lateLock, timing = self.timing
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let nanoseconds = Double(base.numer) / Double(base.denom)
        let piece = self.piece
        let source = AVAudioSourceNode(format: BoothAudio.format) { _, _, frames, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2, let one = buffers[0].mData, let two = buffers[1].mData else { return noErr }
            let count = min(Int(frames), BoothAudio.most)
            let mainLeft = one.assumingMemoryBound(to: Float.self), mainRight = two.assumingMemoryBound(to: Float.self)
            let began = mach_absolute_time()
            mixer.render(count: count, mainLeft: mainLeft, mainRight: mainRight, cueLeft: left, cueRight: right)
            if splitBox.pointee {
                // One output, one cable in Y: the room is mono on the left, the pre-listening mono on the right.
                for index in 0..<count {
                    let room = (mainLeft[index] + mainRight[index]) * 0.5
                    let phones = (left[index] + right[index]) * 0.5
                    mainLeft[index] = room
                    mainRight[index] = phones
                }
            }
            ring?.write(left: left, right: right, count: count)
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
        let nodes = RoomNodes()
        made.attach(source)
        made.attach(nodes.eq)
        made.attach(nodes.limiter)
        made.attach(nodes.master)
        made.connect(source, to: nodes.eq, format: BoothAudio.format)
        made.connect(nodes.eq, to: nodes.limiter, format: BoothAudio.format)
        made.connect(nodes.limiter, to: nodes.master, format: BoothAudio.format)
        made.connect(nodes.master, to: made.mainMixerNode, format: BoothAudio.format)
        nodes.limiter.configurePeakLimiter()
        made.mainMixerNode.outputVolume = 0
        do { try made.start() } catch {
            // Nothing runs: nothing is said to be split.
            splitBox.pointee = false
            throw error
        }
        main = made
        roomNodes = nodes
        #if DEBUG
        // TUNEMENDER_BOOTH_TAPE names a file: what the room hears is written there, as a WAV of Float32.
        if let path = ProcessInfo.processInfo.environment["TUNEMENDER_BOOTH_TAPE"], !path.isEmpty {
            let format = made.mainMixerNode.outputFormat(forBus: 0)
            let file = try? AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: format.settings,
                                        commonFormat: .pcmFormatFloat32, interleaved: false)
            let lock = NSLock()
            made.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
                lock.lock(); defer { lock.unlock() }
                try? file?.write(from: buffer)
            }
        }
        #endif

        // The input bus carrying the balance is initialized when the engine starts.
        nodes.apply(splitInEffect ? nil : player)
        made.mainMixerNode.outputVolume = silent ? 0 : 1
        guard let headphones, let ring, twoOutputs else { return Opened(room: roomOutput) }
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
            return Opened(room: roomOutput, phones: headphones)
        } catch {
            // The room plays on without pre-listening.
            phones = nil
            return Opened(room: roomOutput, phonesFailed: true)
        }
    }

    func stop() {
        main?.stop(); main = nil; roomNodes = nil
        phones?.stop(); phones = nil
        // Stopped: nothing is split any more. Written only here and in `start`, with no engine running.
        split.pointee = false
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
    @Published var list: [LibraryTrack] = [] { didSet { saveList() } }
    @Published var index: Int?
    @Published private(set) var track: LibraryTrack?
    @Published private(set) var cover: CGImage?
    @Published private(set) var loading = false
    @Published private(set) var wave: WaveData?
    @Published var grid: BeatGrid? { didSet { pushPeriod() } }
    /// The key of the track, with how sure the analysis was; nil until it is looked for.
    @Published var key: KeyFinder.Result?
    /// At the end of a track, the next of the list starts by itself.
    @Published var continues = UserDefaults.standard.object(forKey: "boothContinues") as? Bool ?? true {
        didSet { UserDefaults.standard.set(continues, forKey: "boothContinues") }
    }

    /// The tempo slider, from -1 to 1 of its range.
    @Published var pitch = 0.0 { didSet { push() } }
    @Published var range = 0.08 { didSet { push() } }
    @Published var keylock = false { didSet { push() } }
    /// The key moved by whole semitones, independent of the tempo: -6...6. Moving it lights Key lock.
    @Published var keyShift = 0.0 {
        didSet { if abs(keyShift) > 0.0001 { keylock = true }; push() }
    }
    @Published var reverse = false { didSet { push() } }
    /// A loop, a scratch, reverse or a brake lets the track go on silently: it is found where it would be.
    @Published var slip = false { didSet { push() } }
    /// How many beats ◀ and ▶ jump by: 1, 2, 4, 8, 16 or 32.
    @Published var jumpBeats = 4.0
    /// The tempo of the taps so far, proposed for the track.
    @Published private(set) var tapBPM: Double?
    @Published var gain: Float = 1 { didSet { push() } }
    /// The balancing correction of the track, in decibels: from its tags or measured on its sound.
    @Published var balanceDB: Double?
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
    /// Headphones lost while mixing are another matter: a deck kept out of the room stays out of it
    /// (it was being prepared), until the headphones come back or its room button is pressed.
    var open: Bool { room || (!booth.phonesOn && !booth.phonesLost) }
    /// The outputs changed: what the engine was told may no longer hold.
    func refresh() { push() }
    /// A vinyl record with its inertia, or a CD player that starts and stops at once.
    /// The large waveform of this deck dragged by hand: heard under the hand as a record is, or moved in silence.
    @Published var waveScratch: Bool { didSet { UserDefaults.standard.set(waveScratch, forKey: "boothWaveScratch\(number)") } }
    @Published var vinyl: Bool { didSet { UserDefaults.standard.set(vinyl, forKey: "boothVinyl\(number)"); push() } }
    @Published var loop: ClosedRange<Double>? { didSet { push() } }
    @Published var loopBeats = 4.0
    /// The last loop set on this track, offered again beside the loop button, never active by itself.
    @Published var suggestedLoop: BoothTrackFile.Loop?
    /// Where the cue button comes back to, and the eight marks.
    @Published var cue = 0.0
    @Published var marks: [Double?] = Array(repeating: nil, count: 8)
    /// What the hand called each mark; empty when it has no name.
    @Published var markNames: [String] = Array(repeating: "", count: 8)
    /// Follows the tempo of the other deck.
    @Published var synced = false
    @Published private(set) var playing = false
    /// The cue button held down plays from the cue point for as long as it is held.
    private(set) var previewing = false
    private var loadTicket = 0
    /// Told to a reading that another track took the place of: it stops there.
    private var reading: BoothLoader.Flag?
    private var samples: TrackSamples?
    /// The manual loop being played, and the last one set: Exit / Reloop finds it again.
    private var manualIn: Double?
    private var manualLoop: ClosedRange<Double>?
    /// A held loop roll, and whether Slip was on before it.
    private var rolling = false
    private var rollWasSlip = false
    private var taps = TapTempo()

    init(number: Int, booth: Booth) {
        self.number = number
        self.booth = booth
        vinyl = UserDefaults.standard.object(forKey: "boothVinyl\(number)") as? Bool ?? true
        waveScratch = UserDefaults.standard.bool(forKey: "boothWaveScratch\(number)")
        range = UserDefaults.standard.object(forKey: "boothRange") as? Double ?? 0.08
    }

    var tempo: Double { 1 + pitch * range }
    /// The tempo as it is heard now, or nil when the beat of the track is not known.
    var bpm: Double? { grid.map { $0.bpm * tempo } }
    /// The key written for the track, whatever it is heard as now.
    var storedKey: MusicalKey? { key?.key }
    /// The key as this deck sounds it: moved by the key shift, and by the tempo when the pitch is not kept.
    var effectiveKey: MusicalKey? {
        storedKey.map { KeyFinder.effective($0, keyShift: keyShift, keylock: keylock, tempo: tempo) }
    }
    var status: DeckStatus { booth.engine.status(number) }
    var title: String { track.map { $0.title.isEmpty ? (($0.path as NSString).lastPathComponent as NSString).deletingPathExtension : $0.title } ?? "" }

    private func push() {
        let vinyl = self.vinyl
        booth.engine.update(number) { settings in
            settings.tempo = tempo; settings.keylock = keylock; settings.keyShift = keyShift; settings.reverse = reverse
            settings.slip = slip
            settings.gain = gain; settings.low = low; settings.mid = mid; settings.high = high
            settings.balance = booth.evenLevel ? TrackGain.balanceFactor(decibels: balanceDB ?? 0) : 1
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
        // A deck reads everything the player reads: macOS reads WAV, AIFF, CAF and M4B itself,
        // ffmpeg reads the rest. Without ffmpeg those files are not put on a deck at all.
        let playable = tracks.filter { !OpenedFiles.isPiped($0.url) || PlayQueue.canDecode($0.url) }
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

    /// The queue is kept from one launch to the next, unless the setting says otherwise.
    private func saveList() {
        guard (UserDefaults.standard.object(forKey: "boothKeepLists") as? Bool) ?? true else { return }
        UserDefaults.standard.set(list.map(\.id), forKey: "boothUpNext\(number)")
    }

    /// Puts back the queue saved at the last launch, as far as the collection still holds it.
    func restoreList(from catalog: BrowserCatalog) {
        guard list.isEmpty else { return }
        let paths = UserDefaults.standard.stringArray(forKey: "boothUpNext\(number)") ?? []
        guard !paths.isEmpty else { return }
        var seen = Set<String>()
        list = paths.compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return catalog.byPath[id]
        }
    }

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
        wave = nil; samples = nil; loop = nil; playing = false; previewing = false
        if rolling { slip = rollWasSlip }
        rolling = false; manualIn = nil; manualLoop = nil
        tapBPM = nil; taps.reset()
        let cacheKey = BeatCache.key(new)
        let sheet = BeatCache.file(for: cacheKey)
        grid = sheet?.grid
        key = sheet?.key
        balanceDB = sheet?.gainDB
        cue = sheet?.cue ?? 0
        marks = sheet?.marks.map { $0?.position } ?? Array(repeating: nil, count: 8)
        markNames = sheet?.marks.map { $0?.name ?? "" } ?? Array(repeating: "", count: 8)
        loopBeats = min(32, max(0.125, sheet?.loop?.beats ?? 4))
        suggestedLoop = sheet?.loop
        loading = true
        let shape = WaveData()
        wave = shape
        let url = new.url, number = self.number, engine = booth.engine
        let known = grid != nil
        let knownKey = sheet?.key != nil
        let knownBalance = sheet?.gainDB != nil
        let hadCue = sheet?.cue != nil
        // A deck reads what the player reads: the file formats ffmpeg decodes go through it too.
        let ffmpeg = booth.model?.converter?.ffmpeg, retro = new.retro
        Task.detached(priority: .userInitiated) { [weak self] in
            // The correction in the tags costs one read of the file, off the main thread.
            let tagBalance = knownBalance ? nil : TrackGain.decibels(of: url)
            var started = false
            let result = await BoothLoader.read(url, into: shape, flag: flag, ffmpeg: ffmpeg, retro: retro) { samples in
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
            let foundKey = knownKey || flag.cancelled ? nil : result.map { KeyFinder.detect(mono: $0.mono, sampleRate: $0.rate) }
            // The tags come first; without them, the level is measured on the sound that was read.
            let balance = knownBalance ? nil : (tagBalance ?? result.flatMap { TrackGain.balancing(mono: $0.mono, sampleRate: $0.rate) })
            if let found { BeatCache.keep(found, for: cacheKey) }
            // An unknown key is kept too: a track is not analysed again at every load.
            if let foundKey { BeatCache.update(new) { $0.key = foundKey } }
            if let balance { BeatCache.update(new) { $0.gainDB = balance } }
            await MainActor.run { [weak self] in
                guard let self, self.loadTicket == ticket else { return }
                self.loading = false
                if result == nil { self.booth.model?.message = L("Cannot play: %@.", url.lastPathComponent); self.unload(); return }
                if let found { self.grid = found }
                if let foundKey { self.key = foundKey }
                if let balance { self.balanceDB = balance; self.push() }
                // Without a place asked for, the cue point is the first beat, unless the track has one.
                if seconds == nil, !self.playing, !hadCue, let grid = self.grid, self.cue == 0 {
                    self.cue = grid.first
                    self.saveCue()
                    if self.status.position == 0 { engine.seek(number, to: grid.first) }
                }
            }
        }
    }

    func unload() {
        loadTicket += 1
        reading?.cancelled = true; reading = nil
        booth.engine.load(number, nil)
        if rolling { slip = rollWasSlip }
        rolling = false; manualIn = nil; manualLoop = nil
        tapBPM = nil; taps.reset()
        track = nil; cover = nil; wave = nil; samples = nil; grid = nil; key = nil; balanceDB = nil
        loop = nil; suggestedLoop = nil
        cue = 0; marks = Array(repeating: nil, count: 8); markNames = Array(repeating: "", count: 8)
        playing = false; loading = false
    }

    // MARK: What is set

    /// A setting that is not where it rests: said on the deck, since it acts even when its control is hidden.
    enum Active: Hashable {
        case gain, low, mid, high, filter, loop, reverse, keylock, keyShift, slip, effect(Int)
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
        if abs(keyShift) > 0.1 { found.append(.keyShift) }
        if slip { found.append(.slip) }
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
        case .keyShift: keyShift = 0
        case .slip: slip = false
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
        // At the end of the track there is nothing left to play: it starts again from its starting point.
        if atEnd, !reverse { booth.engine.seek(number, to: usableCue) }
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
        // A track that came to its end is brought back to its starting point: the end is never taken as one.
        if !playing, atEnd {
            if cue != usableCue { cue = usableCue; saveCue() }
            booth.engine.seek(number, to: cue)
            return
        }
        if playing && !previewing {
            pause()
            booth.engine.seek(number, to: cue)
        } else if abs(here - cue) > 0.02 {
            cue = quantized(here)
            saveCue()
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

    /// On the nearest beat when the beat is known and Quantize is on.
    private func quantized(_ seconds: Double) -> Double {
        guard let grid, booth.quantize else { return seconds }
        return grid.nearest(to: seconds)
    }

    func seek(to seconds: Double) { booth.engine.seek(number, to: seconds) }

    /// The track stands at its end, where Play would stop at once.
    private var atEnd: Bool { let now = status; return now.duration > 0 && now.position >= now.duration - 0.05 }
    /// The starting point, or the beginning when it was left at the very end of the track.
    private var usableCue: Double { let length = status.duration; return length > 0 && cue >= length - 0.05 ? 0 : cue }

    /// A tap on the tempo button: the run of taps proposes a tempo for the track.
    func tap() {
        let bpm = taps.tap(at: ProcessInfo.processInfo.systemUptime)
        tapBPM = bpm
    }

    /// The tempo tapped is kept for the track, on the beat where its first beat already sits.
    func keepTapTempo() {
        guard let bpm = tapBPM else { return }
        let first = grid?.first ?? cue
        correctGrid { _ in BeatGrid(bpm: bpm, first: first) }
        tapBPM = nil
        taps.reset()
    }

    /// The grid moves by a few milliseconds, kept with the track.
    func nudgeGrid(_ seconds: Double) {
        correctGrid { $0.shifted(by: seconds) }
    }

    /// A tempo corrected by hand is kept with the track, exactly as one found by analysis is.
    func correctGrid(_ change: (BeatGrid) -> BeatGrid) {
        guard let grid else { return }
        let changed = change(grid)
        self.grid = changed
        if let track { BeatCache.update(track) { $0.grid = changed; $0.beatChecked = true } }
    }

    /// The cue point is kept with the track: a track is found ready where it was left.
    func saveCue() {
        let place = cue
        if let track { BeatCache.update(track) { $0.cue = place } }
    }

    /// A mark: put where the track is when it is free, gone back to when it is set.
    func mark(_ slot: Int) {
        guard track != nil, marks.indices.contains(slot) else { return }
        if let place = marks[slot] { booth.engine.seek(number, to: place) }
        else {
            marks[slot] = quantized(status.position)
            saveMarks()
        }
    }

    /// The name of a mark, as given by the hand: 24 letters at most, kept with the track.
    func nameMark(_ slot: Int, _ name: String) {
        guard let track, marks.indices.contains(slot) else { return }
        let short = String(name.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(24))
        markNames[slot] = short
        BeatCache.update(track) { sheet in
            guard let position = marks[slot] else { return }
            sheet.marks[slot] = BoothTrackFile.Mark(position, name: short)
        }
    }

    /// Right-click › Remove this mark.
    func removeMark(_ slot: Int) {
        guard marks.indices.contains(slot) else { return }
        marks[slot] = nil
        markNames[slot] = ""
        saveMarks()
    }

    private func saveMarks() {
        guard let track else { return }
        let positions = marks
        BeatCache.update(track) { sheet in
            for slot in 0..<8 {
                if let position = positions[slot] {
                    sheet.marks[slot] = BoothTrackFile.Mark(position, name: sheet.marks[slot]?.name ?? "")
                } else { sheet.marks[slot] = nil }
            }
        }
    }

    /// Starts a loop of so many beats from where the track is, or lets go of the one going.
    func toggleLoop() {
        guard track != nil else { return }
        if loop != nil {
            let place = status.position
            loop = nil
            // Letting a loop go on the beat, unless Slip takes the track where it would have gone.
            if booth.quantize, !slip, let grid { booth.engine.seek(number, to: grid.nearest(to: place)) }
            return
        }
        let period = grid?.period ?? 0.5
        let start = booth.quantize ? quantized(status.position) : (grid.map { $0.previous(before: status.position + $0.period * 0.1) } ?? status.position)
        loop = start...(start + loopBeats * period)
        saveLoop()
    }

    /// The size chosen in the row of 1/8 to 32 beats; an active loop takes it at once.
    func setLoopBeats(_ beats: Double) {
        loopBeats = min(32, max(0.125, beats))
        if let loop {
            let period = grid?.period ?? 0.5
            self.loop = loop.lowerBound...(loop.lowerBound + loopBeats * period)
            saveLoop()
        }
    }

    func resizeLoop(_ factor: Double) { setLoopBeats(loopBeats * factor) }

    /// Manual loop: In and Out mark its two ends; Exit / Reloop lets it go or brings it back.
    func loopIn() {
        guard track != nil else { return }
        let start = quantized(status.position)
        manualIn = start
        if let loop, start < loop.upperBound - 0.01 {
            self.loop = start...loop.upperBound
            loopBeats = (loop.upperBound - start) / (grid?.period ?? 0.5)
            saveLoop()
        }
    }

    func loopOut() {
        guard track != nil else { return }
        let end = quantized(status.position)
        let start = manualIn ?? loop?.lowerBound ?? end
        guard end > start + 0.01 else { return }
        loopBeats = (end - start) / (grid?.period ?? 0.5)
        let range = start...end
        manualLoop = range
        loop = range
        saveLoop()
        booth.engine.seek(number, to: start)
    }

    func exitOrReloop() {
        guard track != nil else { return }
        if loop != nil {
            let place = status.position
            loop = nil
            if booth.quantize, !slip, let grid { booth.engine.seek(number, to: grid.nearest(to: place)) }
        } else if let manualLoop {
            loop = manualLoop
            booth.engine.seek(number, to: manualLoop.lowerBound)
        }
    }

    /// ◀ and ▶: `beats` beats at once, on the grid when Quantize is on. Inside a loop, the loop moves.
    func jump(by beats: Double) {
        guard track != nil else { return }
        let period = grid?.period ?? 0.5
        let delta = beats * period
        if let loop {
            var start = loop.lowerBound + delta, end = loop.upperBound + delta
            let duration = status.duration
            if duration > 0 {
                if start < 0 { end -= start; start = 0 }
                if end > duration { start -= end - duration; end = duration }
            }
            guard start >= 0, end > start + 0.01 else { return }
            self.loop = start...end
            let place = min(max(status.position + delta, start), max(start, end - 0.01))
            booth.engine.seek(number, to: place)
            return
        }
        if booth.quantize, let grid {
            booth.engine.seek(number, to: grid.jump(from: status.position, by: beats, within: status.duration))
        } else {
            let target = status.position + delta
            booth.engine.seek(number, to: min(max(0, target), max(0, status.duration)))
        }
    }

    /// A held loop roll: a loop of these beats while the button is held, with Slip by default.
    func startRoll(_ beats: Double) {
        guard track != nil, !rolling else { return }
        rolling = true
        rollWasSlip = slip
        slip = true
        let period = grid?.period ?? 0.5
        let start = quantized(status.position)
        loopBeats = min(32, max(0.125, beats))
        loop = start...(start + loopBeats * period)
        booth.engine.seek(number, to: start)
    }

    func endRoll() {
        guard rolling else { return }
        rolling = false
        loop = nil
        slip = rollWasSlip
    }

    /// The last loop set on this track, brought back where it was, without being played yet.
    func restoreLoop() {
        guard let track, let loop = suggestedLoop else { return }
        let period = grid?.period ?? 0.5
        guard let range = loop.range(period: period) else { return }
        loopBeats = loop.beats
        self.loop = range
    }

    private func saveLoop() {
        guard let track, let loop else { return }
        let beats = loopBeats
        BeatCache.update(track) { sheet in
            sheet.loop = BoothTrackFile.Loop(start: loop.lowerBound, beats: beats)
        }
        suggestedLoop = BoothTrackFile.Loop(start: loop.lowerBound, beats: beats)
    }

    func brake() { booth.engine.brake(number, over: 1.4); playing = false }
    func spinBack() { booth.engine.spinBack(number); playing = false }

    /// Called twenty times a second: what the engine did by itself is brought back here.
    func tick(_ status: DeckStatus) {
        if playing != status.playing { playing = status.playing }
        // A track that came to its end is seen to by the booth, for both decks together.
    }

    /// The smallest shift of at most two semitones that makes this deck compatible with the other one,
    /// if there is one. Turning the key shift on also lights Key lock, so the track's own key moves by the shift.
    func matchKey() {
        let other = booth.decks[1 - number]
        guard let mine = storedKey, let theirs = other.effectiveKey, let shift = mine.match(theirs) else { return }
        keyShift = Double(shift)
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

    /// `ffmpeg` decodes the formats macOS does not read, `retro` names the song inside a console file.
    /// `seconds` caps a short read, such as a pad: the rest of the file is not decoded.
    static func read(_ url: URL, into shape: WaveData, flag: Flag, tempoOnly: Bool = false,
                     seconds: Double? = nil, ffmpeg: URL? = nil, retro: RetroTrack? = nil,
                     ready: (TrackSamples) async -> Bool) async -> Result? {
        // Everything ffmpeg has to decode goes through the same pipe as the player's music.
        if OpenedFiles.isPiped(url) {
            guard let ffmpeg else { return nil }
            return await readPiped(url, into: shape, flag: flag, tempoOnly: tempoOnly, seconds: seconds,
                                   ffmpeg: ffmpeg, retro: retro, ready: ready)
        }
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0, file.length > 0 else { return nil }
        // An hour and a half at most: a longer file is a recording of a set, not a track for a deck.
        // To find a tempo, the first four minutes are all that is listened to.
        let most = tempoOnly ? 242.0 : (seconds ?? 5400)
        let frames = min(Int(file.length) + Int(rate * 2), Int(rate * most))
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

    /// The same reading, from the pipe of the ffmpeg the player uses. A format macOS cannot open
    /// is decoded whole in memory, off the main thread; the deck plays as soon as its first seconds are in.
    private static func readPiped(_ url: URL, into shape: WaveData, flag: Flag, tempoOnly: Bool, seconds: Double?,
                                  ffmpeg: URL, retro: RetroTrack?,
                                  ready: (TrackSamples) async -> Bool) async -> Result? {
        // For a tempo, ffmpeg is asked for the low rate the detection listens to, mono.
        guard let source = try? PipedSource(file: url, ffmpeg: ffmpeg, sampleRate: tempoOnly ? 11_025 : nil,
                                            mono: tempoOnly, retro: retro) else { return nil }
        defer { source.close() }
        let rate = source.sampleRate
        guard rate > 0 else { return nil }
        // An hour and a half at most; four minutes for a tempo. The sound buffer is only touched as it is read.
        let frames = Int(rate * (tempoOnly ? 242 : (seconds ?? 5400)))
        let samples = TrackSamples(rate: rate, capacity: tempoOnly ? 1 : frames)
        let chunk = 32_768
        let left = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        left.initialize(repeating: 0, count: chunk); right.initialize(repeating: 0, count: chunk)
        defer { left.deallocate(); right.deallocate() }
        let every = max(1, Int(rate / WaveData.perSecond))
        let lowPole = Float(1 - exp(-2 * Double.pi * 180 / rate)), midPole = Float(1 - exp(-2 * Double.pi * 2200 / rate))
        var lowState: Float = 0, midState: Float = 0
        var slotLoud: Float = 0, slotLow: Float = 0, slotMid: Float = 0, slotHigh: Float = 0, inSlot = 0
        let thin = max(1, Int(rate / 11_025))
        var mono: [Float] = [], sum: Float = 0, inSum = 0
        let monoMost = 11_025 * 240
        mono.reserveCapacity(min(monoMost, frames / thin + 1))
        var done = 0, told = false
        func byte(_ value: Float) -> UInt8 { UInt8(min(255, max(0, value.squareRoot() * 255))) }
        while done < frames {
            if flag.cancelled { return nil }
            let wanted = min(chunk, frames - done)
            let count: Int
            do { count = try source.read(wanted, left: left, right: right) } catch { if tempoOnly { return nil }; break }
            guard count > 0 else { break }
            done += count
            if tempoOnly {
                for index in 0..<count {
                    sum += (left[index] + right[index]) * 0.5; inSum += 1
                    if inSum == thin { if mono.count < monoMost { mono.append(sum / Float(thin)) }; sum = 0; inSum = 0 }
                }
                if count < wanted { break }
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
            if !told, samples.filled >= Int(rate * 3) || count < wanted {
                told = true
                if await !ready(samples) { return nil }
            }
            if count < wanted { break }
        }
        if tempoOnly { return Result(mono: mono, rate: rate / Double(thin)) }
        samples.finish()
        if !told, await !ready(samples) { return nil }
        return Result(mono: mono, rate: rate / Double(thin))
    }
}

// MARK: - The booth

/// How a key is written: on the Camelot wheel, in notes, or both.
enum BoothKeyStyle: String, CaseIterable {
    case camelot, musical, both

    var title: String {
        switch self {
        case .camelot: return L("Camelot")
        case .musical: return L("Musical")
        case .both: return L("Both")
        }
    }
}

/// Where the pads keep their copies: the booth's own folder, never the collection.
private let boothPadsFolder = LibraryIndex.supportDirectory.appendingPathComponent("pads", isDirectory: true)

/// One of the eight pads: a short sound kept in the booth's folder, with its name, its mode and its level.
struct BoothPad: Codable, Equatable, Sendable {
    var name = ""
    var mode = PadMode.oneShot
    var volume: Float = 0.75
    /// The file in the pads folder, never the one in the collection.
    var file: String?
}

/// The pads kept from the last session, always eight of them.
private func storedBoothPads() -> [BoothPad] {
    var pads = UserDefaults.standard.data(forKey: "boothPads")
        .flatMap { try? JSONDecoder().decode([BoothPad].self, from: $0) } ?? []
    if pads.count > 8 { pads.removeLast(pads.count - 8) }
    while pads.count < 8 { pads.append(BoothPad()) }
    return pads
}

/// The first thirty seconds of a pad's file, decoded away from the sound thread.
private func decodePad(_ url: URL, ffmpeg: URL?) async -> TrackSamples? {
    var found: TrackSamples?
    let result = await BoothLoader.read(url, into: WaveData(), flag: BoothLoader.Flag(), seconds: 30, ffmpeg: ffmpeg) { samples in
        found = samples
        return true
    }
    return result == nil ? nil : found
}

/// Which decks the booth shows: both, or one across the whole width while the other keeps playing.
enum BoothDeckView: String, CaseIterable, Identifiable {
    case a, both, b

    var id: String { rawValue }

    /// The deck shown alone, nil when the two are shown.
    var deckNumber: Int? {
        switch self {
        case .a: return 0
        case .both: return nil
        case .b: return 1
        }
    }

    var title: String {
        switch self {
        case .a: return "A"
        case .both: return "A + B"
        case .b: return "B"
        }
    }
}

/// The mixing booth: two decks, the mixer between them, what the room and the headphones hear.
@MainActor
final class Booth: ObservableObject, LiveSound {
    let engine = MixEngine(sampleRate: BoothAudio.rate)
    let audio: BoothAudio
    /// The MIDI controllers of the booth. CoreMIDI is only opened the first time the booth is shown.
    let midi = BoothMidi()
    private(set) var decks: [BoothDeck] = []
    weak var model: AppModel? {
        didSet {
            // The collection is read a moment after the model is made: the lists are put back then.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 800_000_000)
                self?.restoreListsIfNeeded()
            }
        }
    }

    /// The page of the booth is on screen.
    @Published var shown = false { didSet { if shown { wake() } } }
    @Published var mix = MixSettings() { didSet { engine.update { $0 = mix } } }
    @Published var effects = [EffectSettings(), EffectSettings()] {
        didSet { for unit in 0..<2 where effects[unit] != oldValue[unit] { engine.setEffect(unit, effects[unit]) } }
    }
    /// The eight pads: their sounds are copied into the booth's folder and read again at each launch.
    @Published var pads = storedBoothPads() {
        didSet { savePads(); pushPads() }
    }
    /// The drop being read for each pad: a slower one must not put its sound over a newer one.
    private var padTickets = [Int](repeating: 0, count: 8)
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
    /// Marks, loops and beat jumps land on the nearest beat when the tempo is known.
    @Published var quantize = (UserDefaults.standard.object(forKey: "boothQuantize") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(quantize, forKey: "boothQuantize") }
    }
    /// Each track is turned up or down to about the same level, from its tags or from its sound.
    @Published var evenLevel = (UserDefaults.standard.object(forKey: "boothEvenLevel") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(evenLevel, forKey: "boothEvenLevel")
            decks.forEach { $0.refresh() }
        }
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
    /// The evenings of the booth, kept from one launch to the next, in the app's own folder.
    @Published private(set) var history = BoothHistory()
    /// Grows with every change of the history: the music table knows when to show it again.
    @Published private(set) var historyRevision = 0
    /// The files the room has heard, evening after evening.
    @Published private(set) var historyPlayed: Set<String> = []
    private let historyStore = BoothHistoryStore(file: LibraryIndex.supportDirectory.appendingPathComponent("booth-history.json"))
    /// The play of each deck being heard in the room right now.
    private var roomPlays: [Int: (session: UUID, index: Int, since: Date, play: BoothPlay)] = [:]
    /// Tempos being found ahead of time: how many are done, out of how many.
    @Published private(set) var analysis: (done: Int, total: Int)?
    private var analysing: BoothLoader.Flag?

    // What the booth looks like, kept from one launch to the next.
    @Published var simple = UserDefaults.standard.object(forKey: "boothSimple") as? Bool ?? true { didSet { UserDefaults.standard.set(simple, forKey: "boothSimple") } }
    /// One deck across the booth or both, kept from one launch to the next. Simple always shows both.
    @Published var deckView = BoothDeckView(rawValue: UserDefaults.standard.string(forKey: "boothDeckView") ?? "") ?? .both {
        didSet { UserDefaults.standard.set(deckView.rawValue, forKey: "boothDeckView") }
    }
    @Published var keymap = BoothKeymap(defaults: .standard) {
        didSet { keymap.save(to: .standard) }
    }
    @Published var hints = UserDefaults.standard.object(forKey: "boothHints") as? Bool ?? true { didSet { UserDefaults.standard.set(hints, forKey: "boothHints") } }
    /// Seconds of a track across the two waveforms at the top.
    @Published var span = (UserDefaults.standard.object(forKey: "boothSpan") as? Double) ?? 8 { didSet { UserDefaults.standard.set(span, forKey: "boothSpan") } }
    /// Counts the times the effects were asked to be shown.
    @Published var showEffects = 0
    /// Asked for in a window too small to hold it under a booth of a comfortable size: the music is shown and the booth drawn smaller.
    @Published var libraryForced = false
    func showLibrary() { libraryShown = true; libraryForced = true }
    @Published var libraryShown = UserDefaults.standard.object(forKey: "boothLibrary") as? Bool ?? true { didSet { UserDefaults.standard.set(libraryShown, forKey: "boothLibrary") } }
    @Published var listShown = [UserDefaults.standard.object(forKey: "boothList0") as? Bool ?? true, UserDefaults.standard.object(forKey: "boothList1") as? Bool ?? true] {
        didSet { for side in 0..<2 { UserDefaults.standard.set(listShown[side], forKey: "boothList\(side)") } }
    }
    /// The Prepared list and the two queues of the decks come back at the next launch.
    @Published var keepLists = (UserDefaults.standard.object(forKey: "boothKeepLists") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(keepLists, forKey: "boothKeepLists")
            if !keepLists { forgetLists() }
        }
    }
    /// The part of the height given to what is under the decks, as the handle between the two left it; the
    /// booth is drawn as large as the rest allows. Nil until the handle is moved: the booth then chooses.
    @Published var lowerShare = UserDefaults.standard.object(forKey: "boothLowerShare") as? Double {
        didSet { if let lowerShare { UserDefaults.standard.set(lowerShare, forKey: "boothLowerShare") } else { UserDefaults.standard.removeObject(forKey: "boothLowerShare") } }
    }
    @Published private(set) var onAir = false {
        didSet { if onAir != oldValue { model?.player.visual.external.discontinuity() } }
    }
    @Published private(set) var problem: String?
    /// Where the room and the headphones are heard; nil is the output of the system.
    @Published var roomDevice: String? = UserDefaults.standard.string(forKey: "boothRoom") {
        didSet { UserDefaults.standard.set(roomDevice, forKey: "boothRoom"); restart() }
    }
    @Published var phonesDevice: String? = UserDefaults.standard.string(forKey: "boothPhones") {
        didSet { UserDefaults.standard.set(phonesDevice, forKey: "boothPhones"); if phonesDevice != oldValue { splitGuard.reset() }; restart() }
    }
    /// With one output, the room on the left and the pre-listening on the right.
    @Published var splitCue = UserDefaults.standard.bool(forKey: "boothSplitCue") {
        didSet { UserDefaults.standard.set(splitCue, forKey: "boothSplitCue"); splitGuard.reset(); restart() }
    }
    /// The second output went away while the switch was on: split is not put on by itself, or the
    /// pre-listening would reach the loudspeakers' right side. Let go of when the switch is touched,
    /// the headphones really open again, or the booth sleeps.
    private var splitGuard = SplitCueGuard()
    var splitIsHeld: Bool { splitGuard.held }
    /// The room's output asked for would not open: the sound is on the system's.
    @Published private(set) var roomFellBack = false
    @Published private(set) var devices: [AudioDevice] = []
    @Published private(set) var phonesOn = false
    /// The pre-listening went away by itself (headphones unplugged, their output would not open
    /// again) while the headphones are still asked for: the decks kept out of the room stay silent.
    @Published private(set) var phonesLost = false
    /// The headphones asked for would not open at the last start.
    @Published private(set) var phonesFailed = false
    @Published var skinID = SkinFile.chosenID(UserDefaults.standard.string(forKey: "boothSkin") ?? BoothSkin.night.id) {
        didSet { UserDefaults.standard.set(skinID, forKey: "boothSkin") }
    }
    /// How keys are written: Camelot, notes, or both.
    @Published var keyStyle = BoothKeyStyle(rawValue: UserDefaults.standard.string(forKey: "boothKeyStyle") ?? "") ?? .camelot {
        didSet { UserDefaults.standard.set(keyStyle.rawValue, forKey: "boothKeyStyle") }
    }
    /// The input the microphone is heard from; nil is that of the system.
    @Published var micDevice: String? = UserDefaults.standard.string(forKey: "boothMic") {
        didSet { UserDefaults.standard.set(micDevice, forKey: "boothMic"); if mix.micOn { openMicrophone() } }
    }
    /// macOS refused the microphone to the app.
    @Published private(set) var micRefused = false
    /// The file the mix is being recorded in, and since when.
    @Published private(set) var recording: (url: URL, since: Date)?
    /// A track list and a cue sheet are written beside the recording when it stops.
    @Published var recordingNotes = (UserDefaults.standard.object(forKey: "boothRecordingNotes") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(recordingNotes, forKey: "boothRecordingNotes") }
    }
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
    /// Waiting for the cards to settle before the sound starts again, then letting go of what starting
    /// again says of itself; cancelled when the booth sleeps.
    private var settling: Task<Void, Never>?
    /// A change came while settling: once settled, the route is looked at again.
    private var changedWhileSettling = false
    /// The outputs the sound was last started on: those asked for (room, headphones), what opened,
    /// and the list of cards at that moment.
    private var started: (asked: [AudioDeviceID?], opened: BoothAudio.Opened?, devices: [AudioDevice])?
    /// Starts made by the booth itself in a row, after settling: a card that never opens is not
    /// tried for ever.
    private var retries = 0
    /// The microphone is asked for: by its button, or by the one held to talk.
    private var micWanted = false
    /// A track of the player waiting to be carried on by deck A without a gap.
    private var carried: (url: URL, wasPlaying: Bool)?

    init() {
        audio = BoothAudio(engine: engine)
        decks = [BoothDeck(number: 0, booth: self), BoothDeck(number: 1, booth: self)]
        history = historyStore.load()
        historyPlayed = Set(history.sessions.flatMap { $0.plays.map(\.path) })
        mix.sharp = UserDefaults.standard.bool(forKey: "boothSharp")
        #if DEBUG
        audio.silent = ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"] != nil
        #endif
        engine.update { $0 = mix }
        // A card plugged in or pulled out: the sound starts again on what is there.
        changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] note in
            // Only the booth's own engines: the player's, and any other, are not its business.
            let engine = (note.object as AnyObject?).map(ObjectIdentifier.init)
            Task { @MainActor in
                guard let self, let engine, self.audio.owns(engine) else { return }
                self.outputsChanged()
            }
        }
        // Headphones switched on, a card plugged in: the lists of outputs follow at once, settings open or not.
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [store = historyStore] _ in
            BeatCache.flush()
            store.flush()
        }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshDevices()
                // Wireless headphones give their name and their channels a moment after they appear.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.refreshDevices()
            }
        }
        pushPads()
        Task { [weak self] in await self?.restorePads() }
    }

    // MARK: Pads

    private func savePads() {
        if let data = try? JSONEncoder().encode(pads) { UserDefaults.standard.set(data, forKey: "boothPads") }
    }

    /// The modes and levels go to the sound thread; the sounds themselves are read from the booth's folder.
    private func pushPads() {
        for (index, pad) in pads.prefix(8).enumerated() {
            engine.padBank.setMode(index, pad.mode)
            engine.padBank.setVolume(index, pad.volume)
        }
    }

    /// Reads the copies of the pads kept from the last session, one after the other, off the main thread.
    private func restorePads() async {
        let stored = pads
        let ffmpeg = model?.converter?.ffmpeg
        for (index, pad) in stored.enumerated() {
            guard let file = pad.file else { continue }
            let url = boothPadsFolder.appendingPathComponent(file)
            let samples = await decodePad(url, ffmpeg: ffmpeg)
            // A sound dropped in the meantime wins over the one being read.
            guard pads.indices.contains(index), pads[index].file == file else { continue }
            engine.padBank.setSamples(index, samples)
        }
    }

    /// Plays a pad for as long as its button is down; the mode decides what the release means.
    func padDown(_ index: Int) { engine.padBank.trigger(index) }
    func padUp(_ index: Int) { engine.padBank.release(index) }
    func padSounding(_ index: Int) -> Bool { engine.padBank.isSounding(index) }
    func stopPad(_ index: Int) { engine.padBank.stop(index) }

    func setPadMode(_ index: Int, _ mode: PadMode) {
        guard pads.indices.contains(index) else { return }
        pads[index].mode = mode
    }

    func setPadVolume(_ index: Int, _ volume: Float) {
        guard pads.indices.contains(index) else { return }
        pads[index].volume = min(1, max(0, volume))
    }

    func renamePad(_ index: Int, _ name: String) {
        guard pads.indices.contains(index) else { return }
        pads[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Copies a sound into the booth's folder, keeps the first thirty seconds of it and gives it to its pad.
    func attachPad(_ index: Int, url: URL) {
        guard pads.indices.contains(index) else { return }
        engine.padBank.stop(index)
        padTickets[index] += 1
        let ticket = padTickets[index]
        let ffmpeg = model?.converter?.ffmpeg
        Task.detached(priority: .userInitiated) { [weak self] in
            let manager = FileManager.default
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                try manager.createDirectory(at: boothPadsFolder, withIntermediateDirectories: true)
                let prefix = "pad-\(index + 1)."
                let name = url.pathExtension.isEmpty ? "audio" : url.pathExtension.lowercased()
                // Copied under a name of its own first: a file dropped from the pads folder itself must not
                // be removed before it has been read.
                let fresh = boothPadsFolder.appendingPathComponent("incoming-\(UUID().uuidString).\(name)")
                try manager.copyItem(at: url, to: fresh)
                // Read before the old copy of the pad goes: a sound that cannot be read leaves the pad as it was.
                guard let samples = await decodePad(fresh, ffmpeg: ffmpeg) else {
                    try? manager.removeItem(at: fresh)
                    await MainActor.run {
                        guard self?.padTickets[index] == ticket else { return }
                        self?.model?.toast(L("This sound cannot be read"), url.lastPathComponent, kind: .warning)
                    }
                    return
                }
                let current = await MainActor.run { self?.padTickets[index] == ticket }
                guard current else { try? manager.removeItem(at: fresh); return }
                if let files = try? manager.contentsOfDirectory(at: boothPadsFolder, includingPropertiesForKeys: nil) {
                    for file in files where file.lastPathComponent.hasPrefix(prefix) { try? manager.removeItem(at: file) }
                }
                let place = boothPadsFolder.appendingPathComponent(prefix + name)
                try manager.moveItem(at: fresh, to: place)
                await MainActor.run {
                    guard let self, self.padTickets[index] == ticket else { return }
                    self.pads[index].name = url.deletingPathExtension().lastPathComponent
                    self.pads[index].file = place.lastPathComponent
                    self.engine.padBank.setSamples(index, samples)
                }
            } catch {
                await MainActor.run {
                    guard self?.padTickets[index] == ticket else { return }
                    self?.model?.toast(L("This sound cannot be copied"), url.lastPathComponent, kind: .warning)
                }
            }
        }
    }

    /// Takes a drop from the Finder or from the music table.
    func attachPad(_ index: Int, providers: [NSItemProvider]) {
        Drops.urls(from: providers) { [weak self] urls in
            guard let self else { return }
            if let url = urls.first { self.attachPad(index, url: url); return }
            BrowserDrag.read(providers) { [weak self] texts in
                guard let self else { return }
                for text in texts {
                    if let path = BrowserDrag.paths(text)?.first { self.attachPad(index, url: URL(fileURLWithPath: path)); return }
                }
            }
        }
    }

    /// Empties a pad: its sound leaves the booth's folder, its name, mode and level go back to rest.
    func clearPad(_ index: Int) {
        guard pads.indices.contains(index) else { return }
        padTickets[index] += 1
        engine.padBank.stop(index)
        engine.padBank.setSamples(index, nil)
        if let file = pads[index].file {
            try? FileManager.default.removeItem(at: boothPadsFolder.appendingPathComponent(file))
        }
        pads[index] = BoothPad()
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
        guard !audio.running || needsRestart(microphone: false) else { return }
        restart(force: true)
    }

    /// The sound is not where it should be now: another route is wanted, an engine that should run
    /// stopped by itself, or a start that fell short may succeed on the cards there now.
    /// `microphone`: an open microphone that stopped counts too (not when the microphone is the one
    /// waking the booth up).
    private func needsRestart(microphone: Bool = true) -> Bool {
        guard let started else { return true }
        if route() != started.asked || !audio.running { return true }
        if started.opened?.phones != nil, !audio.phonesRunning { return true }
        if microphone, mix.micOn, !audio.voiceRunning { return true }
        // Fell back, or the headphones would not open: tried again only when the cards changed.
        if let opened = started.opened, opened.phonesFailed || (started.asked[0] != nil && opened.room != started.asked[0]) {
            return devices != started.devices
        }
        return false
    }

    /// A sound engine stops by itself when its card changes: once things have settled, what was
    /// running is started again, the microphone too.
    private func outputsChanged() {
        guard wanted else { return }
        // Already settling: kept for later, never lost (a card that gives its channels a moment after
        // it appears).
        guard settling == nil else { changedWhileSettling = true; return }
        changedWhileSettling = false
        settling = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            // Cancelled by `sleep`, which let go of it already.
            guard let self, !Task.isCancelled else { return }
            guard self.wanted else { self.settling = nil; return }
            self.restart(force: true)
            if self.mix.micOn { self.openMicrophone() }
            // What starting again says of itself is let go by.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self.settling = nil
            self.changedWhileSettling = false
            let found = AudioDevice.all()
            if found != self.devices { self.devices = found }
            // Whatever was told meanwhile, or not told at all (channels that come a moment after the
            // card): the sound is looked at as it is now, and started again if it is not right. A few
            // times in a row at most: starting again tells of itself, and must not loop.
            if self.wanted, self.needsRestart() {
                if self.retries < 3 { self.retries += 1; self.outputsChanged() }
            } else {
                self.retries = 0
            }
        }
    }

    /// The outputs the sound should be on now: the room's and the headphones'.
    private func route() -> [AudioDeviceID?] {
        [roomOutput?.id, devices.first { $0.uid == phonesDevice && $0.outputs > 0 }?.id]
    }

    private func restart(force: Bool = false) {
        guard force || wanted else { return }
        wanted = true
        devices = AudioDevice.all()
        let wantedRoute = route()
        let room = wantedRoute[0], phones = wantedRoute[1]
        // Headphones that ran on their own output and are gone, even after starts that could not open
        // them: split is held off rather than taken up by itself on the room's output.
        splitGuard.before(splitCue: splitCue, phonesListed: phones != nil)
        // The setting of the page reaches the sound: the engine applies it only with one output.
        audio.splitCue = splitGuard.allows(splitCue: splitCue)
        var opened: BoothAudio.Opened?
        roomFellBack = false
        do {
            opened = try audio.start(room: room, headphones: phones, following: roomDevice == nil ? model?.player : nil)
            // The output chosen for the room is gone, or an output asked for (chosen, or the player's that
            // the room follows) would not open: the music goes on, on that of the system, and it is said.
            if roomDevice != nil, room == nil {
                problem = L("The output of the room is unplugged: the sound plays on that of the system.")
            } else if let room, opened?.room != room {
                roomFellBack = true
                problem = L("The output of the room cannot be opened: the sound plays on that of the system.")
            } else {
                problem = nil
            }
        } catch {
            problem = L("The sound output cannot be opened: %@", error.localizedDescription)
        }
        started = (wantedRoute, opened, devices)
        // Only headphones that really opened let go of the hold.
        splitGuard.after(phonesOpened: opened?.phones != nil)
        phonesFailed = opened?.phonesFailed == true
        // A second output, or one output split between the room and the pre-listening: the decks can be
        // sent to the headphones either way.
        let wasOn = phonesOn
        phonesOn = audio.phonesRunning || audio.splitInEffect
        #if DEBUG
        // To look at the booth as it is with headphones, on a Mac that has none.
        if ProcessInfo.processInfo.environment["TUNEMENDER_BOOTH_PHONES"] != nil { phonesOn = true }
        #endif
        // Lost by themselves while still asked for: the decks kept out of the room stay out of it.
        // Let go of with the headphones themselves (none asked for any more).
        let asked = phonesDevice != nil || splitCue
        if phonesOn || !asked { phonesLost = false } else if wasOn || splitGuard.held { phonesLost = true }
        if problem == nil {
            if phonesLost { problem = L("The headphones are gone: the decks kept out of the room stay silent until they come back.") }
            else if phonesFailed { problem = L("The output of the headphones cannot be opened: no pre-listening for now.") }
        }
        decks.forEach { $0.refresh() }
    }

    /// The problem said can be tried again by hand: an output that would not open, headphones lost.
    var canRetry: Bool { wanted && problem != nil }

    /// Tries the outputs again, by hand.
    func retryOutputs() {
        retries = 0
        restart(force: true)
        if mix.micOn { openMicrophone() }
    }

    var usesPlayerSound: Bool { roomDevice == nil && !audio.splitInEffect }

    func playerSoundChanged() {
        guard usesPlayerSound, let player = model?.player else { return }
        audio.applyPlayerSound(player)
    }

    /// The player's sound is no longer where it was: a room that follows it goes there too, if the
    /// booth is playing and the room is not already there.
    func playerOutputChanged() {
        guard roomDevice == nil, wanted else { return }
        let found = AudioDevice.all()
        if found != devices { devices = found }
        guard route() != started?.asked else { return }
        restart()
    }

    /// Where the room plays: the output chosen for it, or, when none is, the player's own (the music
    /// does not move from the headphones to the loudspeakers as the booth opens). Nil is the output
    /// of the system: nothing chosen, or the chosen output unplugged.
    private var roomOutput: AudioDevice? {
        if let roomDevice { return devices.first { $0.uid == roomDevice && $0.outputs > 0 } }
        // Where the player's sound really is, not its setting: a card chosen that was away when the
        // track started is not where the music is heard.
        guard let uid = model?.player.soundingOutput else { return nil }
        return devices.first { $0.uid == uid && $0.outputs > 0 }
    }

    /// The name the Room menu gives to "nothing chosen": where the player's sound is now.
    var playerOutputName: String? {
        guard let uid = model?.player.soundingOutput else { return nil }
        return devices.first { $0.uid == uid && $0.outputs > 0 }?.name
    }

    private func sleep() {
        wanted = false
        settling?.cancel(); settling = nil; changedWhileSettling = false; retries = 0
        phonesLost = false; splitGuard.reset()
        // A track that never came onto its deck leaves the player its own level.
        if carried != nil { carried = nil; model?.player.followBooth(1) }
        timer?.invalidate(); timer = nil
        audio.stop()
        audio.stopVoice()
    }

    func refreshDevices() {
        // The player's output counts while the room follows it.
        let chosen = [roomDevice ?? model?.player.soundingOutput, phonesDevice].compactMap { $0 }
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
            let room = roomOutput ?? devices.first { $0.id == AudioDevice.defaultOutput }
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
        if let flac = UTType(filenameExtension: "flac") { panel.allowedContentTypes.append(flac) }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ext = url.pathExtension.lowercased()
        let settings: [String: Any]
        switch ext {
        case "wav", "wave":
            settings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: BoothAudio.rate, AVNumberOfChannelsKey: 2,
                        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        case "flac":
            settings = [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: BoothAudio.rate, AVNumberOfChannelsKey: 2,
                        AVLinearPCMBitDepthKey: 16]
        default:
            settings = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: BoothAudio.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000]
        }
        do {
            tapeFile = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let ring = SoundRing(capacity: Int(BoothAudio.rate) * 30)
            tape = ring
            engine.recorder = ring
            let moment = Date()
            recording = (url, moment)
            attachRecording(url: url, since: moment)
            wake()
        } catch {
            tapeFile = nil
            model?.message = L("The recording cannot be started: %@", error.localizedDescription)
        }
    }

    /// Ends the recording going and closes its file: also when the app quits.
    func stopRecording() {
        guard let recorded = recording else { return }
        engine.recorder = nil
        drainTape()
        tapeFile = nil; tape = nil; recording = nil
        if recordingNotes { writeRecordingNotes(url: recorded.url, since: recorded.since) }
        model?.toast(L("Mix recorded"), recorded.url.lastPathComponent)
    }

    /// The recording joins the evening being played; one started before the music waits for it.
    private func attachRecording(url: URL, since: Date) {
        var updated = history
        let evening = history.sessions.last { $0.end >= since.addingTimeInterval(-BoothHistory.gap) }?.id
        updated.attach(BoothRecording(url: url, since: since), to: evening)
        history = updated
        keepHistory(updated)
    }

    /// Beside the sound file, the list of what was played during it and a cue sheet when one is asked.
    private func writeRecordingNotes(url: URL, since: Date) {
        guard let evening = history.evening(recording: url) else { return }
        let plays = evening.plays.filter { $0.start >= since }
        let base = url.deletingPathExtension()
        try? BoothExport.text(plays).write(to: base.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
        let cue = BoothExport.cue(plays, recording: url, since: since)
        if !cue.isEmpty { try? cue.write(to: base.appendingPathExtension("cue"), atomically: true, encoding: .utf8) }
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

    /// The queues of the two decks came back with the Prepared list at the next launch.
    private var listsRestored = false
    private func restoreListsIfNeeded() {
        guard !listsRestored, keepLists, let model else { return }
        let catalog = model.browserLibrary.catalog
        // The collection is not read yet: tried again when the booth opens.
        guard !catalog.byPath.isEmpty else { return }
        listsRestored = true
        for deck in decks { deck.restoreList(from: catalog) }
    }

    /// The setting was turned off: nothing is kept for the next launch.
    private func forgetLists() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "boothPrepared")
        for number in 0..<2 { defaults.removeObject(forKey: "boothUpNext\(number)") }
    }

    /// Opens the booth. What the player was playing goes on, on deck A.
    func open() {
        restoreListsIfNeeded()
        shown = true
        model?.player.visual.expanded = false
        guard let player = model?.player, let track = player.current, track.serverItem == nil, !track.isVideo, !track.isMIDI,
              decks.allSatisfy({ $0.track == nil }) else { return }
        let path = track.url.path
        let found = model?.library.tracks.first { $0.path == path }
            ?? LibraryTrack(path: path, size: track.fileSize, title: track.title, artist: track.artist, album: track.album, duration: track.lengthMilliseconds)
        carried = (track.url, player.isPlaying)
        decks[0].list = [found]
        decks[0].load(at: 0)
    }

    /// The booth is left for the player: what the room hears goes on there, and the decks stop when it starts.
    func backToPlayer() {
        let deck = live
        guard let player = model?.player, let track = deck.track else { decks.forEach { $0.pause() }; return }
        let playing = deck.playing
        player.takeOver(track, playing: playing) { [weak deck] in deck?.status.position ?? 0 }
        // A track the player cannot take, or a deck in pause: the decks are stopped here.
        if !playing || player.current?.url.path != track.path { decks.forEach { $0.pause() } }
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
        rememberRoom()
        let sounding = states.contains { $0.playing || abs($0.speed) > 0.001 }
        if sounding != onAir { onAir = sounding }

        // The track of the player is on deck A: it takes over where the player is, and the player stops.
        if let waiting = carried, let player = model?.player {
            if player.current?.url != waiting.url {
                carried = nil
                player.followBooth(1)
            } else if states[0].loaded, !decks[0].loading || states[0].buffered > player.currentTime + 4 {
                engine.seek(0, to: player.currentTime)
                if waiting.wasPlaying { decks[0].play(atSpeed: true) }
                carried = nil
                // The queue of the player is still there, in pause, when the Player page is come back to.
                player.giveWay()
                // Only once it is silent does the player get its own level back.
                player.followBooth(1)
            } else {
                // The deck is still reading the track and the sound is still the player's: the fader of
                // deck A and the crossfader already turn it, as they will turn the deck.
                player.followBooth(through(decks[0]))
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

    /// What the room really hears, evening after evening: a track enters the list the moment its deck
    /// is in the room (playing, its volume and the crossfader open), and leaves it when it stops.
    private func rememberRoom() {
        let now = Date()
        for deck in decks {
            let audible = deck.playing && deck.track != nil && inRoom(deck)
            if audible, let track = deck.track {
                if let running = roomPlays[deck.number], running.play.path == track.path { continue }
                if let before = roomPlays.removeValue(forKey: deck.number) { finish(before, at: now) }
                let play = BoothPlay(path: track.path, title: deck.title, artist: track.artist, deck: deck.number, start: now)
                var updated = history
                let place = updated.begin(play)
                history = updated
                roomPlays[deck.number] = (place.session, place.index, now, play)
                keepHistory(updated)
            } else if let before = roomPlays.removeValue(forKey: deck.number) {
                finish(before, at: now)
            }
        }
    }

    private func finish(_ running: (session: UUID, index: Int, since: Date, play: BoothPlay), at now: Date) {
        var updated = history
        updated.finish(session: running.session, index: running.index, heard: now.timeIntervalSince(running.since), at: now)
        history = updated
        keepHistory(updated)
    }

    private func keepHistory(_ value: BoothHistory) {
        historyRevision += 1
        historyPlayed.formUnion(value.sessions.flatMap { $0.plays.map(\.path) })
        historyStore.save(value)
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

    /// How a key is written in the booth and in the music.
    func keyText(_ key: MusicalKey) -> String {
        switch keyStyle {
        case .camelot: return key.camelot
        case .musical: return key.musical
        case .both: return key.camelot + " · " + key.musical
        }
    }

    /// The deck the music table compares its keys to: the one the room hears, else the first with a key.
    var keyReference: BoothDeck? { outgoing ?? decks.first { $0.effectiveKey != nil } }

    /// Whether a track's key mixes with the one of the room, as it would be put on the other deck.
    /// Nil when one of the two keys is not known.
    func compatible(_ track: LibraryTrack) -> Bool? {
        guard let reference = keyReference, let theirs = reference.effectiveKey else { return nil }
        if let deck = decks.first(where: { $0.track?.path == track.path }), let mine = deck.effectiveKey {
            return mine.compatible(with: theirs)
        }
        guard let mine = BeatCache.file(for: track)?.key?.key else { return nil }
        // Put on the other deck, the track takes that deck's key shift, and its tempo when the pitch is not kept.
        let target = decks[1 - reference.number]
        return KeyFinder.effective(mine, keyShift: target.keyShift, keylock: target.keylock, tempo: target.tempo)
            .compatible(with: theirs)
    }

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
        let wanted = tracks.filter { track in
            let key = BeatCache.key(track), sheet = BeatCache.file(for: key)
            let missingGrid = sheet?.grid == nil && !BeatCache.hopeless(key)
            let missingKey = sheet?.key == nil
            return (!OpenedFiles.isPiped(track.url) || PlayQueue.canDecode(track.url)) && (missingGrid || missingKey)
        }.prefix(500)
        guard analysis == nil, !wanted.isEmpty else { return }
        let flag = BoothLoader.Flag()
        analysing = flag
        analysis = (0, wanted.count)
        let list = Array(wanted)
        let ffmpeg = model?.converter?.ffmpeg
        Task.detached(priority: .utility) { [weak self] in
            for (offset, track) in list.enumerated() {
                if flag.cancelled { break }
                let result = await BoothLoader.read(track.url, into: WaveData(), flag: flag, tempoOnly: true,
                                                    ffmpeg: ffmpeg, retro: track.retro) { _ in true }
                // A file that could not be read is tried again another time; one read through without a beat is not.
                if let result {
                    let found = BeatGrid.detect(mono: result.mono, sampleRate: result.rate)
                    let foundKey = KeyFinder.detect(mono: result.mono, sampleRate: result.rate)
                    if found == nil, !flag.cancelled { BeatCache.giveUp(BeatCache.key(track)) }
                    BeatCache.update(track) { sheet in
                        if let found { sheet.grid = found; sheet.beatChecked = true }
                        // An unknown key is kept too: the track is not read again for it.
                        if sheet.key == nil { sheet.key = foundKey }
                    }
                }
                await MainActor.run { [weak self] in self?.analysis = (offset + 1, list.count) }
            }
            await MainActor.run { [weak self] in self?.analysis = nil; self?.analysing = nil }
        }
    }

    func stopAnalysis() { analysing?.cancelled = true }
}
