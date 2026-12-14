import AppKit
import AVFoundation
import AudioToolbox
import CoreAudio
import Darwin
import TuneMenderCore

/// One track that can sound: what the player needs from whatever plays it.
@MainActor
protocol PlayerVoice: AnyObject {
    var duration: Double { get }
    var currentTime: Double { get set }
    var isPlaying: Bool { get }
    var volume: Float { get set }
    /// The UID of the sound card it plays on; nil is the output of the system.
    var currentDevice: String? { get set }
    /// The clock `play(atTime:)` is read on, in seconds.
    var deviceCurrentTime: Double { get }
    /// Called on the main actor when the track reached its end by itself (never after `stop()`).
    var onFinish: (() -> Void)? { get set }
    @discardableResult func prepareToPlay() -> Bool
    @discardableResult func play() -> Bool
    @discardableResult func play(atTime time: Double) -> Bool
    func pause()
    func stop()
    func setVolume(_ volume: Float, fadeDuration: Double)
    /// The card it really sounds on, among `outputs`; nil is the output of the system.
    func soundingDevice(in outputs: [AudioDevice]) -> String?
}

/// The player of macOS, as before: one `AVAudioPlayer` per track.
@MainActor
final class SystemVoice: NSObject, PlayerVoice, AVAudioPlayerDelegate {
    private let player: AVAudioPlayer
    var onFinish: (() -> Void)?

    init(url: URL, data: Data?) throws {
        if let data, let fromMemory = try? AVAudioPlayer(data: data, fileTypeHint: Player.hint(url)) {
            player = fromMemory
        } else {
            player = try AVAudioPlayer(contentsOf: url)
        }
        super.init()
        player.delegate = self
    }

    var duration: Double { player.duration }
    var currentTime: Double {
        get { player.currentTime }
        set { player.currentTime = newValue }
    }
    var isPlaying: Bool { player.isPlaying }
    var volume: Float {
        get { player.volume }
        set { player.volume = newValue }
    }
    var currentDevice: String? {
        get { player.currentDevice }
        set { player.currentDevice = newValue }
    }
    var deviceCurrentTime: Double { player.deviceCurrentTime }

    @discardableResult func prepareToPlay() -> Bool { player.prepareToPlay() }
    @discardableResult func play() -> Bool { player.play() }
    @discardableResult func play(atTime time: Double) -> Bool { player.play(atTime: time) }
    func pause() { player.pause() }
    func stop() { player.stop() }
    func setVolume(_ volume: Float, fadeDuration: Double) { player.setVolume(volume, fadeDuration: fadeDuration) }

    func soundingDevice(in outputs: [AudioDevice]) -> String? {
        guard let uid = player.currentDevice, outputs.contains(where: { $0.uid == uid }) else { return nil }
        return uid
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.onFinish?() }
    }
}

/// An effect of Apple's, by the name the system gives it.
private func appleEffect(_ subtype: OSType) -> AVAudioUnitEffect {
    AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: subtype,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0))
}

extension AVAudioUnitEQ {
    static func playbackEqualiser() -> AVAudioUnitEQ {
        let settings = Equaliser().bands
        let unit = AVAudioUnitEQ(numberOfBands: settings.count)
        for (band, setting) in zip(unit.bands, settings) {
            band.filterType = .parametric
            band.frequency = Float(setting.frequency)
            band.bandwidth = Float(setting.bandwidth)
            band.bypass = false
        }
        return unit
    }

    func apply(_ equaliser: Equaliser) {
        for (band, setting) in zip(bands, equaliser.bands) {
            band.gain = Float(setting.gain)
        }
        globalGain = Float(equaliser.globalGain)
        bypass = equaliser.bypassed
    }
}

extension AVAudioUnitEffect {
    static func peakLimiter() -> AVAudioUnitEffect { appleEffect(kAudioUnitSubType_PeakLimiter) }

    /// Fast attack and release, no pre-gain of its own.
    func configurePeakLimiter() {
        func set(_ parameter: AudioUnitParameterID, _ value: Float) {
            _ = AudioUnitSetParameter(audioUnit, parameter, kAudioUnitScope_Global, 0, value, 0)
        }
        set(AudioUnitParameterID(kLimiterParam_AttackTime), 0.005)
        set(AudioUnitParameterID(kLimiterParam_DecayTime), 0.05)
        set(AudioUnitParameterID(kLimiterParam_PreGain), 0)
    }
}

