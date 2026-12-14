import SwiftUI
import AVFoundation
import CoreAudio
import TuneMenderCore

// Keep the voice's audio callbacks on its feeding queue. The player-facing methods use the main actor.
extension EngineVoice: PlayerVoice {}

/// Plays the tracks of one album, one after the other.
@MainActor
final class Player: NSObject, ObservableObject {
    @Published private(set) var lineup = PlayQueue() {
        didSet {
            // A measure whose track left the queue is no longer worth its reading.
            pruneMeasures()
            // Stopping a player that was already empty must not erase the session of the last launch.
            guard !oldValue.tracks.isEmpty || !lineup.tracks.isEmpty else { return }
            sessionTouched = true
            saveSession()
        }
    }
    var queue: [Track] { lineup.tracks }
    var index: Int { lineup.index }
    private var successor: PlayQueue.Next?
    private var wantsPlayback = false
    private var workshopQueue = false
    /// Files opened from the Finder while they are in the queue: ejecting a drive must stop them too.
    private(set) var finderURLs: Set<URL> = []
    /// Looked up in the queue as it is now: a queue made anew from the collection holds none of them.
    var playsFinderFiles: Bool { !finderURLs.isEmpty && queue.contains { finderURLs.contains($0.url) } }
    @Published private(set) var albumFolder: URL?
    /// Id of the library album being played, when it does not come from the card.
    @Published private(set) var libraryAlbumID: String?
    @Published private(set) var cover: CGImage?
    @Published private(set) var albumName = ""
    let onlineLyrics = OnlineLyrics()
    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var isPlaying = false {
        didSet {
            if isPlaying != oldValue { visual.external.scheduleUpdate() }
            if isPlaying { movie?.show() }
            if isPlaying && !oldValue { onlineLyrics.beganPlaying() }
        }
    }
    /// Where the track is: in its own object, so that the half-second tick redraws the slider and the
    /// clocks, and nothing else of the window.
    let playhead = Playhead()
    var position: Double {
        get { playhead.position }
        set { playhead.position = newValue }
    }
    private(set) var duration: Double {
        get { playhead.duration }
        set { playhead.duration = newValue }
    }
    @Published var error: String?
    /// The equaliser of the player, kept from one launch to the next.
    @Published private(set) var equaliser = Equaliser.load()
    /// The equaliser heard now: the setting of the album being played when it has one, else the
    /// general one. The general setting is never changed by an album.
    @Published private(set) var heardEqualiser = Equaliser()
    /// True when the album of the track being played has a setting of its own.
    @Published private(set) var albumSettingActive = false
    @Published private(set) var genreSettingActive = false
    private let genreSound = AlbumSound(file: LibraryIndex.supportDirectory.appendingPathComponent("genre-sound.json"))
    /// The other ways the player shapes the sound, kept from one launch to the next.
    @Published private(set) var shaping = SoundShaping.load()
    /// The curves saved under a name of their own, kept from one launch to the next.
    @Published private(set) var equaliserPresets = EqualiserPresets.load()

    /// In which order the queue is played. Shuffling lays an order over the queue and leaves it as it is.
    @Published var shuffles = UserDefaults.standard.bool(forKey: "playerShuffle") {
        didSet {
            guard shuffles != oldValue else { return }
            UserDefaults.standard.set(shuffles, forKey: "playerShuffle")
            lineup.setShuffle(shuffles)
            updateSuccessor()
        }
    }
    @Published var again = PlayOrder.Again(rawValue: UserDefaults.standard.string(forKey: "playerRepeat") ?? "") ?? .off {
        didSet { UserDefaults.standard.set(again.rawValue, forKey: "playerRepeat"); updateSuccessor() }
    }
    /// The sleep timer running now; never kept from one launch to the next.
    @Published private(set) var sleep: SleepTimer?
    /// The track being played is the last one: the next waits, paused, at its start. Never kept.
    @Published var stopsAfterTrack = false {
        didSet { if stopsAfterTrack { dropUpcoming() } }
    }
    /// The passage being repeated, in seconds of the track: A, then B once it is marked.
    @Published private(set) var loop: (start: Double?, end: Double?) = (nil, nil)
    /// The album and the cover of a track of the collection: a queue put together by hand mixes albums.
    var lookup: ((URL) -> (album: String, cover: CGImage?)?)?
    /// True once the queue holds more than what one album, artist or genre gave.
    private var mixed = false

    /// True while the file of the track asked for is being fetched (a network share takes a moment).
    @Published private(set) var isLoading = false

    private var audio: PlayerVoice? { didSet { noteSoundingOutput() } }
    /// Where the sound was last said to be (see `soundingOutput`); nil until it was said once.
    private var toldOutput: String??
    /// Voices made to follow the track that plays: their card is looked at again when they take over
    /// (a card that came back meanwhile). Held weakly: a voice let go of leaves no trace.
    private let followers = NSHashTable<AnyObject>.weakObjects()
    /// The sample rate of the track being played, in Hz: the one written in the index, else the one
    /// the engine reads the file at. 0 when neither is known.
    var playingRate: Int {
        if let rate = current?.sampleRate, rate > 0 { return rate }
        return Int((audio as? EngineVoice)?.sampleRate ?? 0)
    }
    /// The factor applied to `audio`'s volume: 1 when nothing corrects it.
    private var audioGain: Float = 1
    /// What the sleep timer leaves of the volume: 1 until its last 20 seconds.
    private var sleepFactor: Float = 1
    /// The level deck A asks for while the booth is still reading the track the player plays: the
    /// fader of the deck is already the one of the sound heard. 1 the rest of the time.
    private var boothFactor: Float = 1

    /// The booth takes the track over: until its deck has it, the fader of that deck turns the player.
    func followBooth(_ factor: Float) {
        let wanted = min(1, max(0, factor))
        guard wanted != boothFactor else { return }
        boothFactor = wanted
        audio?.volume = level(audioGain)
        if var ready = upcoming {
            ready.player.volume = level(ready.gain)
            upcoming = ready
        }
    }
    /// The track that fades out under the one that plays.
    private var leaving: PlayerVoice?
    /// The next track, set to start at the very instant this one ends: no blank between the two.
    /// `url` names the track in the queue; `audio` is the file it is read from (the track itself
    /// when ffmpeg decodes it as it plays).
    private var upcoming: (player: PlayerVoice, id: UUID, url: URL, data: Data?, audio: URL, gain: Float, track: Track)?
    private func dropUpcoming() {
        upcoming?.player.stop()
        upcoming = nil
    }
    /// Seconds one track fades into the next; 0 is none.
    static var fade: Double { UserDefaults.standard.double(forKey: "playerFade") }
    /// Whether the tracks of one album fade into each other too.
    static var fadesInAlbum: Bool { UserDefaults.standard.bool(forKey: "playerFadeInAlbum") }
    /// Whether the correction stored in the tags of a track is applied to its volume.
    static var evensVolume: Bool { UserDefaults.standard.bool(forKey: "playerEvenVolume") }
    /// Whether a long track starts again where it was left. On by default.
    static var resumeLong: Bool { UserDefaults.standard.object(forKey: "playerResumeLong") as? Bool ?? true }
    /// Whether a card that goes away pauses the music. On by default.
    static var pauseOnUnplug: Bool { UserDefaults.standard.object(forKey: "playerPauseOnUnplug") as? Bool ?? true }
    /// Whether the equaliser is on. Kept here so that `usesEngine` decodes nothing at each track.
    static var equaliserOn = false
    /// Whether anything of the sound shaping changes the sound. Kept like `equaliserOn`.
    static var shapingOn = false
    /// Whether the tracks are played by TuneMender's own engine rather than by the player of macOS:
    /// always, unless the setting asks for the old player and neither the equaliser nor the sound
    /// shaping is at work.
    static var usesEngine: Bool { !UserDefaults.standard.bool(forKey: "playerSystemVoice") || equaliserOn || shapingOn || (evensVolume && UserDefaults.standard.bool(forKey: "playerGainBoost")) }
    private var timer: Timer?
    /// How loud the player is, from 0 to 1, whatever the volume of the Mac; kept from one launch to the next.
    @Published var volume: Float = (UserDefaults.standard.object(forKey: "playerVolume") as? Float).map { min(1, max(0, $0)) } ?? 1 {
        didSet {
            AppModel.current?.booth.playerSoundChanged()
            audio?.volume = level(audioGain)
            if var ready = upcoming {
                ready.player.volume = level(ready.gain)
                upcoming = ready
            }
            UserDefaults.standard.set(volume, forKey: "playerVolume")
            if volume > 0 { audible = volume }
        }
    }
    /// The volume to come back to when the sound is cut then put back.
    private var audible: Float = 1
    /// Cuts the sound, or puts it back where it was.
    func toggleMute() { volume = volume > 0 ? 0 : max(0.1, audible) }

    // MARK: Sound output

    /// The sound cards of the Mac, asked again when one comes or goes: never at each track.
    @Published private(set) var outputs: [AudioDevice] = []
    /// The output chosen for the player is not there: its sound is on that of the system.
    @Published private(set) var outputMissing = false
    /// The card the player sends its sound to; empty is the output of the system.
    static var outputUID: String { UserDefaults.standard.string(forKey: "playerOutput") ?? "" }

    /// The card chosen, when it is there to take the sound.
    private var chosenOutput: String? {
        let uid = Player.outputUID
        guard !uid.isEmpty, outputs.contains(where: { $0.uid == uid && $0.outputs > 0 }) else { return nil }
        return uid
    }

    /// Where the player's sound goes now: the card the track is sounding on (after any fall back to
    /// the system's output), or, with no track, the card chosen when it is there. Nil is the output of
    /// the system. A card chosen that comes back is used from the next track on: until then the sound
    /// stays where it is, and the booth's room that follows the player stays with it.
    var soundingOutput: String? {
        if let audio { return audio.soundingDevice(in: outputs) }
        return chosenOutput
    }

    /// A track begins: the card chosen is put on now if the sound is not there yet (a card that came
    /// back while the track before played).
    private func reconcileCard(_ voice: PlayerVoice) {
        let wanted = chosenOutput
        guard voice.soundingDevice(in: outputs) != wanted, voice.currentDevice != wanted else { return }
        voice.currentDevice = wanted
    }

    /// Tells the booth when the sound is no longer where it was: a track that begins on a card that
    /// came back, a fall back to the system's output, the setting changed. Said only on a change.
    private func noteSoundingOutput() {
        let now = soundingOutput
        guard toldOutput != .some(now) else { return }
        toldOutput = .some(now)
        AppModel.current?.booth.playerOutputChanged()
    }

    /// True when the setting names a card that is not there.
    private var isOutputMissing: Bool {
        let uid = Player.outputUID
        return !uid.isEmpty && !outputs.contains(where: { $0.uid == uid && $0.outputs > 0 })
    }

    /// The setting was changed: the track goes on at the same place on the new output. A player
    /// that sounds keeps the card it was made for, so the track is made again; the one set to
    /// follow is made again with it.
    func outputChanged() {
        let missing = isOutputMissing
        if missing != outputMissing { outputMissing = missing }
        moveToOutput()
        // A booth whose room follows the player follows it there too.
        noteSoundingOutput()
    }

    /// Makes the track being played again where it is, on the output that is now the right one.
    private func moveToOutput() {
        guard let audio, queue.indices.contains(index) else { return }
        let wanted = chosenOutput
        // Already there: nothing to cut. A player on the output of the system names no card of ours.
        let sounding = audio.soundingDevice(in: outputs)
        guard sounding != wanted else { return }
        let keptLoop = loop
        start(at: index, playing: isPlaying || (isLoading && wantsPlayback), resumingAt: currentTime, silent: true)
        loop = keptLoop
        if keptLoop.end != nil { dropUpcoming() }
    }

    /// The setting changed: the track goes on at the same place with the engine now chosen.
    func engineChanged() {
        guard let audio, queue.indices.contains(index) else { return }
        let keptLoop = loop
        start(at: index, playing: isPlaying || (isLoading && wantsPlayback), resumingAt: currentTime, silent: true)
        loop = keptLoop
        if keptLoop.end != nil { dropUpcoming() }
    }

    /// The key of the album the track being played belongs to; nil when it names no album.
    var currentAlbumKey: String? { current?.albumKey }

    /// The equaliser that track sounds with: its album's setting when it has one, else the general one.
    private func equaliserHeard(for track: Track) -> Equaliser {
        if let key = track.albumKey, let setting = albumSound.equaliser(for: key) { return setting }
        return track.genreKey.flatMap { genreSound.equaliser(for: $0) } ?? equaliser
    }

    func setGenreSetting(_ on: Bool) {
        guard let key = current?.genreKey, !albumSettingActive else { return }
        if on { genreSound.set(heardEqualiser, for: key) } else { genreSound.forget(key) }
        if updateHeardEqualiser() { engineChanged() }
    }

    /// Puts the general equaliser away. The album setting being played, if any, stays heard and is
    /// never written over: the general one comes back with the next track that has no setting.
    /// Turning it on or off may change the player that sounds, which is then made again.
    func setEqualiser(_ new: Equaliser) {
        guard new != equaliser else { return }
        new.save()
        equaliser = new
        AppModel.current?.booth.playerSoundChanged()
        if updateHeardEqualiser() { engineChanged() }
    }

    /// Puts a setting on the equaliser being heard: the album's when it has one, else the general one.
    func setHeardEqualiser(_ new: Equaliser) {
        guard new != heardEqualiser else { return }
        if let key = currentAlbumKey, albumSound.equaliser(for: key) != nil {
            albumSound.set(new, for: key)
            if updateHeardEqualiser() { engineChanged() }
        } else if let key = current?.genreKey, genreSettingActive {
            genreSound.set(new, for: key)
            if updateHeardEqualiser() { engineChanged() }
        } else {
            setEqualiser(new)
        }
    }

    /// Keeps the setting being heard for the album being played, or forgets it and comes back to the
    /// general setting.
    func setAlbumSetting(_ on: Bool) {
        guard let key = currentAlbumKey else { return }
        if on {
            guard albumSound.equaliser(for: key) == nil else { return }
            albumSound.set(heardEqualiser, for: key)
        } else {
            guard albumSound.equaliser(for: key) != nil else { return }
            albumSound.forget(key)
        }
        if updateHeardEqualiser() { engineChanged() }
    }

    /// Reads the setting the track being played must be heard with, applies it, and says whether the
    /// player that sounds has to be made again.
    @discardableResult
    private func updateHeardEqualiser() -> Bool {
        let usedEngine = Player.usesEngine
        let setting = currentAlbumKey.flatMap { albumSound.equaliser(for: $0) }
        let active = setting != nil
        if albumSettingActive != active { albumSettingActive = active }
        let genre = current?.genreKey.flatMap { genreSound.equaliser(for: $0) }
        if genreSettingActive != (genre != nil) { genreSettingActive = genre != nil }
        let wanted = setting ?? genre ?? equaliser
        Player.equaliserOn = wanted.enabled
        if wanted != heardEqualiser {
            heardEqualiser = wanted
            PlayerEngine.shared.apply(wanted)
        }
        return Player.usesEngine != usedEngine
    }

    /// Puts other ways to shape the sound on the player, at once: kept, shown, and heard while the
    /// track plays. Going from neutral to not, or back, may change the player that sounds, which
    /// is then made again when the settings ask for the player of macOS.
    func setShaping(_ new: SoundShaping) {
        guard new != shaping else { return }
        let toggled = new.isNeutral != shaping.isNeutral
        let speedChanged = new.speed != shaping.speed
        let monoChanged = new.mono != shaping.mono
        new.save()
        let balanceChanged = new.balance != shaping.balance
        shaping = new
        if balanceChanged { AppModel.current?.booth.playerSoundChanged() }
        Player.shapingOn = !new.isNeutral
        PlayerEngine.shared.apply(new)
        // The next track was set to start at an instant that the old speed gave: it is set again
        // soon, from where the track really ends now.
        if speedChanged { dropUpcoming() }
        // Mono is in the samples already given to the engine: the track is taken again from where it
        // is, and the next one set again, so that the change is heard at once.
        if monoChanged {
            dropUpcoming()
            if current != nil, audio is EngineVoice { seek(to: currentTime) }
        }
        if toggled, UserDefaults.standard.bool(forKey: "playerSystemVoice") { engineChanged() }
    }