/// The part of the sound shaping the thread that fills the buffers applies: written on the main
/// actor, read there, so that the audio never waits on it.
private final class ShapingBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = SoundShaping()

    func read() -> SoundShaping {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func write(_ new: SoundShaping) {
        lock.lock(); value = new; lock.unlock()
    }
}

/// The engine TuneMender plays the tracks on, apart from the ones of the booth. One for the whole app.
@MainActor
final class PlayerEngine {
    static let shared = PlayerEngine()

    let engine = AVAudioEngine()
    /// Every voice of the player goes through this mixer and the effects that follow it, in the
    /// order of `wire()` alone.
    private let input = AVAudioMixerNode()
    /// Speed and pitch. It counts the samples of the track in track time, upstream of it.
    private let timePitch = AVAudioUnitTimePitch()
    /// The ten bands of the equaliser of the player, attached once and never rebuilt.
    private let eq = AVAudioUnitEQ.playbackEqualiser()
    /// Night listening: a compressor that brings the quiet passages up.
    private let night = appleEffect(kAudioUnitSubType_DynamicsProcessor)
    /// The sound of a room around the music.
    private let room = AVAudioUnitReverb()
    /// A little of each side into the other, for headphones. Made in `init`, once registered.
    private let crossfeed: AVAudioUnitEffect
    /// The crossfeed as the audio thread reads it: the very box of the unit that was made.
    private let crossfeedBox: CrossfeedBox
    /// The protection against distortion, the last effect before the master.
    private let limiter = AVAudioUnitEffect.peakLimiter()
    /// The last mixer before the main mixer: its pan is the balance of the player.
    private let master = AVAudioMixerNode()
    /// The shaping as the audio thread reads it.
    fileprivate let shapingBox = ShapingBox()
    /// The settings last put on the chain, so that a rebuilt chain takes them again.
    private var shaping = SoundShaping()
    private var equaliser = Equaliser()
    private var voices: [WeakVoice] = []
    private var idle: Task<Void, Never>?
    private var retrying = false
    /// A card is being put in place: the configuration notification that follows is our own doing.
    private var settling = false
    private var applied: String?
    /// True once the engine has played.
    private var used = false
    /// Called before the voices are put back after the card changed under them: the player lets go
    /// of the track it had set to follow, which would otherwise start at once.
    var willRecover: (() -> Void)?
    /// The card the engine was sounding on, as a UID; nil when it is not known.
    private(set) var soundingUID: String?
    /// The card the engine was on disappeared from the Mac: the player pauses, before the engine
    /// takes the sound elsewhere.
    var outputWentAway: (() -> Void)?
    #if DEBUG
    private var tape: Tape?
    private var taped = false
    #endif

    private struct WeakVoice { weak var voice: EngineVoice? }

    /// The UID of the card it plays on; nil is the output of the system.
    var device: String? {
        get { applied }
        set { change(to: newValue) }
    }