    /// Saves the curve being heard under `name`, and keeps it for the next launch.
    /// False when the name is empty or the list is full and the name is new.
    @discardableResult
    func saveEqualiserPreset(named name: String) -> Bool {
        var presets = equaliserPresets
        guard presets.save(name, gains: heardEqualiser.gains) != nil else { return false }
        equaliserPresets = presets
        presets.save()
        return true
    }

    @discardableResult
    func renameEqualiserPreset(_ id: UUID, to name: String) -> Bool {
        var presets = equaliserPresets
        guard presets.rename(id, to: name) else { return false }
        equaliserPresets = presets
        presets.save()
        return true
    }

    func deleteEqualiserPreset(_ id: UUID) {
        var presets = equaliserPresets
        presets.delete(id)
        equaliserPresets = presets
        presets.save()
    }

    /// Reads the sound cards again: one came or went. When the card of the player went away, the
    /// track goes on through the output of the system, and the loss is said once.
    private func refreshOutputs() {
        let found = AudioDevice.all()
        // The card the engine was sounding on left the list: the music pauses before the sound
        // can leave through another one.
        if found != outputs, let sounding = PlayerEngine.shared.soundingUID,
           !found.contains(where: { $0.uid == sounding }) {
            outputWentAway()
        }
        if found != outputs { outputs = found }
        // The next track was set to start on a card that is no longer the right one (the card chosen
        // came back after it was made): let go of before it sounds, and made again on the right card,
        // or started afresh when this track ends.
        if let ready = upcoming, ready.player.soundingDevice(in: outputs) != chosenOutput { dropUpcoming() }
        let missing = isOutputMissing
        let went = missing && !outputMissing
        if missing != outputMissing { outputMissing = missing }
        defer { noteSoundingOutput() }
        guard went, audio != nil else { return }
        AppModel.current?.toast(L("The player's output is unplugged: the sound plays on the system's."), kind: .warning)
        moveToOutput()
    }

    /// The card the player was sounding on left the Mac: the music pauses before the sound goes out
    /// on another one. Called by the engine before it recovers, and by the check of the card list.
    /// The mixing booth is not concerned.
    func outputWentAway() {
        guard Player.pauseOnUnplug else { return }
        guard isPlaying || (isLoading && wantsPlayback) else { return }
        if isLoading {
            wantsPlayback = false
            isPlaying = false
            clearSleep()
            return
        }
        guard let audio else { return }
        wantsPlayback = false
        dropNeighbours()
        audio.pause()
        position = currentTime
        isPlaying = false
        timer?.invalidate()
        timer = nil
        keepResumePlace()
        clearSleep()
        saveSession()
    }

    /// The setting was changed: the track playing takes the correction at once, or gives it up,
    /// in a ramp; the track already ready to follow takes it too, before it sounds.
    func evenVolumeChanged() {
        resetGainReads()
        if Player.usesEngine, audio is SystemVoice { engineChanged() }
        if let audio, let track = current {
            if Player.evensVolume {
                if let gain = gains[track.trackKey]?.factor {
                    audioGain = gain
                    audio.setVolume(level(gain), fadeDuration: 0.4)
                } else {
                    audioGain = 1
                    audio.setVolume(level(1), fadeDuration: 0.4)
                    readGainLater(track, player: audio)
                }
            } else {
                audioGain = 1
                audio.setVolume(level(1), fadeDuration: 0.4)
            }
        }
        if var ready = upcoming {
            if Player.evensVolume {
                if let gain = gains[ready.track.trackKey]?.factor {
                    ready.gain = gain
                    ready.player.volume = level(gain)
                    upcoming = ready
                } else {
                    ready.gain = 1
                    ready.player.volume = level(1)
                    upcoming = ready
                    readGainLater(ready.track, player: ready.player)
                }
            } else if ready.gain != 1 {
                ready.gain = 1
                ready.player.volume = level(1)
                upcoming = ready
            }
        }
        if !Player.evensVolume {
            // A measure under way is no longer wanted; what is already kept stays.
            measuring?.task.cancel()
            measuring = nil
            pendingMeasures.removeAll()
        }
    }

    #if DEBUG
    /// For checks while developing: what the player that sounds is set to, and its correction.
    var debugLevel: String { "\(audio is EngineVoice ? "engine" : "system") at \(String(format: "%.2f", audio?.currentTime ?? -1))/\(String(format: "%.2f", audio?.duration ?? -1)) volume \(audio?.volume ?? -1) gain \(audioGain) next \(upcoming?.gain ?? -1) device \(audio?.currentDevice ?? "system") eq \(heardEqualiser.enabled ? "on" : "off") headroom \(String(format: "%.2f", heardEqualiser.headroom)) preamp \(String(format: "%.2f", heardEqualiser.preamp)) shaping \(String(format: "%.2f", shaping.balance)) mono \(shaping.mono ? 1 : 0) speed \(String(format: "%.2f", shaping.speed)) pitch \(String(format: "%.1f", shaping.pitch)) night \(shaping.night.rawValue) room \(shaping.room.rawValue) headphones \(shaping.headphones.rawValue) limiter \(shaping.limiter ? 1 : 0)" }
    /// The place kept for the track being played: its name and seconds, or "none".
    var debugResume: String {
        guard let track = current else { return "none" }
        guard let entry = resumeStore.place(for: fileKey(for: track)) else { return "none" }
        return "\(track.title) \(String(format: "%.1f", entry.seconds)) \(String(format: "%.0f", entry.date.timeIntervalSince1970))"
    }
    #endif

    /// What the music looks like: the scenes and the shape of the track.
    let visual = Visual()
    /// The sources ffmpeg feeds for the tracks macOS cannot decode.
    let piped = Piped()
    private var movie: MovieWindow?
    private weak var serverAudio: ServerAudio?
    private var preparedMIDI: (file: URL, audio: URL)?
    /// Where the track is at this very instant, from its own beginning; `position` follows it four
    /// times a second. A track of a CUE sheet starts partway into its file.
    var currentTime: Double { max(0, (audio?.currentTime ?? 0) - cueStart) }
    /// Where the track being played starts in its file, in seconds. 0 outside a CUE track.
    var analysisPosition: VisualPosition {
        VisualPosition(time: currentTime, cueStart: cueStart, cueEnd: cueEnd)
    }

    private var cueStart: Double { Double(current?.cue?.start ?? 0) / 1000 }
    /// Where the track being played ends in its file, in seconds.
    private var cueEnd: Double? { current?.cue.map { Double($0.end) / 1000 } }
    /// The end of the track being played in its file: the end of the CUE track, else the end of the file.
    private var trackEnd: Double { cueEnd ?? audio?.duration ?? 0 }
    /// The next track is the next passage of the same file: the file must not be loaded again.
    private func isNextCueTrack(_ current: Track, _ next: Track) -> Bool {
        guard let cue = current.cue, let following = next.cue else { return false }
        return next.url == current.url && following.index == cue.index + 1
    }
    /// Files held in memory: the current track and its neighbours, fetched ahead so that
    /// « suivant » and « précédent » start at once even from a network share.
    private var loaded: [URL: Data] = [:]
    /// A correction and where it came from: a tag wins over a measure, always.
    private struct Gain {
        var factor: Float
        var measured: Bool
    }
    /// The correction of each track, by its key: the track's id, which tells the passages of one
    /// file apart. It holds both tags and measures for the life of this queue.
    private var gains: [String: Gain] = [:]
    private var gainGeneration = 0
    private var gainJobs: [String: Task<Float?, Never>] = [:]
    private func resetGainReads() {
        gainGeneration &+= 1
        gainJobs.values.forEach { $0.cancel() }
        gainJobs.removeAll()
        measuring?.task.cancel()
        measuring = nil
        pendingMeasures.removeAll()
        failedMeasures.removeAll()
        gains.removeAll()
    }

    /// Measuring a whole album must never delay opening the first track or its successor.
    private func scheduleGain(_ track: Track, options: AlbumGain.Options) {
        let album = options.album ? track.albumKey : nil
        let key = album ?? track.trackKey
        guard gainJobs[key] == nil else { return }
        let library = AppModel.current?.library.albums ?? []
        let queue = queue
        let ffmpeg = AppModel.current?.converter?.ffmpeg
        let store = loudness
        let job = Task.detached(priority: .utility) { () -> Float? in
            var tracks = [track]
            if let album {
                if let group = library.first(where: { $0.tracks.contains(where: { $0.id == track.trackKey }) }) {
                    tracks = group.tracks.compactMap(\.asTrack)
                    guard tracks.count == group.tracks.count else { return nil }
                } else {
                    tracks = queue.filter { $0.albumKey == album }
                }
            }
            var seen = Set<String>()
            tracks = tracks.filter { seen.insert($0.trackKey).inserted }
            return await AlbumGain.factor(for: tracks, options: options, ffmpeg: ffmpeg, store: store)
        }
        gainJobs[key] = job
        Task { [weak self] in
            let factor = await job.value
            guard let self, !job.isCancelled else { return }
            self.gainJobs[key] = nil
            guard let factor, Player.evensVolume else { return }
            let gain = Gain(factor: factor, measured: false)
            for item in self.queue where (album == nil ? item.trackKey == key : item.albumKey == album) {
                self.gains[item.trackKey] = gain
                self.apply(gain, to: item)
            }
        }
    }
    /// The identity of the files this queue has already asked the disk about.
    private var fileKeys: [String: String] = [:]
    /// The corrections measured by TuneMender itself, kept from one launch to the next.
    private let loudness = LoudnessStore(file: LoudnessStore.file(in: LibraryIndex.supportDirectory))
    /// The equaliser settings kept for albums, kept from one launch to the next.
    private let albumSound = AlbumSound(file: AlbumSound.file(in: LibraryIndex.supportDirectory))
    private let resumeStore = ResumeStore(file: ResumeStore.file(in: LibraryIndex.supportDirectory))
    /// The one measure under way, and the tracks that wait for their turn. One at a time.
    private var measuring: (track: Track, key: String, task: Task<LoudnessMeasure.Result?, Never>)?
    private var pendingMeasures: [(track: Track, key: String)] = []
    /// Tracks that could not be measured this session: they are not asked again at each play.
    private var failedMeasures: Set<String> = []
    /// Where a track was resumed from, to say it once the sound is there.
    private var resumeNotice: (key: String, seconds: Double)?
    /// The track the sound currently belongs to, which a queue change may already have replaced.
    private var playingTrack: Track?
    /// Counts the ticks of the timer, to keep the place every thirty seconds.
    private var resumeTicks = 0
    private var fetching: Set<URL> = []
    /// The reads going on, so that one nobody waits for any more can be stopped.
    private var fetches: [URL: Task<Void, Never>] = [:]
    private var starting: Task<Void, Never>?
    private var wantedFiles: Set<URL> = []
    /// Changes at every start or stop, so that a late fetch does not start an old request.
    private var request = 0
    /// Where a resumed track has to start, once it is ready; applied once, then forgotten.
    private var pendingSeek: Double?
    /// Where a deck of the booth is, asked again at the moment the player takes its track over.
    private var pendingPlace: (() -> Double)?
    /// True once this launch had a queue: a launch that never had one (its drive was not plugged in,
    /// nothing was played) leaves the session of the last one as it is when it quits.
    private(set) var sessionTouched = false
    /// A track prepared for the resumed session says nothing when it cannot be prepared.
    private var silentStart = false
    /// Counts the ticks of the timer, to keep the place every ten seconds.
    private var sessionTicks = 0
    /// Seconds of the track being played actually heard since it started, and whether it has been
    /// kept in the history. Reset whenever a track starts, including the same one again.
    private var heardSeconds: Double = 0
    private var countedListen = false
    /// Bigger files are not kept in memory.
    private static let preloadLimit: Int64 = 250_000_000

    /// The size of the file, asked of the disk when the track does not know it yet (opened from the Finder).
    private static func fileSize(of track: Track) -> Int64 {
        guard track.fileSize == 0 else { return track.fileSize }
        return Int64((try? track.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    /// The left and right arrows move within the track being played.
    private var keys: Any?
    /// The keys of the listening queue, while its column has the focus.
    var queueKey: (@MainActor (NSEvent) -> Bool)?
    /// Gives the keys to the queue, when it is opened from the keyboard.
    var queueFocus: (@MainActor () -> Void)?
    static let step: Double = 5

    override init() {
        super.init()
        heardEqualiser = equaliser
        Player.equaliserOn = equaliser.enabled
        Player.shapingOn = !shaping.isNeutral
        visual.player = self
        // The card changed under the engine: the track set to follow is let go, and set again later.
        PlayerEngine.shared.willRecover = { [weak self] in self?.dropUpcoming() }
        // The card that was sounding left the Mac: the music pauses before it goes elsewhere.
        PlayerEngine.shared.outputWentAway = { [weak self] in self?.outputWentAway() }
        // A card plugged in or pulled out can take the player's output away, or give it back.
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshOutputs()
                // Wireless cards give their name and their channels a moment after they appear.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.refreshOutputs()
            }
        }
        // The sound cards that are there now.
        refreshOutputs()
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Key events come on the main thread.
            let code = event.keyCode, flags = event.modifierFlags.rawValue, number = event.windowNumber
            let typed = event.charactersIgnoringModifiers ?? ""
            let moved = MainActor.assumeIsolated {
                self?.queueKey?(event) == true
                    || self?.arrow(code, typed, flags: NSEvent.ModifierFlags(rawValue: flags), windowNumber: number, repeating: event.isARepeat) == true
            }
            return moved ? nil : event
        }
    }

    /// True when the key moved the playback: the space bar pauses and resumes, an arrow alone moves
    /// within the track, with Command it goes to the previous or next track, as in the music players
    /// of the Mac. Keys are left alone
    /// while text is being typed, under a sheet, in a menu, or with another modifier key.
    private func arrow(_ code: UInt16, _ typed: String, flags: NSEvent.ModifierFlags, windowNumber: Int, repeating: Bool) -> Bool {
        // The name of a preset is being typed: every key belongs to the field.
        guard !visual.presetNaming else { return false }
        // Shift with P opens a panel, with F closes the panels or brings them back.
        // M opens the mixing booth, with or without music playing.
        guard let model = AppModel.current, !model.booth.shown else { return false }
        // In solo the reader of the floating player takes the keys too.
        let flying = visual.solo ? visual.flyingPlayer?.reader : nil
        let fromFlying = flying?.windowNumber == windowNumber
        guard let window = fromFlying ? flying : NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
              window.windowNumber == windowNumber, window.attachedSheet == nil, !(window.firstResponder is NSText) else { return false }
        // A job that rewrites files blocks everything, the keys of the player included.
        if model.isBusy, model.progress?.keepsPlaying != true { return false }
        let modifiers = flags.intersection([.option, .control, .command, .shift])
        // From the floating reader: Space, ⌘P and ⌘←/⌘→, by this same code and with the same guards.
        // L and ⌘L stay to the floating player; V, F, M and the rest do nothing.
        if fromFlying {
            // While the booth is on air and out of sight, ⌘P does not start the player: that would cut the mix.
            let plays = (code == 49 && modifiers.isEmpty) || (modifiers == .command && typed.lowercased() == "p")
            if plays, model.booth.onAir { return true }
            guard current != nil else { return false }
            if code == 49, modifiers.isEmpty {
                if !repeating { toggle() }
                return true
            }
            if modifiers == .command, typed.lowercased() == "p" {
                if !repeating { toggle() }
                return true
            }
            if modifiers == .command, code == 123 || code == 124 {
                if visual.expanded || visual.stage {
                    if !visual.picker { visual.step(code == 123 ? -1 : 1) }
                } else if code == 123 { previous() } else if hasNext { next() }
                return true
            }
            return false
        }
        // L and ⌘L show or fold the listening queue, on an ordinary page. In the large player ⌘L
        // belongs to the list of that page, and the welcome screen keeps its keys.
        // The letter, wherever the layout of the keyboard puts it.
        if typed.lowercased() == "l", modifiers.isEmpty || modifiers == .command {
            guard !repeating else { return true }
            let welcome = model.source == nil
                && (model.library.connected.isEmpty || (model.library.active == nil && model.playlists.playlist(model.playlists.open) == nil))
            if !welcome, !visual.expanded, !visual.stage {
                // The detached player keeps its queue in a floating module: the same two keys show or hide it.
                if visual.playerDetached { visual.toggleFlyingQueue(); return true }
                visual.queueShown.toggle()
                if visual.queueShown { queueFocus?() }
                return true
            }
            return false
        }
        // During a job that keeps playing, nothing opens over its card: the booth and the panels wait too.
        if code == 46, modifiers.isEmpty, !model.library.connected.isEmpty { if !model.isBusy { model.booth.open() }; return true }
        // While the booth is on air and out of sight, ⌘P does not start the player: that would cut the mix.
        if modifiers == .command, typed.lowercased() == "p", model.booth.onAir, !model.booth.shown { return true }
        let panels = modifiers == .shift && (code == 35 || code == 3)
        if panels, model.isBusy { return true }
        guard current != nil, panels || flags.intersection([.option, .control, .shift]).isEmpty else { return false }
        if panels {
            if code == 35 { visual.newPanel() } else { visual.togglePanels() }
            return true
        }
        // Detached, the bar that carried ⌘P has left the window: the key is kept here.
        if visual.playerDetached, !visual.expanded, modifiers == .command, typed.lowercased() == "p" {
            if !repeating { toggle() }
            return true
        }
        // The large player and the scenes have their own keys: V, F, S, up, down, Escape.
        // During a job that keeps playing, opening the large player or the stage waits: only the
        // transport, the volume and the queue stay.
        let opens = model.isBusy && ["v", "f"].contains(typed.lowercased())
        if !flags.contains(.command), !opens, visual.key(typed, code: code) { return true }
        if visual.picker, code == 49 { return false } // Space activates the focused choice.
        guard code == 123 || code == 124 || code == 49 else { return false }
        if code == 49 {
            guard !flags.contains(.command) else { return false }
            toggle()
        } else if flags.contains(.command) {
            // In the large player and in full screen these two keys go from scene to scene.
            if visual.expanded || visual.stage {
                if !visual.picker { visual.step(code == 123 ? -1 : 1) }
            } else if code == 123 { previous() } else if hasNext { next() }
        } else {
            seek(to: currentTime + (code == 123 ? -Player.step : Player.step))
        }
        return true
    }

    /// macOS has no Ogg Vorbis decoder: ffmpeg writes a copy for the player when it is there.
    static func canPlay(_ track: Track) -> Bool { PlayQueue.canPlay(track) }

    /// A track macOS cannot decode itself, which ffmpeg decodes as it plays.
    static func needsDecoding(_ track: Track) -> Bool { !track.isVideo && OpenedFiles.isPiped(track.url) }

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var hasNext: Bool { successor != nil }

    func isCurrent(_ track: Track) -> Bool { current?.id == track.id }

    /// Starts `track`, with the rest of its album queued behind it.
    func play(_ track: Track? = nil, in album: Album) {
        let tracks = album.tracks
        let first = track.flatMap { wanted in tracks.firstIndex { $0.id == wanted.id } }
            ?? tracks.firstIndex(where: Player.canPlay)
        guard let first else { error = L("No playable track in this album."); return }
        workshopQueue = false
        lineup = PlayQueue(tracks, first: first, shuffled: shuffles)
        AppModel.current?.undo.forget(.queue)
        mixed = false
        albumFolder = album.folder
        libraryAlbumID = nil
        cover = nil
        albumName = album.displayName
        start(at: first)
    }

    /// Plays an album of a library, from `url` or from its first playable track.
    func play(_ url: URL? = nil, in album: LibraryAlbum, cover: CGImage?) {
        play(url, tracks: album.tracks, id: album.id, name: album.title, cover: cover)
    }

    /// Plays tracks of the collection one after the other: an album, or all the albums of an artist.
    /// `shuffled` turns the shuffle on and starts anywhere; `mixed` says the tracks come from several
    /// albums, each then shown with its own cover.
    func play(_ url: URL? = nil, tracks list: [LibraryTrack], id: String, name: String, cover: CGImage?, shuffled: Bool = false, mixed: Bool = false) {
        play(url, queue: list.compactMap(\.asTrack), id: id, name: name, cover: cover, shuffled: shuffled, mixed: mixed)
    }

    /// The same with tracks ready for the player: a list may hold files that are in no collection.
    func play(_ url: URL? = nil, queue tracks: [Track], id: String, name: String, cover: CGImage?, shuffled: Bool = false, mixed: Bool = false) {
        let playable = tracks.indices.filter { Player.canPlay(tracks[$0]) }
        let first = url.flatMap { wanted in tracks.firstIndex { $0.id == wanted } } ?? (shuffled ? playable.randomElement() : playable.first)
        guard let first else { error = L("No playable track."); return }
        workshopQueue = false
        if shuffled { shuffles = true }
        lineup = PlayQueue(tracks, first: first, shuffled: shuffles)
        AppModel.current?.undo.forget(.queue)
        self.mixed = mixed
        albumFolder = nil
        libraryAlbumID = id
        self.cover = cover
        albumName = name
        start(at: first)
    }

    func inUse(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        if leaving != nil || upcoming?.url.resolvingSymlinksInPath().path == path { return true }
        if (isLoading || audio != nil), current?.url.resolvingSymlinksInPath().path == path { return true }
        return AppModel.current?.booth.decks.contains {
            $0.track?.url.resolvingSymlinksInPath().path == path
        } == true
    }

    func fileInfo(_ track: Track) {
        guard track.url.isFileURL, track.kind == .mp3 else { return }
        MP3InfoWindow.show(track, player: self) { [weak self] url in
            Task {
                let fresh = await Task.detached { TuneMenderCore.Scanner.readTrack(url)?.track }.value
                guard let self, let fresh else { return }
                self.loaded[url] = nil
                self.fileKeys[fresh.trackKey] = nil
                self.lineup.refresh(fresh)
                self.evenVolumeChanged()
                self.refreshAlbum()
                self.updateHeardEqualiser()
                self.saveSession()
                if let store = AppModel.current?.library, store.albums.contains(where: {
                    $0.tracks.contains(where: { $0.path == url.path })
                }) { store.refresh(.folder(url.deletingLastPathComponent()), again: true) }
            }
        }
    }

    func isCurrent(_ url: URL) -> Bool { current?.id == url }

    /// Takes what was read for a file opened from the Finder, wherever its occurrences sit in the queue.
    /// Sounding audio is never restarted, and a file that has left the queue is left alone.
    func refresh(_ track: Track) {
        guard let old = lineup.tracks.first(where: { $0.id == track.id }) else { return }
        var merged = OpenedFiles.enriched(old, title: track.title, artist: track.artist, album: track.album,
                                          lengthMilliseconds: track.lengthMilliseconds, fileSize: track.fileSize)
        merged.genre = track.genre ?? old.genre
        lineup.refresh(merged)
        if isCurrent(track) {
            refreshAlbum()
            // The album, known only now, may have a setting that needs the other player (the
            // engine for an equaliser on). A track made ready in pause and not heard yet (the
            // Classic playlist's Add) is made again, still in pause; one that sounds, or was
            // heard, keeps its player: no cut, and its listening time stays counted.
            let changed = updateHeardEqualiser()
            if changed, !isPlaying, !(isLoading && wantsPlayback), heardSeconds == 0, !countedListen {
                engineChanged()
            }
        }
    }

    // MARK: The queue, changed while it plays

    /// Puts `tracks` right after the one being played, or starts them when nothing plays.
    func playNext(_ list: [LibraryTrack]) { add(list, next: true) }
    /// Puts `tracks` at the end of the queue, or starts them when nothing plays.
    func enqueue(_ list: [LibraryTrack]) { add(list, next: false) }

    private func add(_ list: [LibraryTrack], next: Bool) {
        guard !queue.isEmpty else {
            play(tracks: list, id: "queue", name: "", cover: nil, mixed: true)
            return
        }
        insert(list, at: next ? index + 1 : queue.count, playNext: next, startNow: false, workshop: false)
    }

    /// The workshop can build a queue in silence, or audition a drop without discarding the queue.
    func insert(_ list: [LibraryTrack], at position: Int) {
        insert(list, at: position, playNext: false, startNow: false, workshop: true)
    }

    private func insert(_ list: [LibraryTrack], at position: Int, playNext: Bool, startNow: Bool, workshop: Bool) {
        let added = list.compactMap(\.asTrack)
        guard !added.isEmpty, (0...queue.count).contains(position) else { return }
        if workshop { workshopQueue = true }
        let empty = queue.isEmpty
        let oldCover = cover ?? albumFolder.flatMap { AppModel.current?.thumbnails[$0] }
        if empty {
            lineup = PlayQueue(shuffled: shuffles)
            AppModel.current?.undo.forget(.queue)
        }
        // What the queue is said to be changes with it, and comes back with it.
        undoable(L("Add to the queue"), unless: empty) {
            lineup.insert(added, at: position, playNext: playNext)
            mixed = true
            cover = oldCover
            libraryAlbumID = "queue"
            albumFolder = nil
        }
        if startNow, let offset = added.firstIndex(where: Player.canPlay) {
            start(at: position + offset)
        } else if empty {
            start(at: index, playing: false)
        } else {
            updateSuccessor()
        }
    }

    /// The booth is left for the player: the track the room hears goes on here, from where the deck is.
    /// The decks stop by themselves when the player starts; a deck in pause hands its place over in pause.
    func takeOver(_ track: LibraryTrack, playing: Bool, place: @escaping () -> Double) {
        guard let wanted = track.asTrack, Player.canPlay(wanted) else { return }
        if !queue.contains(where: { $0.url == wanted.url }) {
            insert([track], at: queue.isEmpty ? 0 : index + 1, playNext: true, startNow: false, workshop: true)
        }
        guard let target = queue.firstIndex(where: { $0.url == wanted.url }) else { return }
        start(at: target, playing: playing, resumingAt: place(), resumes: false)
        pendingPlace = place
    }

    func playNow(_ list: [LibraryTrack]) {
        insert(list, at: queue.isEmpty ? 0 : index + 1, playNext: true, startNow: true, workshop: true)
    }

    /// Adds files opened from the Finder at the end of the queue, then starts the first of them.
    /// Nothing already queued is moved, and the booth on air keeps the sound: the files then wait.
    /// `startsPlaying` false: they only join the queue, as the Classic playlist's Add items ask.
    func openFiles(_ tracks: [Track], startsPlaying: Bool = true) {
        guard !tracks.isEmpty else { return }
        let empty = queue.isEmpty
        let first = empty ? 0 : queue.count
        let oldCover = cover ?? albumFolder.flatMap { AppModel.current?.thumbnails[$0] }
        if empty {
            lineup = PlayQueue(shuffled: shuffles)
            workshopQueue = false
            AppModel.current?.undo.forget(.queue)
        }
        undoable(L("Add to the queue"), unless: empty) {
            lineup.insert(tracks, at: first)
            mixed = true
            cover = oldCover
            libraryAlbumID = "queue"
            albumFolder = nil
        }
        finderURLs.formUnion(tracks.map(\.url).filter(\.isFileURL))
        guard startsPlaying, AppModel.current?.booth.onAir != true else {
            // The booth has the sound, or the files were only added: they wait in the queue, and
            // nothing is started for later. Added to an empty queue and out of the booth's way,
            // the first one is made ready, in pause, as a queue built in silence is: its album,
            // cover, length and the album's equaliser setting are known.
            if empty, !startsPlaying, AppModel.current?.booth.onAir != true {
                // The queue chose its first playable track: a sheet of a format that cannot be
                // played may come first.
                start(at: index, playing: false)
            } else {
                updateSuccessor()
            }
            return
        }
        start(at: first)
    }

    func remove(at target: Int, byHand: Bool = false) {
        if queue.indices.contains(target) { remove(IndexSet(integer: target), byHand: byHand) }
    }

    /// `byHand` marks the queue as edited by the user: the column of the queue and the flying
    /// queue pass `true`, everything else leaves the mark alone.
    func remove(_ offsets: IndexSet, byHand: Bool = false) {
        if byHand, !offsets.isEmpty { workshopQueue = true }
        undoable(L("Remove from the queue")) {
            apply(lineup.remove(offsets, playing: isPlaying || (isLoading && wantsPlayback), repeatAll: again == .all))
        }
    }

    func move(from source: Int, to destination: Int, byHand: Bool = false) {
        if queue.indices.contains(source) { move(IndexSet(integer: source), to: destination, byHand: byHand) }
    }

    func move(_ offsets: IndexSet, to position: Int, byHand: Bool = false) {
        if byHand, !offsets.isEmpty { workshopQueue = true }
        undoable(L("Reorder the queue")) {
            lineup.move(offsets, to: position)
            updateSuccessor()
        }
    }

    /// The queue put in the order `positions` gives: the whole queue moved at once, the way sorting
    /// and shuffling move it. Anything that is not a permutation of the places is ignored, and then
    /// nothing is registered as an edit. `byHand` marks the queue as edited by the user, as
    /// `move(_:to:byHand:)` does.
    func arrange(_ positions: [Int], byHand: Bool = false) {
        guard positions.sorted() == Array(queue.indices) else { return }
        if byHand { workshopQueue = true }
        undoable(L("Reorder the queue")) {
            lineup.arrange(positions)
            updateSuccessor()
        }
    }

    func clearRest() {
        let keep = isPlaying || (isLoading && wantsPlayback) || currentTime > 0
        undoable(L("Clear the queue")) {
            apply(lineup.clear(keepCurrent: keep))
        }
    }

    /// The queue and what is said of it: the album it stands for, or a mix of several.
    private struct QueueState {
        let lineup: PlayQueue
        let mixed: Bool
        let libraryAlbumID: String?
        let albumFolder: URL?
        let albumName: String
        let cover: CGImage?
    }

    private var queueState: QueueState {
        QueueState(lineup: lineup, mixed: mixed, libraryAlbumID: libraryAlbumID, albumFolder: albumFolder,
                   albumName: albumName, cover: cover)
    }

    /// Runs a change of the queue and makes it undoable under `name`. `unless` runs it without a
    /// way back: a queue that starts has nothing before it.
    private func undoable(_ name: String, unless skipped: Bool = false, _ body: () -> Void) {
        let before = queueState
        body()
        let after = queueState
        guard !skipped, before.lineup.ids != after.lineup.ids else { return }
        AppModel.current?.undo.did(name, in: .queue,
                                   back: { [weak self] in self?.restoreQueue(before) },
                                   again: { [weak self] in self?.restoreQueue(after) })
    }