    private init() {
        CrossfeedAudioUnit.register()
        let unit = AVAudioUnitEffect(audioComponentDescription: CrossfeedAudioUnit.component)
        crossfeed = unit
        crossfeedBox = (unit.auAudioUnit as? CrossfeedAudioUnit)?.box ?? CrossfeedBox()
        engine.attach(input)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(night)
        engine.attach(room)
        engine.attach(crossfeed)
        engine.attach(limiter)
        engine.attach(master)
        apply(Equaliser.load())
        apply(SoundShaping.load())
        wire()
        // This engine alone: the booth has its own, and a headset plugged in must not wake it.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.configurationChanged() }
        }
        // On the output of the system, the engine follows it when another card becomes that output.
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            Task { @MainActor in self?.defaultOutputChanged() }
        }
        #if DEBUG
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tape?.close() }
        }
        #endif
    }

    // MARK: The graph

    /// The one place the mixer of the voices meets the main mixer, and the order of what happens
    /// between them: speed and pitch, equaliser, night, room, headphones, protection, master.
    private func wire() {
        let nodes: [AVAudioNode] = [input, timePitch, eq, night, room, crossfeed, limiter, master]
        for node in nodes { engine.disconnectNodeOutput(node) }
        engine.connect(input, to: timePitch, format: nil)
        engine.connect(timePitch, to: eq, format: nil)
        engine.connect(eq, to: night, format: nil)
        engine.connect(night, to: room, format: nil)
        engine.connect(room, to: crossfeed, format: nil)
        engine.connect(crossfeed, to: limiter, format: nil)
        engine.connect(limiter, to: master, format: nil)
        // The master reaches the main mixer in the format of the Mac, and the settings come back.
        var rate = engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        if rate <= 0 { rate = engine.outputNode.outputFormat(forBus: 0).sampleRate }
        let format = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 44_100, channels: 2)
        engine.connect(master, to: engine.mainMixerNode, format: format)
        // The chain is new: every setting is put on it again. The preset of the room is a setting
        // of its own unit, put again even when the room did not change.
        apply(equaliser)
        apply(shaping)
        if shaping.room != .off { applyRoom(shaping.room, previous: .off) }
    }

    /// Puts an equaliser on the bands. Safe while the engine runs: nothing is stopped or rebuilt.
    func apply(_ equaliser: Equaliser) {
        self.equaliser = equaliser
        eq.apply(equaliser)
        updateLimiter()
    }

    /// Puts the other ways to shape the sound on the chain. Safe while the engine runs: nothing is
    /// stopped or rebuilt. The balance is the pan of the master; mono is made on the samples by every
    /// voice, which reads it from `ShapingBox`.
    func apply(_ shaping: SoundShaping) {
        let previous = self.shaping
        self.shaping = shaping
        shapingBox.write(shaping)
        // On a stereo source the pan of a mixer is a balance: one side goes down, the other stays.
        master.pan = Float(shaping.balance)
        timePitch.rate = Float(shaping.speed)
        timePitch.pitch = Float(shaping.pitch * 100)
        timePitch.bypass = shaping.speed == 1 && shaping.pitch == 0
        applyNight(shaping.night)
        applyRoom(shaping.room, previous: previous.room)
        // Off, or mono (both sides are already the same sound), the node lets the samples through.
        crossfeedBox.strength = shaping.headphones.crossfeed
        crossfeedBox.active = shaping.headphones != .off && !shaping.mono
        crossfeedBox.enhancer.set(shaping.enhancer)
        // Keep the render callback alive during the wet/dry ramp back to bypass.
        crossfeed.bypass = false
        limiter.configurePeakLimiter()
        updateLimiter()
    }

    /// How fast the track plays: one second of the track for this many seconds of the clock.
    var speed: Double { shaping.speed }

    private func applyNight(_ setting: SoundShaping.Night) {
        guard let law = setting.law else {
            night.bypass = true
            return
        }
        let strong = setting == .strong
        set(night, AudioUnitParameterID(kDynamicsProcessorParam_Threshold), Float(law.threshold))
        set(night, AudioUnitParameterID(kDynamicsProcessorParam_HeadRoom), Float(law.headroom))
        // No expansion: only the loud passages are turned down, and the quiet ones brought up.
        set(night, AudioUnitParameterID(kDynamicsProcessorParam_ExpansionRatio), 1)
        set(night, AudioUnitParameterID(kDynamicsProcessorParam_AttackTime), strong ? 0.005 : 0.01)
        set(night, AudioUnitParameterID(kDynamicsProcessorParam_ReleaseTime), strong ? 0.2 : 0.25)
        set(night, AudioUnitParameterID(kDynamicsProcessorParam_OverallGain), Float(law.gain))
        night.bypass = false
    }

    private func applyRoom(_ setting: SoundShaping.Room, previous: SoundShaping.Room) {
        switch setting {
        case .off:
            room.bypass = true
        case .small:
            // The preset is loaded when the room changes alone: loading it at each move of a
            // slider would cut the tail of the effect.
            if previous != .small { room.loadFactoryPreset(.smallRoom) }
            room.wetDryMix = 12
            room.bypass = false
        case .large:
            if previous != .large { room.loadFactoryPreset(.largeRoom) }
            room.wetDryMix = 18
            room.bypass = false
        case .hall:
            if previous != .hall { room.loadFactoryPreset(.mediumHall) }
            room.wetDryMix = 24
            room.bypass = false
        }
    }

    /// The limiter only acts when something else could push the sound too far. Left alone, the
    /// sound goes out exactly as it came in.
    private func updateLimiter() {
        limiter.bypass = !shaping.limiter || (equaliser.bypassed && shaping.isNeutral)
    }

    private func set(_ unit: AVAudioUnitEffect, _ parameter: AudioUnitParameterID, _ value: Float) {
        _ = AudioUnitSetParameter(unit.audioUnit, parameter, kAudioUnitScope_Global, 0, value, 0)
    }

    /// Puts a voice in the graph, on its own format: the input mixer converts what it needs.
    func attach(_ node: AVAudioNode, format: AVAudioFormat) {
        engine.attach(node)
        engine.connect(node, to: input, format: format)
    }

    func detach(_ node: AVAudioNode) {
        // A voice stopped by its `stop()` is already out: detaching it twice would not do.
        guard node.engine === engine else { return }
        engine.disconnectNodeOutput(node)
        engine.detach(node)
    }

    func register(_ voice: EngineVoice) {
        voices = voices.filter { $0.voice != nil }
        voices.append(WeakVoice(voice: voice))
    }

    /// The voices still alive, whose node is in the graph.
    private var liveVoices: [EngineVoice] {
        voices = voices.filter { $0.voice != nil }
        return voices.compactMap { $0.voice }
    }

    // MARK: Running

    /// Starts the engine when it is not running.
    func start() -> Bool {
        if engine.isRunning { return true }
        engine.prepare()
        do { try engine.start() } catch { return false }
        used = true
        // What the engine sounds on now, for the day it goes away.
        if let applied {
            soundingUID = applied
        } else if soundingUID == nil, let id = AudioDevice.defaultOutput {
            soundingUID = AudioDevice.all().first { $0.id == id }?.uid
        }
        // The units are initialized: the settings are put once more, for those that only hold then.
        apply(shaping)
        if shaping.room != .off { applyRoom(shaping.room, previous: .off) }
        #if DEBUG
        installTapeIfAsked()
        #endif
        scheduleIdle()
        return true
    }

    /// A voice began to sound: the engine is not left to go to sleep under it.
    func voiceStarted() {
        idle?.cancel(); idle = nil
    }

    /// A voice paused, stopped or reached its end: with no voice playing for 3 seconds, the engine
    /// rests and gives the sound card back.
    func voiceStopped() { scheduleIdle() }

    private func scheduleIdle() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, !self.liveVoices.contains(where: { $0.isPlaying }) else { return }
            self.engine.pause()
        }
    }

    // MARK: The output

    /// Moves the engine to another card, or back to the one of the system. What was playing goes on
    /// where it was. A card that cannot be opened falls back to the output of the system.
    private func change(to wanted: String?, again: Bool = false) {
        guard again || wanted != applied else { return }
        let cards = AudioDevice.all()
        // The card that was sounding left the Mac: the player pauses before the sound can go out
        // on another one.
        if let soundingUID, !cards.contains(where: { $0.uid == soundingUID }) {
            outputWentAway?()
        }
        var target = wanted
        var id: AudioDeviceID?
        if let uid = target {
            if let card = cards.first(where: { $0.uid == uid && $0.outputs > 0 }) {
                id = card.id
            } else {
                // The card chosen is not there: the sound goes through the system.
                target = nil
            }
        }
        if target == nil { id = AudioDevice.defaultOutput }
        willRecover?()
        let voices = liveVoices
        let playing = voices.filter { $0.isPlaying }
        engine.stop()
        var failed = false
        if let id {
            do { try engine.outputNode.auAudioUnit.setDeviceID(id) } catch { failed = true }
        }
        if failed {
            target = nil
            if let id = AudioDevice.defaultOutput { try? engine.outputNode.auAudioUnit.setDeviceID(id) }
        }
        applied = target
        // What the engine sounds on from now on, for the day that card goes away too.
        soundingUID = target ?? AudioDevice.defaultOutput.flatMap { id in cards.first { $0.id == id }?.uid }
        wire()
        settling = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            self.settling = false
        }
        if playing.isEmpty {
            voices.forEach { $0.recover() }
        } else {
            restart { voices.forEach { $0.recover() } }
        }
    }

    // MARK: The card changing under us

    /// The engine stopped by itself: headset plugged in, card pulled out, rate changed. It starts
    /// again on what is there, and every voice still alive goes on where it was.
    private func configurationChanged() {
        // Our own change of card tells it too: nothing to do then, unless the engine did stop.
        guard !(settling && engine.isRunning) else { return }
        // The card of the engine is no longer among those of the Mac: the player pauses before the
        // voices are put back.
        if let soundingUID, !AudioDevice.all().contains(where: { $0.uid == soundingUID }) {
            outputWentAway?()
        }
        willRecover?()
        wire()
        let voices = liveVoices
        let playing = voices.filter { $0.isPlaying }
        if playing.isEmpty {
            voices.forEach { $0.recover() }
        } else {
            restart { voices.forEach { $0.recover() } }
        }
    }

    /// Another card became the output of the system: the engine goes there when that is where it plays.
    private func defaultOutputChanged() {
        // An engine that never played has nothing to follow: it takes the output of the system when it starts.
        guard applied == nil, used else { return }
        change(to: nil, again: true)
    }

    /// Starts the engine, once more half a second later when the card is not ready yet.
    private func restart(_ then: @escaping @MainActor () -> Void) {
        if start() {
            then()
            return
        }
        guard !retrying else { return }
        retrying = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            self.retrying = false
            if self.start() { then() }
        }
    }

    // MARK: What comes out, for the checks

    #if DEBUG
    /// `TUNEMENDER_TAPE` names a file: what the player makes is written there, as a WAV of Float32.
    private func installTapeIfAsked() {
        guard !taped, let path = ProcessInfo.processInfo.environment["TUNEMENDER_TAPE"], !path.isEmpty else { return }
        taped = true
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let opened = Tape(URL(fileURLWithPath: path), format: format) else { return }
        tape = opened
        // The tap keeps the tape it writes to: closing it there closes the file, at the end of the app.
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            opened.write(buffer)
        }
    }

    /// The file the checks listen to, written by the sound thread: a lock keeps its two ends apart.
    private final class Tape {
        private let lock = NSLock()
        private var file: AVAudioFile?

        init?(_ url: URL, format: AVAudioFormat) {
            file = try? AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
            guard file != nil else { return nil }
        }

        func write(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            try? file?.write(from: buffer)
        }

        func close() {
            lock.lock(); file = nil; lock.unlock()
        }
    }
    #endif
}