    /// Puts the queue back as it was, keeping the sound on when the track being played is still there.
    private func restoreQueue(_ state: QueueState) {
        let change = lineup.restore(state.lineup, playing: isPlaying || (isLoading && wantsPlayback), repeatAll: again == .all)
        mixed = state.mixed
        libraryAlbumID = state.libraryAlbumID
        albumFolder = state.albumFolder
        // One album has one name and one cover; a mix takes those of the track being played.
        if !state.mixed {
            albumName = state.albumName
            cover = state.cover
        }
        apply(change)
        refreshAlbum()
    }

    private func apply(_ change: PlayQueue.PlaybackChange) {
        switch change {
        case .unchanged: updateSuccessor()
        case .play: start(at: index)
        case .prepare: start(at: index, playing: false)
        case .stop: stop()
        }
    }

    /// The album and the cover follow the track when the queue mixes albums.
    /// The cover to show for what plays. At launch the queue is back before the covers of the collection
    /// are read: asked again at each drawing, the cover comes as soon as its folder has one.
    func coverShown(_ thumbnails: [URL: CGImage]) -> CGImage? {
        if let cover { return cover }
        if let folder = albumFolder, let image = thumbnails[folder] { return image }
        guard let current else { return nil }
        return thumbnails[current.url.deletingLastPathComponent()] ?? lookup?(current.url)?.cover
    }

    private func refreshAlbum() {
        guard mixed, let current else { return }
        let found = lookup?(current.url)
        albumName = found?.album ?? current.album
        let folder = current.url.deletingLastPathComponent()
        cover = found?.cover ?? AppModel.current?.thumbnails[folder]
        if cover == nil, current.retro != nil || current.cue != nil, finderURLs.contains(current.url) {
            Task {
                let image = await Task.detached(priority: .utility) {
                    Fixer.folderImage(in: folder, anyPNG: true).flatMap { try? Data(contentsOf: $0) }
                        .flatMap { Thumbnails.make($0, maxSide: 320) }
                }.value
                guard self.current?.id == current.id, let image else { return }
                self.cover = image
            }
        }
    }

    /// Reads the lyrics of the track that now plays, off the main thread; nil clears them.
    private func readLyrics(_ url: URL?) {
        onlineLyrics.start(url == nil ? nil : current, playing: isPlaying) { [weak self] value in
            self?.lyrics = value
        }
    }

    /// What the session file keeps of the player, as it is now. Nil when the queue is empty.
    var sessionSnapshot: Session? {
        guard !queue.isEmpty else { return nil }
        // The sound knows the place better than the tick that follows it; a scrub not yet let go
        // leaves the slider's place alone.
        let place = pendingSeek ?? (isPlaying && !isScrubbing ? currentTime : position)
        return Session(tracks: lineup.tracks, index: index, position: place,
                       albumName: albumName, albumFolder: albumFolder, libraryAlbumID: libraryAlbumID,
                       mixed: mixed, finder: finderURLs)
    }

    /// Finds the queue and the place in it again, paused: nothing starts.
    func resume(_ session: Session) {
        let tracks = session.tracks
        guard !tracks.isEmpty else { return }
        workshopQueue = false
        lineup = PlayQueue(tracks, first: session.index, shuffled: shuffles)
        AppModel.current?.undo.forget(.queue)
        mixed = session.mixed
        albumName = session.albumName
        albumFolder = session.albumFolder.map { URL(fileURLWithPath: $0, isDirectory: true) }
        libraryAlbumID = session.libraryAlbumID
        finderURLs = Set(session.finderPaths.map { URL(fileURLWithPath: $0, isDirectory: false) })
        cover = nil
        let first = lineup.index
        let playable = tracks[first].serverItem != nil || Player.canPlay(tracks[first])
        // Without a playable track the queue is put back all the same, on that track, unprepared.
        start(at: first, playing: false, resumingAt: playable ? session.position : nil, silent: true, resumes: false)
        if !mixed {
            // A mixed queue followed the track above; an album keeps its name and finds its cover
            // from the collection or the folder, as `refreshAlbum()` does.
            let track = tracks[first]
            cover = lookup?(track.url)?.cover ?? AppModel.current?.thumbnails[track.url.deletingLastPathComponent()]
        }
    }

    // MARK: Long tracks

    private func seconds(of track: Track) -> Double {
        max(0, Double(track.playbackMilliseconds) / 1000)
    }

    /// The identity the stores use, asked of the disk once per queue.
    private func fileKey(for track: Track) -> String {
        if track.serverItem != nil { return track.trackKey }
        if let known = fileKeys[track.trackKey] { return known }
        let key = TrackFileKey.key(for: track)
        fileKeys[track.trackKey] = key
        return key
    }

    /// Where a long track was left, moved five seconds back; nil when it should start at its beginning.
    private func resumePlace(for track: Track) -> Double? {
        guard Player.resumeLong else { return nil }
        let duration = seconds(of: track)
        guard ResumeStore.shouldKeep(duration: duration),
              let entry = resumeStore.place(for: fileKey(for: track)) else { return nil }
        return ResumeStore.place(toResume: entry.seconds, duration: duration)
    }

    /// Keeps where the track being played is, when it is long enough; forgets the place near an end.
    /// The track is the one the sound belongs to: a queue may already have moved on.
    func keepResumePlace() {
        guard Player.resumeLong, let audio, let track = playingTrack else { return }
        // A short track keeps nothing: the disk is not even asked which file it is.
        guard ResumeStore.shouldKeep(duration: seconds(of: track)) else { return }
        let start = Double(track.cue?.start ?? 0) / 1000
        let place = max(0, audio.currentTime - start)
        resumeStore.remember(position: place, duration: seconds(of: track), for: fileKey(for: track))
    }

    /// Writes at once what must survive a quit.
    func saveForQuit() {
        keepResumePlace()
        resumeStore.flush()
        loudness.flush()
        albumSound.flush()
        genreSound.flush()
    }

    private func showResumeNotice(_ seconds: Double, key: String) {
        AppModel.current?.toast(L("Resumed at %@", Player.clock(seconds)), kind: .info,
                                actionTitle: L("From the start")) { [weak self] in
            guard let self, self.current?.trackKey == key else { return }
            self.seek(to: 0)
        }
    }

    private func start(at newIndex: Int, playing: Bool = true, resumingAt seconds: Double? = nil,
                       silent: Bool = false, resumes: Bool = true) {
        // The track being left keeps its place in a long file.
        if queue.indices.contains(index), current != nil { keepResumePlace() }
        resumeNotice = nil
        pendingPlace = nil
        // Another track is another passage: the loop does not follow.
        clearLoop()
        silentStart = silent
        wantsPlayback = playing
        isScrubbing = false
        wantedFiles.removeAll()
        dropNeighbours()
        audio?.stop()
        audio = nil
        playingTrack = nil
        timer?.invalidate()
        lineup.select(newIndex)
        successor = lineup.next(repeatAll: again == .all)
        refreshAlbum()
        // The track begins with the setting of its album, when that album has one.
        updateHeardEqualiser()
        request += 1
        let track = queue[newIndex]
        let url = track.url
        if !track.isVideo || movie?.file != url { movie?.dismiss(); movie = nil }
        preparedMIDI = nil
        // A place asked for once: another track being asked for forgets it. Without one, a long
        // track that was left partway starts where it was, unless this start came from the
        // session or from “previous”, which know better.
        let resume = seconds == nil && resumes && Player.resumeLong ? resumePlace(for: track) : nil
        pendingSeek = seconds ?? resume
        if let resume { resumeNotice = (track.trackKey, resume) }
        position = 0
        duration = 0
        isPlaying = false
        // A CUE track has a length of its own, known before its file is read.
        if let cue = track.cue { duration = Double(cue.milliseconds) / 1000 }
        readLyrics(url)
        starting?.cancel()
        starting = nil
        serverAudio = nil
        if track.serverItem != nil, !playing || !Player.canPlay(track) {
            if playing { error = L("Music server unavailable.") }
            isLoading = false
            wantsPlayback = false
            duration = Double(track.playbackMilliseconds) / 1000
            position = pendingSeek ?? 0
            visual.trackEnded()
            return
        }
        if !Player.canPlay(track) {
            if playing { error = L("This track needs an ffmpeg build that can decode its format.") }
            isLoading = false
            resumeNotice = nil
            visual.trackEnded()
            return
        }
        let asked = request
        // Reads begun for the neighbours of another track are stopped: they would take the line from this one. The
        // one already fetching this very track is kept, and waited for.
        wantedFiles = [url]
        for (other, fetch) in fetches where other != url { fetch.cancel(); fetches[other] = nil; fetching.remove(other) }
        // Only this track and the one after it keep a source ready.
        var pipedKeep: Set<URL> = [track.id]
        if let next = successor { pipedKeep.insert(queue[next.index].id) }
        piped.keep(pipedKeep)
        if let item = track.serverItem {
            startServer(item, asked: asked)
            return
        }
        if track.isMIDI || track.isVideo {
            startMedia(track, asked: asked)
            return
        }
        // A format macOS does not read is decoded by ffmpeg as it plays, on its own thread.
        // Without ffmpeg the track is not one the player starts at all (the queue greys it out).
        if Player.needsDecoding(track), Player.canPlay(track) {
            isLoading = true
            starting = Task {
                do {
                    let ready = try await self.piped.source(for: track)
                    guard asked == self.request else {
                        ready.source.close()
                        return
                    }
                    // The tags are those of the track in the queue.
                    let gain = await self.readGain(for: track)
                    guard asked == self.request else {
                        ready.source.close()
                        return
                    }
                    self.isLoading = false
                    self.begin(url, data: nil, piped: ready, gain: gain?.factor)
                } catch {
                    guard asked == self.request else { return }
                    self.isLoading = false
                    self.failedToPlay(error, url: url)
                }
            }
            return
        }
        if let data = loaded[url] {
            isLoading = false
            begin(url, data: data)
            return
        }
        // Too large to be kept in memory: read by URL, without the whole file in the way. A track opened
        // from the Finder has no size yet, so the disk is asked before deciding.
        if Player.fileSize(of: queue[newIndex]) > Player.preloadLimit {
            isLoading = false
            begin(url, data: nil)
            return
        }
        // Not fetched ahead: read it off the main thread, the window stays alive meanwhile.
        isLoading = true
        starting = Task {
            if let going = self.fetches[url] { await going.value }
            guard asked == self.request else { return }
            var data = self.loaded[url]
            if data == nil { data = await Player.read(url) }
            guard asked == self.request else { return }
            if let data { self.loaded[url] = data }
            // The correction is read before the track sounds, off the main thread.
            let gain = await self.readGain(for: track)
            guard asked == self.request else { return }
            self.isLoading = false
            self.begin(url, data: data, gain: gain?.factor)
        }
    }

    func serversChanged() {
        guard queue.contains(where: { $0.serverItem != nil }) else { return }
        objectWillChange.send()
        if let track = current, track.serverItem != nil, !Player.canPlay(track), audio != nil || isLoading {
            let at = pendingSeek ?? currentTime
            start(at: index, playing: false, resumingAt: at)
            error = L("Music server unavailable.")
        } else {
            updateSuccessor()
        }
    }

    private func startServer(_ item: ServerItem, asked: Int) {
        isLoading = true
        starting = Task {
            do {
                guard let server = MusicServers.shared.directory.devices[item.udn] else { throw URLError(.notConnectedToInternet) }
                let object = try await server.resolve(item)
                try Task.checkCancellation()
                let source = try await ServerAudio.open(object, server: server)
                guard request == asked, !Task.isCancelled else { source.close(); return }
                serverAudio = source
                isLoading = false
                begin(item.identity, data: nil, piped: (source, source.duration), gain: 1)
            } catch {
                guard request == asked, !Task.isCancelled else { return }
                mediaFailed(item.identity)
                self.error = L("Music server unavailable.")
            }
        }
    }

    /// Prepare local media away from the player controls.
    private func startMedia(_ track: Track, asked: Int) {
        let url = track.url
        isLoading = true
        if track.isVideo { visual.trackEnded() }
        starting = Task {
            do {
                if track.isMIDI {
                    if let fetching = fetches[url] { await fetching.value }
                    let rendered = try await MIDICache.shared.render(url)
                    guard request == asked, !Task.isCancelled else { return }
                    isLoading = false
                    begin(url, data: nil, audio: rendered, gain: 1)
                } else {
                    guard let ffmpeg = RetroMusic.decoder else { throw PipedError.cannotStart }
                    let selection = movie?.selected
                    let sound = try await Task.detached(priority: .userInitiated) {
                        try await MovieSound(file: url, ffmpeg: ffmpeg, audioID: selection)
                    }.value
                    guard request == asked, !Task.isCancelled else { sound.source.close(); return }
                    if movie == nil { movie = MovieWindow(file: url, ffmpeg: ffmpeg, player: self, info: sound.info) }
                    movie?.use(sound)
                    isLoading = false
                    begin(url, data: nil, piped: (sound.source, sound.info.duration), gain: 1)
                }
            } catch {
                guard request == asked, !Task.isCancelled else { return }
                mediaFailed(url)
            }
        }
    }

    private func mediaFailed(_ url: URL) {
        if !silentStart || wantsPlayback { error = L("Cannot play: %@.", url.lastPathComponent) }
        movie?.dismiss()
        movie = nil
        isLoading = false
        wantsPlayback = false
        duration = Double(current?.lengthMilliseconds ?? 0) / 1000
        visual.trackEnded()
        updateSuccessor()
    }

    func changeMovieAudio(_ window: MovieWindow) {
        guard movie === window, current?.isVideo == true else { return }
        start(at: index, playing: isPlaying, resumingAt: currentTime)
    }

    func closedMovie(_ window: MovieWindow) {
        guard movie === window else { return }
        movie = nil
        keepResumePlace()
        request += 1
        starting?.cancel()
        starting = nil
        clearSleep()
        clearLoop()
        dropNeighbours()
        audio?.stop()
        audio = nil
        playingTrack = nil
        timer?.invalidate()
        timer = nil
        wantsPlayback = false
        isPlaying = false
        isLoading = false
        pendingSeek = nil
        position = 0
        saveSession()
    }