/// One track played by the shared engine.
final class EngineVoice: @unchecked Sendable {
    private let node = AVAudioPlayerNode()
    private let engine: PlayerEngine
    private let format: AVAudioFormat
    /// The balance and mono of the player, read as the buffers are filled.
    private let shapingBox: ShapingBox
    /// The sample rate of the file, in Hz.
    var sampleRate: Double { format.sampleRate }
    let duration: Double

    private let lock = NSLock()
    @MainActor private var seekingOnWorker = false
    private let feedQueue = DispatchQueue(label: "TuneMender.player.voice")

    // Under `lock`, for the main actor, the feeding queue and the callbacks of the engine.
    private var source: SampleSource?
    /// Raised at each jump, stop and reconstruction: what belongs to a past one does nothing.
    private var generation = 0
    private var framesGiven: Int64 = 0
    private var framesPlayed: Int64 = 0
    /// The source reached the end of the file.
    private var readEnded = false
    /// The end of the file was played and admitted.
    private var finished = false
    /// Where the last jump placed the reading point, in seconds.
    private var base: Double = 0
    /// The last place known, for when the clock of the node cannot be read.
    private var lastTime: Double = 0
    private var stopped = false

    @MainActor private(set) var isPlaying = false
    /// The volume asked for; the node is at it unless hushed.
    @MainActor private var level: Float = 1
    /// True for the instant of a soft cut: the node is silent whatever the volume asked.
    @MainActor private var hushed = false
    /// When `play(atTime:)` set the node to start, on its clock; nil once it was started or paused
    /// any other way.
    @MainActor private var startsAt: Double?
    /// Numbers the soft cuts: a late one that is no longer the last does nothing.
    @MainActor private var cut = 0
    /// Under the lock: the next buffer given starts a new place, and rises from silence.
    private var rises = false
    @MainActor var onFinish: (() -> Void)?
    /// The ramp of `setVolume`, on the main queue.
    private var fade: DispatchSourceTimer?

    @MainActor
    init(source: SampleSource, duration: Double) throws {
        self.source = source
        self.duration = duration
        format = AVAudioFormat(standardFormatWithSampleRate: source.sampleRate, channels: 2)!
        engine = PlayerEngine.shared
        shapingBox = engine.shapingBox
        engine.attach(node, format: format)
        engine.register(self)
    }

    @MainActor
    convenience init(url: URL, data: Data?) throws {
        let opened: AudioSource
        if let data {
            opened = try AudioSource(data: data, hint: AudioSource.hint(forExtension: url.pathExtension))
        } else {
            opened = try AudioSource(url: url)
        }
        try self.init(source: opened, duration: opened.duration)
    }

    deinit {
        fade?.cancel()
        node.stop()
        // The engine is left without this node as soon as the main actor gets a moment.
        nonisolated(unsafe) let engine = self.engine
        nonisolated(unsafe) let node = self.node
        Task { @MainActor in engine.detach(node) }
    }

    // MARK: What the player asks

    @MainActor
    var currentTime: Double {
        get {
            lock.lock()
            let base = self.base
            let known = self.lastTime
            lock.unlock()
            guard isPlaying, !seekingOnWorker, let last = node.lastRenderTime,
                  let played = node.playerTime(forNodeTime: last), played.sampleRate > 0 else {
                return min(max(known, 0), duration)
            }
            let time = base + Double(played.sampleTime) / played.sampleRate
            let bounded = min(max(time, 0), duration)
            lock.lock(); lastTime = bounded; lock.unlock()
            return bounded
        }
        set { seek(to: newValue) }
    }