    /// The whole file, read a piece at a time so that a read nobody waits for any more stops there: on a network
    /// share it would otherwise go on taking the line from the track just asked for.
    nonisolated private static func read(_ url: URL) async -> Data? {
        let work = Task.detached(priority: .userInitiated) { () -> Data? in
            let file = open(url.path, O_RDONLY)
            guard file >= 0 else { return nil }
            defer { close(file) }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_size > 0, let bytes = malloc(Int(info.st_size)) else { return nil }
            // One block of the size of the file, filled a piece at a time and handed over as it is.
            let size = Int(info.st_size)
            var filled = 0
            while filled < size {
                if Task.isCancelled { free(bytes); return nil }
                let got = Darwin.read(file, bytes + filled, min(1 << 20, size - filled))
                if got < 0, errno == EINTR { continue }
                // Cut short: part of a track is not the track, and would be played as a shorter one.
                guard got > 0 else { free(bytes); return nil }
                filled += got
            }
            return Data(bytesNoCopy: bytes, count: filled, deallocator: .free)
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    static func hint(_ url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "mp3": return AVFileType.mp3.rawValue
        // A raw .aac is not an M4A: nothing is said, and the decoder recognises it.
        case "m4a", "mp4": return AVFileType.m4a.rawValue
        case "flac": return "org.xiph.flac"
        case "wav", "wave": return AVFileType.wav.rawValue
        case "aif", "aiff": return AVFileType.aiff.rawValue
        case "aifc": return AVFileType.aifc.rawValue
        case "caf": return AVFileType.caf.rawValue
        default: return nil
        }
    }

    /// Screen captures of the player make no sound.
    private var hushed: Bool {
        #if DEBUG
        if let shown = ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"], shown.hasPrefix("play") || shown.hasPrefix("stage") || shown.hasPrefix("large") || shown.hasPrefix("panel") { return true }
        #endif
        return false
    }

    /// What a player sounds at: the volume chosen, corrected by the factor of its track, lowered
    /// by the sleep timer, or silence for a screen capture.
    private func level(_ gain: Float) -> Float {
        (hushed ? 0 : volume * gain) * sleepFactor * boothFactor
    }

    /// The correction to give a track, from what is already read: none when the setting is off.
    private func effectiveGain(for track: Track) -> Float {
        guard Player.evensVolume else { return 1 }
        return gains[track.trackKey]?.factor ?? 1
    }

    /// Reads the correction of a track off the main thread; nil while it is not known yet. A tag
    /// always wins; without one the measure kept by TuneMender is used, else the track is measured.
    private func readGain(for track: Track) async -> Gain? {
        guard Player.evensVolume, track.url.isFileURL, !track.isMIDI, !track.isVideo else { return nil }
        if let known = gains[track.trackKey] { return known }
        let defaults = UserDefaults.standard
        let options = AlbumGain.Options(album: defaults.bool(forKey: "playerAlbumGain") && track.albumKey != nil,
                                        measure: defaults.object(forKey: "playerMeasureUntagged") as? Bool ?? true,
                                        boost: defaults.bool(forKey: "playerGainBoost"))
        if options.album || options.boost {
            scheduleGain(track, options: options)
            return nil
        }
        let generation = gainGeneration
        let url = track.url
        let read = await Task.detached(priority: .utility) { () -> (tag: Double?, key: String) in
            (TrackGain.decibels(of: url), TrackFileKey.key(for: track))
        }.value
        guard generation == gainGeneration else { return nil }
        fileKeys[track.trackKey] = read.key
        if let tag = read.tag {
            let gain = Gain(factor: TrackGain.factor(decibels: tag), measured: false)
            gains[track.trackKey] = gain
            return gain
        }
        guard options.measure else { return nil }
        if let decibels = loudness.decibels(for: read.key) {
            let gain = Gain(factor: TrackGain.measuredFactor(decibels: decibels), measured: true)
            gains[track.trackKey] = gain
            return gain
        }
        measureLater(track, key: read.key)
        return nil
    }

    /// Gives a player the correction of its track once read: the track playing takes it in a ramp
    /// of 0.4 s in its first three seconds; the next one takes it before it starts. A measured
    /// correction that arrives later keeps its place for the next play.
    private func readGainLater(_ track: Track, player: PlayerVoice) {
        Task {
            guard let gain = await self.readGain(for: track), Player.evensVolume else { return }
            // The player may have started meanwhile: it then takes the correction while playing.
            if var ready = self.upcoming, ready.player === player {
                ready.gain = gain.factor
                ready.player.volume = self.level(gain.factor)
                self.upcoming = ready
            } else if self.audio === player {
                if gain.measured, self.currentTime > 3 { return }
                self.audioGain = gain.factor
                player.setVolume(self.level(gain.factor), fadeDuration: 0.4)
            }
        }
    }

    // MARK: Measuring a track without a tag

    private func measureLater(_ track: Track, key: String) {
        let id = track.trackKey
        guard !failedMeasures.contains(id), measuring?.track.trackKey != id,
              !pendingMeasures.contains(where: { $0.track.trackKey == id }) else { return }
        if measuring == nil {
            launchMeasure(track, key: key)
        } else {
            pendingMeasures.append((track, key))
        }
    }

    private func launchMeasure(_ track: Track, key: String) {
        let ffmpeg = AppModel.current?.converter?.ffmpeg
        let task = Task.detached(priority: .background) {
            await LoudnessMeasure.measure(track, ffmpeg: ffmpeg)
        }
        measuring = (track, key, task)
        Task { [weak self] in
            let result = await task.value
            guard let self, !task.isCancelled, self.measuring?.track.trackKey == track.trackKey else { return }
            self.finishMeasure(track, key: key, result: result)
        }
    }

    private func finishMeasure(_ track: Track, key: String, result: LoudnessMeasure.Result?) {
        guard measuring?.track.trackKey == track.trackKey else { return }
        measuring = nil
        if let result, result.decibels.isFinite {
            loudness.set(result.decibels, for: key)
            let gain = Gain(factor: TrackGain.measuredFactor(decibels: result.decibels), measured: true)
            gains[track.trackKey] = gain
            if Player.evensVolume, queue.contains(where: { $0.trackKey == track.trackKey }) {
                apply(gain, to: track)
            }
        } else {
            failedMeasures.insert(track.trackKey)
        }
        startNextMeasure()
    }

    /// A measure that arrives while its track still plays: in the first three seconds it takes the
    /// correction in a ramp; later the track keeps its level and the correction serves next time.
    private func apply(_ gain: Gain, to track: Track) {
        if var ready = upcoming, ready.track.trackKey == track.trackKey {
            ready.gain = gain.factor
            ready.player.volume = level(gain.factor)
            upcoming = ready
        }
        if let audio, current?.trackKey == track.trackKey, !gain.measured || currentTime <= 3 {
            audioGain = gain.factor
            audio.setVolume(level(gain.factor), fadeDuration: 0.4)
        }
    }

    private func startNextMeasure() {
        while measuring == nil, !pendingMeasures.isEmpty {
            let next = pendingMeasures.removeFirst()
            guard queue.contains(where: { $0.trackKey == next.track.trackKey }) else { continue }
            launchMeasure(next.track, key: next.key)
        }
    }

    /// A measure is let go when its track leaves the queue before it can serve.
    private func pruneMeasures() {
        if let measuring, !queue.contains(where: { $0.trackKey == measuring.track.trackKey }) {
            measuring.task.cancel()
            self.measuring = nil
        }
        pendingMeasures.removeAll { item in
            !queue.contains(where: { $0.trackKey == item.track.trackKey })
        }
        startNextMeasure()
    }

    /// `following`: made to follow the track that plays. On the shared engine its card is then set
    /// when it takes over (see `adopt`), never while the track before it is still heard there.
    private func make(_ url: URL, data: Data?, piped ready: (source: SampleSource, duration: Double)? = nil, gain: Float,
                      following: Bool = false) throws -> PlayerVoice {
        let voice: PlayerVoice
        if let ready {
            // A source fed by ffmpeg is always played by the engine: no other player reads a pipe.
            let track = queue.first { $0.url == url }
            let length = ready.duration > 0 ? ready.duration
                : track?.cue.map { Double($0.end) / 1000 } ?? Double(track?.lengthMilliseconds ?? 0) / 1000
            voice = try EngineVoice(source: ready.source, duration: length)
        } else if Player.usesEngine, let byEngine = try? EngineVoice(url: url, data: data) {
            // The engine of TuneMender when it is asked for; a file it cannot take keeps the old player.
            voice = byEngine
        } else {
            voice = try SystemVoice(url: url, data: data)
        }
        voice.volume = level(gain)
        // The player's own output when that card is there; otherwise the one of the system.
        if following { followers.add(voice) }
        if following, voice is EngineVoice, audio is EngineVoice {
            // Same engine as the track that plays: moved only when this one takes over.
        } else if let device = chosenOutput {
            voice.currentDevice = device
        } else if voice is EngineVoice {
            // The shared engine keeps the card it was on: the track goes back to the system's output.
            voice.currentDevice = nil
        }
        voice.onFinish = { [weak self, weak voice] in
            // The end is always told on the main actor: the player's code runs there.
            MainActor.assumeIsolated {
                guard let voice else { return }
                self?.finished(voice)
            }
        }
        return voice
    }

    /// The player that sounds from now on is this one. `audio` is the file it was made from when
    /// that is not the track itself; the analyser reads that rather than the source.
    private func adopt(_ player: PlayerVoice, _ url: URL, data: Data?, audio source: URL? = nil, gain: Float, playing: Bool = true) {
        // The file of the track, never another file it may be played from: its words are there.
        readLyrics(url)
        // A track starts, the same one again, or the next through a handover: a new listen to count.
        heardSeconds = 0
        countedListen = false
        // A track that follows on the shared engine goes now to the card that is right for it (one
        // chosen that came back meanwhile): from this track on, as with any other player.
        if followers.contains(player) {
            followers.remove(player)
            reconcileCard(player)
        }
        audio = player
        playingTrack = current
        // A track that begins is heard with the setting of its album, when that album has one.
        updateHeardEqualiser()
        audioGain = gain
        // A CUE track is shown with its own length, not with the length of the file it comes from.
        duration = current?.cue.map { Double($0.milliseconds) / 1000 } ?? player.duration
        position = 0
        // The place kept from the last launch, once the track is ready: the same move as a scrub.
        if let seconds = pendingSeek {
            pendingSeek = nil
            // Taken over from the booth, the place is read now: the deck went on while the file was opened.
            jump(to: pendingPlace?() ?? seconds, clearsLoop: false)
            pendingPlace = nil
        }
        // The place this track was resumed from is said once the sound is there, with a way back.
        if let notice = resumeNotice, current?.trackKey == notice.key {
            resumeNotice = nil
            showResumeNotice(notice.seconds, key: notice.key)
        }
        silentStart = false
        isPlaying = playing
        if playing { startTimer() }
        updateSuccessor()
        // A piped track is read by the analyser itself, through ffmpeg: no file to give it.
        if current?.isVideo != true {
            visual.trackStarted(url, data: data, reading: OpenedFiles.isPiped(url) ? nil : source, server: serverAudio)
        }
        // One sound at a time: the decks of the booth give way.
        if playing { AppModel.current?.booth.playerStarted() }
    }

    /// Lets go of the track that fades out and of the one set to follow.
    private func dropNeighbours() {
        leaving?.stop(); leaving = nil
        dropUpcoming()
    }

    /// Near the end of a track, brings the next one in: through a fade when one is asked, and
    /// otherwise at the very instant this one ends, without a blank.
    private func handOver() {
        // The end of the track was asked to stop here, or a passage is being looped: nothing comes in.
        guard let audio, isPlaying, !stopsAfterTrack, again != .one, upcoming == nil,
              queue.indices.contains(index), loop.end == nil else { return }
        // The card chosen came back while this track plays on another one: the next track is not set
        // on the engine this one sounds through (it would begin on the wrong card), nor faded in over
        // it. It starts afresh, on the right card, when this one ends.
        if audio is EngineVoice, audio.soundingDevice(in: outputs) != chosenOutput { return }
        // The track is counted in its own time; at another speed it gives the clock less or more.
        let speed = audio is EngineVoice ? max(shaping.speed, 0.5) : 1
        // A CUE track ends before its file may: the next one comes at the end of the passage.
        let end = trackEnd
        let left = (end - audio.currentTime) / speed
        var fade = Player.fade
        guard let next = successor, next.id != lineup.currentID else { return }
        let target = next.index
        let track = queue[target]
        guard !track.isVideo, !queue[index].isVideo, track.serverItem == nil, queue[index].serverItem == nil else { return }
        let url = track.url
        // The next passage of the same file is not loaded again: the file goes on (see `followCue`).
        guard !isNextCueTrack(queue[index], track) else { return }
        // Inside an album the tracks follow each other as on the record, unless asked otherwise.
        if !Player.fadesInAlbum, url.deletingLastPathComponent() == queue[index].url.deletingLastPathComponent() { fade = 0 }
        // A passage of a CUE sheet is played to its end: no fade starts the next file before it.
        if queue[index].cue != nil { fade = 0 }
        if (end - cueStart) / speed < fade * 3 { fade = 0 }
        guard left <= max(fade, 0.8), left > 0.05 else { return }
        // The next track is decoded as it plays when macOS cannot read it itself.
        var ready: (source: PipedSource, duration: Double)?
        let reading: URL
        let data: Data?
        if Player.needsDecoding(track) {
            guard let taken = piped.take(track.id) else {
                // Let go since it was prepared (a stopped handover, a card change): made again.
                prepareNeighbour(track)
                return
            }
            ready = taken
            reading = url
            data = nil
        } else if track.isMIDI {
            guard let preparedMIDI, preparedMIDI.file == url else { return }
            reading = preparedMIDI.audio
            data = nil
        } else {
            guard let held = loaded[url] else { return }
            reading = url
            data = held
        }
        let gain = effectiveGain(for: track)
        // The correction is normally read with the neighbour; a track toggled in later may lack it.
        let uncorrected = Player.evensVolume && gains[track.trackKey] == nil
        // The next track's voice must be the engine's when its album has a setting, even while the
        // one playing still is not; the setting itself is put on when the next track begins.
        Player.equaliserOn = equaliserHeard(for: track).enabled
        let player: PlayerVoice
        do {
            player = try make(reading, data: data, piped: ready, gain: gain, following: true)
        } catch {
            ready?.source.close()
            return
        }
        // The next track begins at its own place in the file, which a CUE sheet may put after 0,
        // or where a long track was left: the queue going on is a start by itself.
        let start = Double(track.cue?.start ?? 0) / 1000
        let resume = resumePlace(for: track)
        if let resume {
            player.currentTime = start + resume
            resumeNotice = (track.trackKey, resume)
        } else if start > 0 {
            player.currentTime = start
        }
        // The card went away while the next track was being made: the player was paused, and this
        // track waits with it.
        guard isPlaying else {
            player.stop()
            resumeNotice = nil
            return
        }
        if fade > 0 {
            player.volume = 0
            guard player.play() else {
                resumeNotice = nil
                return
            }
            // Another track is another passage.
            clearLoop()
            lineup.advance(to: next)
            leaving?.stop()
            leaving = audio
            audio.setVolume(0, fadeDuration: left)
            player.setVolume(level(gain), fadeDuration: min(fade, left))
            refreshAlbum()
            request += 1
            adopt(player, url, data: data, audio: reading, gain: gain)
            if uncorrected { readGainLater(track, player: player) }
        } else {
            player.prepareToPlay()
            // On the engine the end of this track is known to the sample; otherwise to what the clock says.
            let startsAt = (player is EngineVoice ? (audio as? EngineVoice)?.endTime : nil) ?? player.deviceCurrentTime + left
            guard player.play(atTime: startsAt) else {
                resumeNotice = nil
                return
            }
            upcoming = (player, next.id, url, data, reading, gain, track)
            if uncorrected { readGainLater(track, player: player) }
        }
    }

    private func begin(_ url: URL, data: Data?, piped ready: (source: SampleSource, duration: Double)? = nil,
                       audio source: URL? = nil, gain read: Float? = nil) {
        let track = current
        // A read made while the setting was on may come back after it was turned off. A measure
        // that arrived while the file was being read is found here, before the first sound.
        let gain = Player.evensVolume ? (read ?? track.flatMap { gains[$0.trackKey]?.factor } ?? 1) : 1
        do {
            let player = try make(source ?? url, data: data, piped: ready, gain: gain)
            // A place to come back to is taken before the first sound: the start of the track is
            // not heard for an instant on the way there. A CUE track begins partway into its file.
            let start = Double(current?.cue?.start ?? 0) / 1000
            let end = current?.cue.map { Double($0.end) / 1000 } ?? player.duration
            let resumed = pendingSeek
            pendingSeek = nil
            let target = min(max(start + (resumed ?? 0), start), max(end - 0.2, start))
            if resumed != nil || target > 0 || track?.serverItem != nil || ready?.source is MovieAudioReader {
                player.currentTime = target
            }
            guard wantsPlayback ? player.play() : player.prepareToPlay() else { throw CocoaError(.fileReadCorruptFile) }
            adopt(player, url, data: data, audio: source, gain: gain, playing: wantsPlayback)
            if resumed != nil { position = max(0, player.currentTime - start) }
            // Nothing was read yet: the track starts at full volume and settles once its tags are read.
            if Player.evensVolume, let track, gains[track.trackKey] == nil { readGainLater(track, player: player) }
        } catch {
            // The source was not taken by a voice: its ffmpeg does not stay behind.
            ready?.source.close()
            if track?.isMIDI == true || track?.isVideo == true || track?.serverItem != nil { mediaFailed(url); return }
            // Preparing a queue may encounter an unplugged drive. Keep the queue available for editing.
            if wantsPlayback && !workshopQueue { stop() }
            else {
                wantsPlayback = false
                duration = Double(current?.lengthMilliseconds ?? 0) / 1000
                visual.trackEnded()
                updateSuccessor()
            }
            // A file of the resumed queue that cannot be prepared is left as it is, without a word.
            if !silentStart || wantsPlayback { self.error = L("Cannot play: %@.", url.lastPathComponent) }
        }
    }

    /// A source that could not be made: the usual error of the player, with what went wrong.
    private func failedToPlay(_ error: Error, url: URL) {
        if wantsPlayback && !workshopQueue { stop() }
        else {
            wantsPlayback = false
            duration = Double(current?.lengthMilliseconds ?? 0) / 1000
            visual.trackEnded()
            updateSuccessor()
        }
        let text = error.localizedDescription
        if !silentStart || wantsPlayback {
            self.error = text.isEmpty ? L("Cannot play: %@.", url.lastPathComponent) : text
        }
    }

    /// Reconcile an already scheduled audio player by occurrence, even if its queue index moved.
    private func updateSuccessor() {
        successor = lineup.next(repeatAll: again == .all)
        // The track after this one must not be prepared to come in when the music ends here.
        if stopsAfterTrack { dropUpcoming() }
        if again == .one || upcoming?.id != successor?.id { dropUpcoming() }
        preloadNeighbours()
        if !stopsAfterTrack { handOver() }
    }

    func decoderSettingsChanged() {
        upcoming?.player.stop()
        upcoming = nil
        piped.clear()
        updateSuccessor()
    }

    /// Fetches the next and the previous playable tracks, and lets go of the others.
    private func preloadNeighbours() {
        guard queue.indices.contains(index) else { return }
        let next = successor?.index
        let previous = lineup.order.previous(before: index) { Player.canPlay(queue[$0]) }
        let wanted = [next, previous].compactMap { $0 }.map { queue[$0] }
        let keep = Set(wanted.map(\.url) + [queue[index].url])
        let keepKeys = Set(wanted.map(\.trackKey) + [queue[index].trackKey])
        wantedFiles = keep
        loaded = loaded.filter { keep.contains($0.key) }
        gains = gains.filter { keepKeys.contains($0.key) }
        for (url, fetch) in fetches where !keep.contains(url) { fetch.cancel(); fetches[url] = nil; fetching.remove(url) }
        // Sources: only the current track's and the next's, never the previous one's.
        var pipedKeep: Set<URL> = [queue[index].id]
        if let next { pipedKeep.insert(queue[next].id) }
        piped.keep(pipedKeep)
        for track in wanted where track.serverItem == nil && !track.isVideo && !track.isMIDI && !Player.needsDecoding(track) && loaded[track.url] == nil && !fetching.contains(track.url) && Player.fileSize(of: track) <= Player.preloadLimit {
            let url = track.url
            fetching.insert(url)
            fetches[url] = Task {
                let data = await Player.read(url)
                // Stopped and maybe asked again since: that other read is the one that counts.
                guard !Task.isCancelled else { return }
                // The correction is read with the data, before this neighbour can start.
                if data != nil { _ = await self.readGain(for: track) }
                guard !Task.isCancelled else { return }
                self.fetching.remove(url); self.fetches[url] = nil
                // A read started on a previous track can still be the data needed for this handover.
                if let data, self.wantedFiles.contains(url) { self.loaded[url] = data; self.handOver() }
            }
        }
        // The next track in a format macOS cannot read is prepared ahead, like the others are read ahead.
        if let next {
            let track = queue[next]
            if track.isVideo || track.serverItem != nil { return }
            if track.isMIDI {
                let url = track.url
                guard !fetching.contains(url), preparedMIDI?.file != url else { return }
                fetching.insert(url)
                fetches[url] = Task {
                    let rendered = try? await MIDICache.shared.render(url)
                    guard !Task.isCancelled else { return }
                    fetching.remove(url)
                    fetches[url] = nil
                    if let rendered, successor.map({ queue[$0.index].url == url }) == true {
                        preparedMIDI = (url, rendered)
                        handOver()
                    }
                }
            } else if Player.needsDecoding(track), Player.canPlay(track) {
                prepareNeighbour(track)
            } else if !fetching.contains(track.url), Player.evensVolume, gains[track.trackKey] == nil {
                // A large file is not read ahead: its correction is still found before it starts.
                Task { _ = await self.readGain(for: track) }
            }
        }
    }

    /// Makes the piped source of the track to come ready, then asks the handover to look again.
    private func prepareNeighbour(_ track: Track) {
        let url = track.url
        guard !piped.isReady(track.id) else { return }
        Task {
            try? await self.piped.prepare(track)
            guard self.wantedFiles.contains(url), self.piped.isReady(track.id) else { return }
            // The tags are those of the original track.
            _ = await self.readGain(for: track)
            guard self.wantedFiles.contains(url) else { return }
            self.handOver()
        }
    }

    // MARK: Sleep, the end of the track, and the loop

    /// Starts the sleep timer, or takes it away. The end of the track is the very flag that
    /// “Stop after this track” raises: one mechanism, two ways to ask for it.
    func setSleep(_ choice: SleepChoice?, action: SleepTimer.Action = .fade) {
        guard let choice else {
            let wasFading = sleep != nil
            sleep = nil
            if stopsAfterTrack { stopsAfterTrack = false }
            if wasFading { restoreSleepVolume() }
            return
        }
        switch choice {
        case .endOfTrack:
            stopsAfterTrack = true
            sleep = SleepTimer(choice: .endOfTrack)
        case .minutes, .endOfQueue:
            // One timer at a time: the end of this track gives way to the clock.
            if stopsAfterTrack { stopsAfterTrack = false }
            sleep = SleepTimer(choice: choice, action: action)
        }
        applySleepVolume()
    }

    /// The volume of the sleep timer at this instant, on what sounds and on what follows.
    private func applySleepVolume() {
        sleepFactor = sleep.map { Float($0.fade(at: Date())) } ?? 1
        audio?.volume = level(audioGain)
        if var ready = upcoming {
            ready.player.volume = level(ready.gain)
            upcoming = ready
        }
    }

    /// The volume comes back as it was before the sleep timer lowered it.
    private func restoreSleepVolume() {
        sleepFactor = 1
        audio?.volume = level(audioGain)
        if var ready = upcoming {
            ready.player.volume = level(ready.gain)
            upcoming = ready
        }
    }

    /// A pause or a stop by hand ends the sleep timer, as it ends “stop after this track”.
    private func clearSleep() {
        guard sleep != nil || stopsAfterTrack else { return }
        let wasFading = sleep != nil
        sleep = nil
        if stopsAfterTrack { stopsAfterTrack = false }
        if wasFading { restoreSleepVolume() }
    }

    /// The clock of the sleep timer: the last 20 seconds lower the volume, the deadline pauses.
    private func tickSleep() {
        guard let sleep = sleep, case .minutes = sleep.choice else { return }
        let now = Date()
        let factor = Float(sleep.fade(at: now))
        if factor != sleepFactor {
            sleepFactor = factor
            audio?.volume = level(audioGain)
            if var ready = upcoming {
                ready.player.volume = level(ready.gain)
                upcoming = ready
            }
        }
        guard (sleep.remaining(at: now) ?? 0) <= 0 else { return }
        pauseForSleep(rewind: sleep.action == .stop)
    }

    /// The deadline: the music pauses where it is, and the volume is given back.
    private func pauseForSleep(rewind: Bool) {
        dropNeighbours()
        sleep = nil
        if let audio {
            audio.pause()
            position = currentTime
        }
        isPlaying = false
        timer?.invalidate()
        timer = nil
        if rewind { seek(to: 0) }
        keepResumePlace()
        sleepFactor = 1
        audio?.volume = level(audioGain)
        saveSession()
    }

    /// A, then B, then nothing: the passage to play again. A B less than a second after A is refused.
    func markLoop() {
        let place = currentTime
        if loop.start == nil {
            loop = (place, nil)
        } else if loop.end == nil {
            guard place - (loop.start ?? 0) >= 1 else { return }
            loop = (loop.start, place)
            // The next track must not be prepared to come in at the end of this one.
            dropUpcoming()
        } else {
            loop = (nil, nil)
        }
    }

    /// The help of the loop button, which says what a press will do.
    var loopHelp: String {
        if loop.end != nil { return L("Stop looping") }
        if loop.start != nil { return L("Mark the end of the passage") }
        return L("Loop a passage: mark its start")
    }

    private func clearLoop() {
        loop = (nil, nil)
    }

    /// Back to A when the reading reaches B, in the clock of the track.
    private func keepLoop() {
        guard let start = loop.start, let end = loop.end else { return }
        guard currentTime >= end else { return }
        jump(to: start, clearsLoop: false)
    }

    func toggle() {
        if isLoading {
            wantsPlayback.toggle()
            if !wantsPlayback { clearSleep() }
            return
        }
        guard let audio else {
            if let current, Player.canPlay(current) {
                start(at: index, resumingAt: current.serverItem != nil ? pendingSeek : nil)
            } else if current?.serverItem != nil { error = L("Music server unavailable.") }
            return
        }
        dropNeighbours()
        if audio.isPlaying {
            audio.pause()
            position = currentTime
        } else {
            audio.play()
        }
        isPlaying = audio.isPlaying
        // Nothing moves in pause: no tick. The place is kept on the spot. A pause by hand ends
        // the sleep timer, and the volume comes back.
        if isPlaying { AppModel.current?.booth.playerStarted(); startTimer() }
        else {
            timer?.invalidate()
            timer = nil
            keepResumePlace()
            clearSleep()
            saveSession()
        }
    }

    /// Jumps to a track of the list being played.
    func jump(to target: Int) {
        guard queue.indices.contains(target), Player.canPlay(queue[target]) else { return }
        start(at: target)
    }

    func next() {
        guard let next = successor else {
            if workshopQueue, let first = lineup.order.order.first(where: { Player.canPlay(queue[$0]) }) {
                start(at: first, playing: false)
            } else { stop() }
            return
        }
        lineup.advance(to: next)
        start(at: next.index)
    }

    /// Back to the start of the track, or to the previous one in its first three seconds.
    func previous() {
        guard let audio else { return }
        if currentTime > 3 { seek(to: 0); return }
        guard let target = lineup.order.previous(before: index, playable: { Player.canPlay(queue[$0]) }) else { seek(to: 0); return }
        // Going back to the previous track is asked to play it from its beginning.
        start(at: target, resumes: false)
    }

    func seek(to seconds: Double) {
        jump(to: seconds, clearsLoop: true)
    }

    /// A jump in the track. One by hand outside A–B ends the loop; the one that goes back to A
    /// from B does not.
    private func jump(to seconds: Double, clearsLoop: Bool) {
        upcoming?.player.stop(); upcoming = nil
        // A CUE track is a passage of its file: its own bounds are the ones that count.
        let length = cueEnd.map { $0 - cueStart } ?? duration
        let target = min(max(seconds, 0), max(length - 0.2, 0))
        if clearsLoop, let start = loop.start, let end = loop.end, target < start || target > end {
            clearLoop()
        }
        visual.external.discontinuity()
        audio?.currentTime = cueStart + target
        position = audio.map { max(0, $0.currentTime - cueStart) } ?? 0
    }

    /// Stops only when one of the files queued is about to be rewritten or deleted: the rest plays on.
    /// A file touched that only waits in the queue is taken out of it, and the music goes on.
    func stop(ifQueued touched: (URL) -> Bool) {
        guard queue.contains(where: { touched($0.url) }) else { return }
        if !queue.indices.contains(index) || touched(queue[index].url) { stop(); return }
        for target in queue.indices.reversed() where touched(queue[target].url) { remove(at: target) }
    }

    /// Whether `url` is inside one of `folders`.
    static func inside(_ folders: [URL]) -> (URL) -> Bool {
        let roots = folders.map { $0.standardizedFileURL.path + "/" }
        return { url in let path = url.standardizedFileURL.path; return roots.contains { path.hasPrefix($0) } }
    }

    /// Stops and lets go of the file, so that it can be rewritten, deleted or the card ejected.
    /// The booth takes the sound: the player falls silent where it is, and keeps its queue for when it is come back to.
    func giveWay() {
        if isLoading { wantsPlayback = false; clearSleep(); return }
        guard let audio, audio.isPlaying else { return }
        dropNeighbours()
        audio.pause()
        position = currentTime
        isPlaying = false
        timer?.invalidate(); timer = nil
        keepResumePlace()
        clearSleep()
        saveSession()
    }

    func stop() {
        // The track being left keeps its place before the queue goes.
        keepResumePlace()
        measuring?.task.cancel()
        measuring = nil
        pendingMeasures.removeAll()
        failedMeasures.removeAll()
        resumeNotice = nil
        clearSleep()
        clearLoop()
        movie?.dismiss()
        movie = nil
        preparedMIDI = nil
        // The scenes read the same file: it is let go first.
        visual.trackEnded()
        readLyrics(nil)
        isScrubbing = false
        timer?.invalidate()
        timer = nil
        dropNeighbours()
        audio?.stop()
        audio = nil
        playingTrack = nil
        request += 1
        pendingSeek = nil
        silentStart = false
        isLoading = false
        loaded = [:]
        resetGainReads()
        fileKeys = [:]
        starting?.cancel(); starting = nil
        fetches.values.forEach { $0.cancel() }; fetches = [:]; fetching = []
        wantedFiles.removeAll()
        // The piped sources go with the queue.
        piped.clear()
        finderURLs.removeAll()
        lineup = PlayQueue(shuffled: shuffles)
        AppModel.current?.undo.forget(.queue)
        workshopQueue = false
        successor = nil
        mixed = false
        albumFolder = nil
        libraryAlbumID = nil
        cover = nil
        isPlaying = false
        position = 0
        duration = 0
        // Nothing plays: the equaliser comes back to the general setting.
        updateHeardEqualiser()
    }

    private func startTimer() {
        timer?.invalidate()
        sessionTicks = 0
        resumeTicks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let audio = self.audio else { return }
                // Counted from what is played, not from the position: moving in the track counts nothing.
                self.countListenTick()
                guard !self.isScrubbing else { return }
                // A CUE track ends before its file: the next passage takes over without a blank.
                self.followCue()
                self.position = self.currentTime
                self.keepLoop()
                self.tickSleep()
                self.handOver()
                self.sessionTicks += 1
                if self.sessionTicks >= 40 {
                    self.sessionTicks = 0
                    // Every ten seconds the place is kept: a crash loses no more than that.
                    self.saveSession()
                }
                self.resumeTicks += 1
                if self.resumeTicks >= 120 {
                    self.resumeTicks = 0
                    // Every thirty seconds a long track keeps where it was.
                    self.keepResumePlace()
                }
            }
        }
    }

    /// A quarter of a second of listening at each tick of the timer. Once the track has been heard
    /// long enough it enters the history, once: no more for this passage.
    private func countListenTick() {
        guard isPlaying, !countedListen, let track = current else { return }
        // A tick is a quarter of a second of the clock, which is more or less of the track at
        // another speed.
        heardSeconds += 0.25 * (audio is EngineVoice ? max(shaping.speed, 0.5) : 1)
        guard Listening.counts(heard: heardSeconds, of: duration) else { return }
        countedListen = true
        AppModel.current?.playlists.played(track)
    }

    /// Where the track is, from 0 to 1, read from the sound at this very instant; while the slider
    /// is dragged or the music paused, where the slider says.
    func liveFraction(dragging: Bool) -> Double {
        guard duration > 0 else { return 0 }
        let seconds = dragging || isScrubbing || !isPlaying ? position : currentTime
        return min(max(seconds / duration, 0), 1)
    }

    /// True while the user drags the slider: the timer then leaves the position alone.
    var isScrubbing = false

    /// The track being played is a passage of a file: when that passage ends, the next passage of
    /// the same file takes over without loading anything, or the next track comes in as usual.
    private func followCue() {
        guard let audio, let track = current, let cue = track.cue else { return }
        let end = Double(cue.end) / 1000
        guard audio.currentTime >= end - 0.02 else { return }
        // A track of another file was set to start at this very instant: it takes over.
        if upcoming != nil, takeUpcoming(stoppingOld: true) { return }
        if isPlaying, !stopsAfterTrack, again != .one, loop.end == nil,
           let next = successor, isNextCueTrack(track, queue[next.index]) {
            advanceCue(to: next)
            return
        }
        // The file itself ends here: the ordinary end of the file takes over.
        guard audio.duration - end > 0.05 else { return }
        if loop.end != nil { return }
        if stopsAfterTrack {
            dropNeighbours()
            stopsAfterTrack = false
            clearSleep()
            if let next = successor {
                lineup.advance(to: next)
                start(at: next.index, playing: false)
            } else {
                stop()
            }
        } else if again == .one {
            start(at: index, resumes: false)
        } else if let next = successor {
            lineup.advance(to: next)
            start(at: next.index)
        } else {
            stop()
        }
    }

    /// The next passage of the same file: the sound goes on, only the track shown changes.
    private func advanceCue(to next: PlayQueue.Next) {
        guard queue.indices.contains(next.index) else { return }
        lineup.advance(to: next)
        readLyrics(current?.url)
        // Another track is another passage.
        clearLoop()
        heardSeconds = 0
        countedListen = false
        let track = queue[next.index]
        playingTrack = track
        duration = track.cue.map { Double($0.milliseconds) / 1000 } ?? duration
        position = 0
        // A long passage that was left partway starts again there, as the queue goes on.
        if let resume = resumePlace(for: track), resume > 0, let audio {
            audio.currentTime = Double(track.cue?.start ?? 0) / 1000 + resume
            position = resume
            showResumeNotice(resume, key: track.trackKey)
        }
        // The next passage may carry a correction of its own, kept or still to be measured.
        if Player.evensVolume {
            if gains[track.trackKey] == nil, let audio { readGainLater(track, player: audio) }
            else if let gain = gains[track.trackKey]?.factor, gain != audioGain, let audio {
                audioGain = gain
                audio.setVolume(level(gain), fadeDuration: 0.4)
            }
        }
        refreshAlbum()
        // Another passage is another track: its album may bring its own setting.
        updateHeardEqualiser()
        // And the card chosen, if it came back while the passage before played.
        if let audio { reconcileCard(audio); noteSoundingOutput() }
        // The next track after this passage, and the one to prepare for its end.
        updateSuccessor()
    }

    /// The player set to start at the end of this track takes over. True when it did.
    @discardableResult
    private func takeUpcoming(stoppingOld: Bool) -> Bool {
        guard let ready = upcoming else { return false }
        upcoming = nil
        if again != .one, let next = successor, next.id == ready.id {
            lineup.advance(to: next)
            // Another track is another passage.
            clearLoop()
            if stoppingOld {
                audio?.stop()
                audio = nil
            }
            refreshAlbum()
            request += 1
            adopt(ready.player, ready.url, data: ready.data, audio: ready.audio, gain: ready.gain)
            return true
        }
        ready.player.stop()
        resumeNotice = nil
        return false
    }

    /// The track reached its end by itself: the next one comes in, or it starts again.
    private func finished(_ voice: PlayerVoice) {
        if voice === leaving { leaving = nil; return }
        guard voice === audio else { return }
        if serverAudio?.failed == true {
            let place = position
            start(at: index, playing: false, resumingAt: place)
            error = L("Music server unavailable.")
            return
        }
        // The music was asked to stop here: the next track is made ready, paused at its start.
        if stopsAfterTrack {
            dropNeighbours()
            stopsAfterTrack = false
            clearSleep()
            if let next = successor {
                lineup.advance(to: next)
                start(at: next.index, playing: false)
            } else {
                stop()
            }
            return
        }
        // The next track was set to start at this very instant: it is already sounding.
        if takeUpcoming(stoppingOld: false) { return }
        // One track again and again: only a press on « next » leaves it.
        if again == .one { start(at: index, resumes: false) } else { next() }
    }

    static func trackClock(_ milliseconds: Int, retro: RetroTrack?) -> String {
        (retro?.isEstimated == true ? "~" : "") + clock(Double(milliseconds) / 1000)
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

/// The list being played, opened from the player bar: a click jumps to a track.
struct QueueList: View {
    @EnvironmentObject var player: Player
    @Binding var shown: Bool
    /// The size asked for, where the list can be resized; its own otherwise.
    var size: CGSize?
    /// In a window: the list takes all of it.
    var fills = false
    /// Room kept at the right of the title for the buttons laid over it.
    var reserved: CGFloat = 0
    @State private var hovered: Int?
    /// The row being dragged to another place, and the one it is over.
    @State private var carried: Int?
    @State private var over: Int?

    /// The queue kept as a playlist: its tracks of the collection, in the order of the queue.
    private func keep() {
        AppModel.current?.playlists.saveQueue(player.queue)
        shown = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text(player.albumName.isEmpty ? L("Now playing") : player.albumName).font(.headline).lineLimit(1)
                Spacer()
                Text(L("%1$@ of %2$@", "\(player.index + 1)", "\(player.queue.count)")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.trailing, 4)
                RoundIconButton(icon: "text.badge.plus", help: L("Save the queue as a playlist")) { keep() }
                RoundIconButton(icon: "text.badge.xmark", help: L("Forget what comes after this track")) { player.clearRest() }
                    .disabled(player.queue.count < 2)
            }
            .padding(.leading, 14).padding(.trailing, 14 + reserved).padding(.vertical, 10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(player.queue.enumerated()), id: \.offset) { offset, track in
                            let current = offset == player.index
                            let playable = Player.canPlay(track)
                            HStack(spacing: 10) {
                                Group {
                                    if current { Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill").foregroundStyle(Color.brand) }
                                    else if hovered == offset, playable { Image(systemName: "play.fill") }
                                    else { Text("\(offset + 1)").monospacedDigit().foregroundStyle(.secondary) }
                                }
                                .font(.caption).frame(width: 26, alignment: .center)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title)
                                        .fontWeight(current ? .semibold : .regular).foregroundStyle(current ? Color.brand : Color.primary).lineLimit(1)
                                    if !track.artist.isEmpty { Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                Spacer(minLength: 8)
                                if hovered == offset {
                                    Button { player.remove(at: offset) } label: { Image(systemName: "xmark").font(.caption2.weight(.bold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                                        .buttonStyle(.plain).foregroundStyle(.secondary).help(L("Remove from the queue"))
                                }
                                Text(playable ? Player.trackClock(track.playbackMilliseconds, retro: track.retro) : track.url.pathExtension.uppercased()).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(current ? Color.brand.opacity(0.14) : hovered == offset ? Color.primary.opacity(0.07) : .clear,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                            .opacity(playable ? 1 : 0.45)
                            .onHover { hovered = $0 ? offset : (hovered == offset ? nil : hovered) }
                            .onTapGesture { if playable { player.jump(to: offset) } }
                            // Dragged to another place of the queue: a line shows where it would land.
                            .overlay(alignment: .top) { if over == offset, carried != offset { Capsule().fill(Color.brand).frame(height: 3).offset(y: -2) } }
                            .onDrag { carried = offset; return NSItemProvider(object: "queue:\(offset)" as NSString) }
                            .onDrop(of: [.text], isTargeted: Binding(get: { over == offset }, set: { over = $0 ? offset : (over == offset ? nil : over) })) { _ in
                                guard let carried else { return false }
                                player.move(from: carried, to: offset)
                                self.carried = nil
                                return true
                            }
                            .id(offset)
                        }
                    }
                    .padding(6)
                }
                .onAppear { proxy.scrollTo(player.index, anchor: .center) }
                .onChange(of: player.index) { _, index in withAnimation { proxy.scrollTo(index, anchor: .center) } }
            }
        }
        .frame(width: fills ? nil : size?.width ?? 380, height: fills ? nil : size?.height ?? min(CGFloat(player.queue.count) * 44 + 60, 460))
        .frame(maxWidth: fills ? .infinity : nil, maxHeight: fills ? .infinity : nil)
    }
}

/// The position and the length of the track being played. Published apart from the player.
@MainActor
final class Playhead: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0
}

/// Elapsed time and length, under the slider.
struct PlayerClocks: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var playhead: Playhead

    var body: some View {
        HStack {
            // Never on two lines, however little room the bar leaves them.
            Text(Player.clock(playhead.position)).lineLimit(1).fixedSize()
            Spacer(minLength: 2)
            Text((player.current?.retro?.isEstimated == true ? "~" : "") + Player.clock(playhead.duration)).help(player.current?.retro?.durationHelp ?? "").lineLimit(1).fixedSize()
        }
        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
    }
}

/// The line of the track being played: a thin bar that thickens under the pointer, dragged to move in the track.
struct Scrubber: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var playhead: Playhead
    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let fraction = playhead.duration > 0 ? min(max(playhead.position / playhead.duration, 0), 1) : 0
            let lively = hovered || dragging
            // Drawn at the pace of the screen from the sound itself: the bar glides.
            TimelineView(.animation(paused: !player.isPlaying || dragging)) { _ in
                let live = dragging || !player.isPlaying ? fraction : player.liveFraction(dragging: dragging)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.14))
                    Capsule().fill(Color.brand.gradient).frame(width: width * live)
                }
                .frame(height: lively ? 7 : 4)
                .overlay(alignment: .leading) {
                    Circle().fill(.white).frame(width: 13, height: 13).shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                        .offset(x: width * live - 6.5).opacity(lively ? 1 : 0)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    dragging = true
                    player.isScrubbing = true
                    player.position = min(max(value.location.x / width, 0), 1) * player.duration
                }
                .onEnded { _ in
                    player.seek(to: player.position)
                    player.isScrubbing = false
                    dragging = false
                })
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: lively)
        }
        .frame(height: 16)
    }
}

/// The single button of the visualisations: a small floating window where the scene plays, and a
/// menu in words. It replaces the three buttons of the large player, the stage and the panels.
struct SceneButton: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var booth: Booth
    @EnvironmentObject private var visual: Visual
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            ZStack {
                // The small window is drawn 56×40, with its shadow three points off.
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.25))
                    .frame(width: 56, height: 40)
                    .offset(x: 3, y: 3)
                VStack(spacing: 0) {
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle().fill(Color.black.opacity(0.6)).frame(width: 2, height: 2)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 8)
                    .background(Color.white.opacity(0.85))
                    SceneThumb(width: 50, height: 30)
                        .frame(maxWidth: .infinity)
                }
                .frame(width: 56, height: 40, alignment: .top)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.8), lineWidth: 1)
                }
            }
            .frame(width: 68, height: 52)
            .background(visual.panels.isEmpty && !visual.expanded ? Color.clear : Color.brand.opacity(0.18),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .help(L("Visualization") + " · " + visual.currentTitle)
        .accessibilityLabel(L("Visualization"))
        .accessibilityValue(visual.currentTitle)
        .popover(isPresented: $shown, arrowEdge: .bottom) { Group {
            SceneMenu(model: model, visual: visual, player: player, booth: booth, shown: $shown)
        }.focusEffectDisabled() }
    }
}