    @MainActor
    var volume: Float {
        get { level }
        set {
            cancelFade()
            level = newValue
            applyLevel()
        }
    }

    /// The node sounds at the volume asked, or not at all for the instant of a soft cut.
    @MainActor
    private func applyLevel() { node.volume = hushed ? 0 : level }

    /// Cuts the sound of the node without a click: the mixer takes a volume change over a few
    /// milliseconds, where stopping a node cuts the wave where it stands. `wait` blocks for the
    /// time of that slope, for the cuts that cannot be put off (a jump, a stop).
    @MainActor
    private func hush(wait: Bool) {
        guard isPlaying, !hushed else { return }
        hushed = true
        applyLevel()
        if wait { Thread.sleep(forTimeInterval: EngineVoice.slope) }
    }

    /// Lets the sound come back, an instant after the node started again.
    @MainActor
    private func unhush() {
        cut += 1
        let token = cut
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.cut == token else { return }
                self.hushed = false
                self.applyLevel()
            }
        }
    }

    /// The time a volume change is given to reach silence: the mixer takes about 26 ms once the
    /// change reaches it, a buffer of the card later (measured: 45 ms leaves nothing to cut).
    private static let slope = 0.045

    @MainActor
    var currentDevice: String? {
        get { PlayerEngine.shared.device }
        set { PlayerEngine.shared.device = newValue }
    }

    var deviceCurrentTime: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    /// The instant, on the clock of `play(atTime:)`, at which the last sample given will have been
    /// played: read on the clock of the samples, so that the next track starts on the very next
    /// one. Nil while the end of the file is not read yet, or when the node is not sounding.
    @MainActor
    var endTime: Double? {
        lock.lock()
        let given = framesGiven, ended = readEnded
        lock.unlock()
        guard isPlaying, ended, let last = node.lastRenderTime, last.isHostTimeValid,
              let played = node.playerTime(forNodeTime: last), played.isSampleTimeValid, played.sampleRate > 0 else { return nil }
        // The node counts the samples of the track, upstream of the time pitch: at another speed,
        // the same count takes less or more of the clock.
        let left = Double(given - played.sampleTime) / played.sampleRate / max(engine.speed, 0.5)
        guard left > 0 else { return nil }
        return AVAudioTime.seconds(forHostTime: last.hostTime) + left
    }

    @discardableResult
    func prepareToPlay() -> Bool { true }

    @MainActor
    @discardableResult
    func play() -> Bool {
        guard !isStopped else { return false }
        guard PlayerEngine.shared.start() else { return false }
        if seekingOnWorker {
            if !isPlaying { isPlaying = true; engine.voiceStarted() }
            return true
        }
        let gen = currentGeneration
        if nothingGiven(gen) { feedFirst(gen) }
        guard !isStopped else { return false }
        // A pause still on its slope is called off; the sound comes back without a step. A track
        // that starts at its first sample is left whole: its attack is part of the music.
        lock.lock()
        let fresh = base == 0 && framesPlayed == 0 && lastTime == 0
        lock.unlock()
        hushed = !fresh
        applyLevel()
        node.play()
        startsAt = nil
        isPlaying = true
        if fresh { cut += 1 } else { unhush() }
        PlayerEngine.shared.voiceStarted()
        return true
    }

    @MainActor
    @discardableResult
    func play(atTime time: Double) -> Bool {
        guard !isStopped else { return false }
        guard PlayerEngine.shared.start() else { return false }
        let gen = currentGeneration
        if nothingGiven(gen) { feedFirst(gen) }
        guard !isStopped else { return false }
        node.play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: time)))
        startsAt = time
        isPlaying = true
        PlayerEngine.shared.voiceStarted()
        return true
    }

    @MainActor
    func pause() {
        guard !isStopped else { return }
        let place = currentTime
        lock.lock(); lastTime = place; lock.unlock()
        // The sound goes down first, the node is paused once it is silent: no click.
        hush(wait: false)
        startsAt = nil
        isPlaying = false
        cut += 1
        let token = cut
        DispatchQueue.main.asyncAfter(deadline: .now() + EngineVoice.slope) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.cut == token, !self.isPlaying, !self.isStopped else { return }
                self.node.pause()
                self.hushed = false
                self.applyLevel()
            }
        }
        PlayerEngine.shared.voiceStopped()
    }

    @MainActor
    func stop() {
        lock.lock()
        if stopped { lock.unlock(); return }
        stopped = true
        generation += 1
        let closing = source
        source = nil
        lock.unlock()
        cancelFade()
        // Set to start later, its start not reached yet: stopped at once, first of all (before the source
        // is let go, which may wait on a pipe), so that it stops before that start. A slope would let
        // its first samples through, on its way down, past the start. Sounding: the sound goes down first.
        let beforeItsStart = startsAt.map { deviceCurrentTime < $0 } ?? false
        if beforeItsStart {
            hushed = true
            applyLevel()
            // `stop` waits for the callbacks of the sound thread: never under the lock. They take the
            // lock for an instant and never wait on the source.
            node.stop()
        } else {
            hush(wait: true)
        }
        startsAt = nil
        cut += 1
        // The source is let go outside the lock: a read waiting on a pipe gives way to a close.
        closing?.close()
        if !beforeItsStart { node.stop() }
        engine.detach(node)
        isPlaying = false
        PlayerEngine.shared.voiceStopped()
    }

    @MainActor
    func setVolume(_ volume: Float, fadeDuration: Double) {
        cancelFade()
        guard fadeDuration > 0, level != volume else {
            level = volume
            applyLevel()
            return
        }
        let from = level
        let steps = max(1, Int((fadeDuration / 0.01).rounded()))
        let timer = DispatchSource.makeTimerSource(queue: .main)
        var step = 0
        timer.schedule(deadline: .now() + 0.01, repeating: 0.01)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            step += 1
            let part = Float(min(1, Double(step) / Double(steps)))
            self.level = from + (volume - from) * part
            self.applyLevel()
            if step >= steps { self.fade?.cancel(); self.fade = nil }
        }
        fade = timer
        timer.resume()
    }

    @MainActor
    func soundingDevice(in outputs: [AudioDevice]) -> String? { currentDevice }

    /// The engine changed its card or its configuration: the voice takes its place back, where it was,
    /// and goes on sounding when it was.
    @MainActor
    func recover() {
        seek(to: currentTime)
    }

    // MARK: Jumping

    /// A new reading point: a new generation, what was given is dropped, at least one buffer is
    /// given before returning, and the sound goes on when it was playing.
    @MainActor
    private func seek(to seconds: Double) {
        let target = min(max(seconds, 0), duration)
        let wasPlaying = isPlaying
        lock.lock()
        guard !stopped, let source else { lock.unlock(); return }
        generation += 1
        let gen = generation
        base = target
        lastTime = target
        framesGiven = 0
        framesPlayed = 0
        readEnded = false
        finished = false
        rises = true
        let rate = source.sampleRate
        lock.unlock()
        hush(wait: true)
        // Waits for the callbacks of the sound thread: never under the lock.
        node.stop()
        startsAt = nil
        let pipe = source as? PipedSource
        if pipe?.isRetro == true || pipe?.isMovie == true || source is MovieAudioReader || source is ServerAudio {
            // Console replay, movie keyframes and HTTP byte ranges may all
            // take longer than a local seek. Keep them on the feeding queue.
            seekingOnWorker = true
            feedQueue.async { [weak self] in
                guard let self, self.stillCurrent(gen) else { return }
                try? source.seek(to: Int64(target * rate))
                self.fill(gen, buffers: 1)
                Task { @MainActor in
                    guard self.stillCurrent(gen) else { return }
                    self.seekingOnWorker = false
                    self.cut += 1
                    self.hushed = false
                    self.applyLevel()
                    if self.isPlaying, self.engine.start() { self.node.play() }
                    self.feedQueue.async { self.fill(gen) }
                }
            }
            return
        }
        // The source protects itself: a read in flight gives way to the seek. A read of the past
        // generation that was about to start may still take samples at the new place: it is let
        // finish, and the place is put back (which costs nothing when nothing moved it).
        try? source.seek(to: Int64(target * rate))
        feedQueue.sync {}
        try? source.seek(to: Int64(target * rate))
        feedFirst(gen)
        // The volume is given back at once: the first samples of the new place rise by themselves
        // (see `fill`), which does not depend on the instant the node starts to sound.
        cut += 1
        hushed = false
        applyLevel()
        if wasPlaying, PlayerEngine.shared.start() { node.play() }
    }

    // MARK: Feeding

    private var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    private var currentGeneration: Int {
        lock.lock(); defer { lock.unlock() }
        return generation
    }

    /// One buffer given before returning, so that the node has something to play at once; the rest
    /// of the 3 seconds is read behind, off the main thread.
    private func feedFirst(_ gen: Int) {
        feedQueue.sync { self.fill(gen, buffers: 1) }
        feedQueue.async { [weak self] in self?.fill(gen) }
    }

    private func nothingGiven(_ gen: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return gen == generation && framesGiven == 0 && !readEnded && !finished
    }

    /// Reads the file ahead of the sound, up to 3 seconds of it, and gives it to the node. Runs on
    /// the voice's own queue, one call at a time. The read itself is made outside the lock: a slow
    /// source (a network share, a pipe) must not hold up the window.
    private func fill(_ gen: Int, buffers: Int = .max) {
        var done = 0
        while done < buffers {
            done += 1
            lock.lock()
            guard gen == generation, !stopped, !readEnded, let source else { lock.unlock(); return }
            let ahead = framesGiven - framesPlayed
            let room = Int64(source.sampleRate * 3) - ahead
            guard room > 0 else { lock.unlock(); return }
            let wanted = Int(min(16_384, room))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(wanted)),
                  let channels = buffer.floatChannelData else { lock.unlock(); return }
            buffer.frameLength = AVAudioFrameCount(wanted)
            lock.unlock()
            let read: Int
            do {
                read = try source.read(wanted, left: channels[0], right: channels[1])
            } catch {
                read = 0
            }
            lock.lock()
            // The track was stopped or moved while the read went on: the buffer is dropped.
            guard gen == generation, !stopped else { lock.unlock(); return }
            guard read > 0 else {
                readEnded = true
                // Nothing left to be played either (an empty file, a jump to the very end): no
                // callback will come to say so.
                let over = framesPlayed >= framesGiven && !finished
                if over { finished = true; lastTime = duration }
                lock.unlock()
                if over { finish(gen) }
                return
            }
            buffer.frameLength = AVAudioFrameCount(read)
            if rises {
                // The first samples after a jump rise from silence over 10 ms: no step, no click.
                rises = false
                let span = min(read, Int(format.sampleRate * 0.010))
                for index in 0..<span {
                    let gain = Float(index) / Float(span)
                    channels[0][index] *= gain
                    channels[1][index] *= gain
                }
            }
            // Mono is made on the samples: both sides play their mean. A change is heard from the
            // next buffers filled, so the player jumps to where it is when the setting moves.
            if shapingBox.read().mono {
                for index in 0..<read {
                    let both = (channels[0][index] + channels[1][index]) * 0.5
                    channels[0][index] = both
                    channels[1][index] = both
                }
            }
            framesGiven += Int64(read)
            // Given under the lock: a stop of the node waits for the callbacks, and would then come
            // between a jump and the buffers it does not want.
            node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                self?.played(gen, frames: Int64(read))
            }
            lock.unlock()
        }
    }

    /// One buffer reached the ears: the next ones may be given, and the last one finishes the track.
    private func played(_ gen: Int, frames: Int64) {
        lock.lock()
        guard gen == generation, !stopped, !finished else { lock.unlock(); return }
        framesPlayed += frames
        let ended = readEnded && framesPlayed >= framesGiven
        if ended {
            finished = true
            lastTime = duration
        }
        lock.unlock()
        guard ended else {
            feedQueue.async { [weak self] in self?.fill(gen) }
            return
        }
        finish(gen)
    }

    /// Tells the player the track reached its end, when it was playing and nothing moved it since.
    private func finish(_ gen: Int) {
        Task { @MainActor in
            guard self.stillCurrent(gen), self.isPlaying else { return }
            self.isPlaying = false
            PlayerEngine.shared.voiceStopped()
            self.onFinish?()
        }
    }

    private func stillCurrent(_ gen: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return gen == generation && !stopped
    }

    @MainActor
    private func cancelFade() {
        fade?.cancel()
        fade = nil
    }
}