/// The button of the detached player: the drawn icon alone, in a larger square.
struct DetachButton: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var visual: Visual

    var body: some View {
        Button { visual.playerDetached = true } label: {
            DetachIcon()
                .frame(width: 50, height: 40)
                .frame(width: 62, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .help(L("Detach the player"))
        .accessibilityLabel(L("Detach the player"))
    }
}

/// The icon of “detach”: a small full window that has left the outline of a large one, in white alone.
struct DetachIcon: View {
    var body: some View {
        Canvas { context, _ in
            // The window, as an outline.
            context.stroke(Path(roundedRect: CGRect(x: 4, y: 4, width: 34, height: 26), cornerRadius: 4, style: .continuous),
                           with: .color(.white.opacity(0.8)), lineWidth: 2.8)
            // The small one that has left it, full, with a gap cut around it so that it stands off the outline.
            let small = Path(roundedRect: CGRect(x: 22, y: 19, width: 24, height: 17), cornerRadius: 3, style: .continuous)
            context.blendMode = .destinationOut
            context.fill(small, with: .color(.black))
            context.stroke(small, with: .color(.black), lineWidth: 5.6)
            context.blendMode = .normal
            context.fill(small, with: .color(.white.opacity(0.8)))
        }
        .frame(width: 50, height: 40)
        .accessibilityHidden(true)
    }
}

/// The volume of the player: the loudspeaker cuts the sound, the slider sets it.
struct PlayerVolume: View {
    @EnvironmentObject var player: Player
    /// The room kept for the slider; zero shows the loudspeaker alone.
    var sliderWidth: CGFloat = 72
    /// The side of the square around the loudspeaker; 36 everywhere but in the flying player.
    var buttonSide: CGFloat = 36

    var body: some View {
        HStack(spacing: 0) {
            let icon = player.volume == 0 ? "speaker.slash.fill" : (player.volume < 0.34 ? "speaker.wave.1.fill" : (player.volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))
            PlayerButton(icon: icon, size: 13, side: buttonSide, tint: player.volume == 0 ? .secondary : .primary, help: player.volume == 0 ? L("Unmute") : L("Mute")) { player.toggleMute() }
            if sliderWidth > 0 {
                Slider(value: $player.volume, in: 0...1).controlSize(.mini).frame(width: sliderWidth)
                    .help(L("Volume of the player"))
            }
        }
        .padding(.trailing, 6)
    }
}

/// The button of the sleep timer, with what is left of it beside it where there is room.
struct SleepButton: View {
    @EnvironmentObject private var player: Player
    var side: CGFloat = 36
    var showsLabel = true
    @State private var shown = false

    var body: some View {
        HStack(spacing: 4) {
            PlayerButton(icon: "moon.zzz", side: side,
                         tint: player.sleep != nil || player.stopsAfterTrack ? .brand : .primary,
                         help: L("Sleep timer")) { shown = true }
                .popover(isPresented: $shown, arrowEdge: .top) {
                    SleepMenu(shown: $shown)
                        .environmentObject(player)
                        .focusEffectDisabled()
                }
                #if DEBUG
                // For screen captures while developing: TUNEMENDER_SHOW=sleep.menu opens the popover.
                .onAppear {
                    if ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"]?.contains("sleep.menu") == true {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { shown = true }
                    }
                }
                #endif
            if showsLabel {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let label = player.sleep?.label(at: context.date) {
                        Text(label).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize()
                    }
                }
            }
        }
    }
}

/// What the moon of the player opens: one question, "stop the music in", a slider for the answer,
/// the end of this track beside it, and what is left once a timer runs.
struct SleepMenu: View {
    @EnvironmentObject private var player: Player
    @Binding var shown: Bool
    /// The duration last started, offered again the next time.
    @AppStorage("sleepMinutes") private var kept = 30
    /// Where the listener has put the slider since the popover opened; nil while untouched.
    @State private var picked: Int?

    private func choose(_ choice: SleepChoice?) {
        player.setSleep(choice)
        shown = false
    }

    /// "45 min", "1 h", "1 h 30".
    static func text(minutes: Int) -> String {
        if minutes < 60 { return L("%@ min", "\(minutes)") }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
    }

    var body: some View {
        // Once a second: what is left, and the hour the music stops at. Nothing else moves.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(at: context.date)
        }
        .padding(16)
        .frame(width: 300)
    }

    @ViewBuilder private func content(at now: Date) -> some View {
        let left = player.sleep?.remaining(at: now)
        // A timer runs and the slider was not touched: the popover reads what is left.
        let counting = picked == nil ? left : nil
        let minutes = picked ?? min(max(kept, SleepSlider.step), SleepSlider.most)
        let end = counting.map { now.addingTimeInterval($0) } ?? now.addingTimeInterval(Double(minutes) * 60)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(counting == nil ? L("Stop the music in") : L("The music stops in"))
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(counting.map { Self.left($0) } ?? Self.text(minutes: minutes))
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(counting == nil ? Color.primary : Color.brand)
                    Spacer(minLength: 0)
                    Text(L("Until %@", end.formatted(date: .omitted, time: .shortened)))
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            SleepSlider(minutes: counting.map { $0 / 60 } ?? Double(minutes)) { picked = $0 }
            if counting == nil {
                Button {
                    kept = minutes
                    choose(.minutes(minutes))
                } label: {
                    Text(left == nil ? L("Start the timer") : L("Change the timer")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.pill(.primary))
            }
            Divider()
            VStack(spacing: 6) {
                SleepRow(title: L("At the end of this track"), icon: "forward.end", selected: player.stopsAfterTrack) {
                    choose(.endOfTrack)
                }
                if player.sleep != nil || player.stopsAfterTrack {
                    SleepRow(title: L("Cancel the timer"), icon: "xmark", selected: false) { choose(nil) }
                }
            }
        }
    }

    /// What is left of a running timer: "1 h 12", "29 min", "45 s", counted as the button counts it.
    private static func left(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded(.down))
        return whole >= 60 ? text(minutes: whole / 60) : "\(whole) s"
    }
}

/// One wide row of the sleep popover, in teal when it is what runs.
private struct SleepRow: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: 18)
                Text(title).font(.body.weight(selected ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 34)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.brand : Color.primary.opacity(hovered ? 0.15 : 0.08),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovered = $0 }
    }
}

/// The duration of the sleep timer, by hand: five minutes at a time, up to two hours. Dragging
/// only chooses; the timer starts with the button under it.
private struct SleepSlider: View {
    static let step = 5
    static let most = 120
    /// The room kept at each end, so that the handle and the words of the scale stay inside.
    private static let inset: CGFloat = 14
    private static let marks = [30, 60, 90, 120]

    /// Where the handle is: the duration chosen, or what is left of the timer that runs.
    let minutes: Double
    let change: (Int) -> Void
    @State private var dragging = false
    @State private var hovered = false

    private static func snapped(_ x: CGFloat, width: CGFloat) -> Int {
        let span = max(width - 2 * inset, 1)
        let raw = Double((x - inset) / span) * Double(most)
        let stepped = Int((raw / Double(step)).rounded()) * step
        return min(max(stepped, step), most)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let span = max(width - 2 * Self.inset, 1)
            let x = Self.inset + span * CGFloat(min(max(minutes, 0), Double(Self.most)) / Double(Self.most))
            let side: CGFloat = dragging ? 22 : 18
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.primary.opacity(hovered || dragging ? 0.16 : 0.11))
                    .frame(width: span, height: 6)
                    .position(x: width / 2, y: 14)
                Capsule().fill(Color.brand)
                    .frame(width: max(x - Self.inset, 0), height: 6)
                    .position(x: (Self.inset + x) / 2, y: 14)
                ForEach(Self.marks, id: \.self) { mark in
                    let at = Self.inset + span * CGFloat(mark) / CGFloat(Self.most)
                    Rectangle().fill(Color.primary.opacity(0.28))
                        .frame(width: 1, height: 5)
                        .position(x: at, y: 27)
                    Text(SleepMenu.text(minutes: mark))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .lineLimit(1).fixedSize()
                        .position(x: min(at, width - 12), y: 40)
                }
                Circle().fill(Color.brand)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.95), lineWidth: 2))
                    .frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .position(x: x, y: 14)
            }
            .frame(width: width, height: 48, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        change(Self.snapped(drag.location.x, width: width))
                    }
                    .onEnded { _ in dragging = false }
            )
        }
        .frame(height: 48)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Stop the music in"))
        .accessibilityValue(SleepMenu.text(minutes: Int(minutes.rounded())))
        .accessibilityAdjustableAction { direction in
            let now = Int((minutes / Double(Self.step)).rounded()) * Self.step
            switch direction {
            case .increment: change(min(now + Self.step, Self.most))
            case .decrement: change(max(now - Self.step, Self.step))
            @unknown default: break
            }
        }
    }
}

/// The button of the A–B loop: the mark of the start, the mark of the end, then the loop is off.
struct LoopButton: View {
    @EnvironmentObject private var player: Player
    var side: CGFloat = 36

    var body: some View {
        PlayerButton(icon: "arrow.left.and.right", side: side,
                     tint: player.loop.start == nil ? .primary : .brand,
                     help: player.loopHelp) { player.markLoop() }
    }
}

/// "FLAC · 1 697 kb/s · 96 kHz": the format, the bitrate and the sample rate of a track, followed
/// by its speed when it does not play as recorded.
enum TrackFacts {
    /// `short` leaves the bit rate out where the sampling rate is known: what fits on a label over the cover.
    static func text(_ track: Track, rate: Int, speed: Double = 1, short: Bool = false) -> String {
        if let retro = track.retro {
            let facts = retro.facts(extension: track.url.pathExtension)
            return speed == 1 ? facts : facts + " · " + ShapingText.speed(speed)
        }
        var parts = [track.url.pathExtension.uppercased()]
        if track.bitrate > 0, !(short && rate > 0) { parts.append("\(track.bitrate.formatted(.number)) kb/s") }
        if rate > 0 {
            parts.append("\((Double(rate) / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz")
        }
        if speed != 1 { parts.append(ShapingText.speed(speed)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// How the panel and the line of the track write the values of the sound shaping.
enum ShapingText {
    /// "1.25×", "1.5×", "2×": never a long fraction.
    static func speed(_ value: Double) -> String {
        let text = value.formatted(.number.precision(.fractionLength(0...2)))
        return text + "×"
    }

    /// "+2", "−0.5", "0": the pitch in semitones, with a true minus sign.
    static func pitch(_ value: Double) -> String {
        guard value != 0 else { return "0" }
        var text = String(format: "%+.1f", value)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text.replacingOccurrences(of: "-", with: "−")
    }
}

/// Shows the equaliser in a popover: lit while it shapes the sound.
struct EqualiserButton: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var visual: Visual
    @State private var shown = false
    var side: CGFloat = 36
    var showsLabel = false

    var body: some View {
        Group {
            if showsLabel {
                Button(L("Equaliser")) { shown = true }
            } else {
                PlayerButton(icon: "slider.vertical.3", side: side, tint: player.heardEqualiser.enabled || !player.shaping.isNeutral ? .brand : .primary, help: L("Equaliser")) {
                    shown = true
                }
            }
        }
        .disabled(model.blocksPlayback)
        .onChange(of: model.blocksPlayback) { _, blocked in
            if blocked { shown = false }
        }
        .popover(isPresented: $shown, arrowEdge: .top) {
            // The selector of the panel is its title.
            EqualiserPanel(player: player, graphHeight: 170)
                .padding(14)
            .frame(width: 470)
            .environmentObject(visual)
            .buttonStyle(.pill)
            // No ring around the button that has the keyboard, here as in the window.
            .focusEffectDisabled()
        }
        #if DEBUG
        // For screen captures while developing: TUNEMENDER_SHOW=equaliser opens the popover, and
        // TUNEMENDER_SHOW=large+equaliser opens it over the large player.
        .onAppear { if ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"]?.contains("equaliser") == true { shown = true } }
        #endif
    }
}

struct PlayerButton: View {
    let icon: String
    var size: CGFloat = 15
    /// The square around the icon; 36 everywhere but in the flying player, which asks for 34.
    var side: CGFloat = 36
    var tint: Color = .primary
    let help: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .semibold)).foregroundStyle(tint.opacity(enabled ? 1 : 0.3))
                .frame(width: side, height: side)
                .background(Color.primary.opacity(hovered && enabled ? 0.12 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Previous, play or pause, next: in the bar of the player and in the large player. The compact
/// variant fits the flying player: smaller squares and a smaller play button.
struct Transport: View {
    /// The ⌘P of the play button: not in the flying player, nor while the booth is on air out of sight.
    private var shortcut: Bool { !compact && !(booth.onAir && !booth.shown) }
    private var playHint: String {
        if shortcut { return player.isPlaying ? L("Pause (⌘P)") : L("Play (⌘P)") }
        return player.isPlaying ? L("Pause") : L("Play")
    }
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual
    @EnvironmentObject private var booth: Booth
    var compact = false

    private var side: CGFloat { compact ? 34 : 36 }
    private var playSide: CGFloat { compact ? 40 : 46 }

    var body: some View {
        HStack(spacing: compact ? 2 : 4) {
            // The flying player reads: previous, play, next, then the two modes.
            if compact {
                previousButton
                playButton
                nextButton
                shuffleButton
                repeatButton
            } else {
                shuffleButton
                previousButton
                playButton
                nextButton
                repeatButton
            }
        }
    }

    private var shuffleButton: some View {
        PlayerButton(icon: "shuffle", size: compact ? 11 : 13, side: side,
                     tint: player.shuffles ? .brand : .secondary,
                     help: player.shuffles ? L("Shuffle: on") : L("Shuffle: off")) { player.shuffles.toggle() }
    }

    private var previousButton: some View {
        let hint = compact ? "" : (visual.expanded ? " (↑)" : " (⌘←)")
        return PlayerButton(icon: "backward.fill", size: compact ? 12 : 15, side: side,
                            help: L("Previous track") + hint) { player.previous() }
    }

    private var playButton: some View {
        Button { player.toggle() } label: {
            ZStack {
                Circle().fill(Color.brand.gradient).shadow(color: Color.brand.opacity(0.5), radius: 8, y: 2)
                if player.isLoading { ProgressView().controlSize(.small).tint(.white) }
                else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: compact ? 17 : 19, weight: .bold)).foregroundStyle(.white)
                        .offset(x: player.isPlaying ? 0 : 1.5)
                }
            }
            .frame(width: playSide, height: playSide)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // The compact transport lives in its own window: no second ⌘P beside the large player's.
        // Nor while the booth is on air out of sight: starting the player would cut the mix, whatever has the focus.
        .modifier(PlayShortcut(enabled: shortcut))
        .help(playHint)
        .accessibilityLabel(playHint)
        .padding(.horizontal, compact ? 0 : 4)
    }

    private var nextButton: some View {
        let hint = compact ? "" : (visual.expanded ? " (↓)" : " (⌘→)")
        return PlayerButton(icon: "forward.fill", size: compact ? 12 : 15, side: side,
                            help: L("Next track") + hint) { player.next() }
            .disabled(!player.hasNext)
    }

    private var repeatButton: some View {
        PlayerButton(icon: player.again == .one ? "repeat.1" : "repeat", size: compact ? 11 : 13, side: side,
                     tint: player.again == .off ? .secondary : .brand,
                     help: player.again == .off ? L("Repeat: off") : player.again == .all ? L("Repeat: the whole queue") : L("Repeat: this track")) {
            player.again = player.again == .off ? .all : player.again == .all ? .one : .off
        }
    }
}

/// The ⌘P of the play button, left out in the flying player where no shortcut is wanted.
private struct PlayShortcut: ViewModifier {
    let enabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.keyboardShortcut("p") } else { content }
    }
}

/// The player, across the bottom of the window: cover, track, controls and the line of the track.
struct PlayerBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual
    /// Tracks are being dragged over the bar, to be added to the queue.
    @State private var dropTargeted = false

    var body: some View {
        if let track = player.current {
            let cover = player.coverShown(model.thumbnails)
            HStack(spacing: 14) {
                // First click: the grid, on the album being played. Second click: its page, on the track.
                Button {
                    if let folder = player.albumFolder { model.showPlaying(folder) }
                    else { model.library.showPlaying(track.url) }
                } label: {
                    CoverThumbnail(image: cover, side: 140)
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy)
                .help(L("Show the album in the grid; a second click opens its page"))
                .accessibilityLabel(L("Show the album in the grid; a second click opens its page"))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 8) {
                                Text(track.title.isEmpty ? track.url.lastPathComponent : track.title)
                                    .font(.title3.weight(.semibold)).lineLimit(1)
                                // Beside the title of the track being played.
                                FavoriteButton(track: track, side: 28)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text([track.artist, player.albumName].filter { !$0.isEmpty }.joined(separator: " — "))
                                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                // What the file is made of, as the players of old showed it.
                                Text(TrackFacts.text(track, rate: player.playingRate, speed: player.shaping.speed))
                                    .font(.caption).monospacedDigit().foregroundStyle(.tertiary).lineLimit(1)
                                    .fixedSize().layoutPriority(1)
                            }
                        }
                        Spacer(minLength: 8)
                        HStack(spacing: 0) {
                            // The slider when it fits, the loudspeaker alone otherwise.
                            ViewThatFits(in: .horizontal) {
                                PlayerVolume()
                                PlayerVolume(sliderWidth: 0)
                            }
                            SleepButton()
                            LoopButton()
                            LyricsButton()
                            EqualiserButton()
                            SceneButton()
                            DetachButton()
                            PlayerButton(icon: "xmark", size: 12, tint: .secondary, help: L("Stop playback")) { player.stop() }
                        }
                    }
                    HStack(spacing: 8) {
                        BarClock(side: .elapsed)
                        // The shape of the track once it is read; the plain bar until then.
                        OutlineScrubber(outline: visual.outline ?? Visual.flat, height: 40)
                            .help(L("← and →: 5 seconds back or forward"))
                        BarClock(side: .duration)
                    }
                    Transport()
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
                .padding(.trailing, 16)
            }
            .padding(.leading, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 164)
            .background {
                // The colours of the cover, washed out, behind the controls.
                Rectangle().fill(.regularMaterial)
                    .overlay {
                        if let cover {
                            Image(decorative: cover, scale: 1).resizable().aspectRatio(contentMode: .fill)
                                .blur(radius: 50).opacity(0.3).allowsHitTesting(false)
                        }
                    }
                    .clipped()
            }
            .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
            .overlay { Rectangle().strokeBorder(Color.brand, lineWidth: dropTargeted ? 2 : 0) }
            .onDrop(of: [.text], isTargeted: $dropTargeted) { providers in
                BrowserDrag.read(providers) { texts in
                    // Checked again when the drop is delivered: a job may have started meanwhile.
                    guard model.progress?.keepsPlaying == true || !model.isBusy else { return }
                    model.draggingAlbums = []
                    let tracks = model.library.carried(texts)
                    guard !tracks.isEmpty else { return }
                    model.player.insert(tracks, at: model.player.queue.count)
                    model.toast(L("Added to the queue"), counted(tracks.count, "track", "tracks"))
                }
                return true
            }
            .shadow(color: .black.opacity(0.3), radius: 14, y: -4)
        }
    }
}

/// One of the two times of the bar, drawn by the view that observes the playhead: a tick of the
/// player redraws this text alone, not the whole bar.
private struct BarClock: View {
    enum Side { case elapsed, duration }
    @EnvironmentObject private var player: Player
    let side: Side
    @EnvironmentObject private var playhead: Playhead

    var body: some View {
        Text((side == .duration && player.current?.retro?.isEstimated == true ? "~" : "") + Player.clock(side == .elapsed ? playhead.position : playhead.duration))
            .help(side == .duration ? player.current?.retro?.durationHelp ?? "" : "")
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .lineLimit(1).fixedSize()
    }
}
