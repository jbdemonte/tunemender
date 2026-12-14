import AppKit
import Combine
import MediaPlayer
import TuneMenderCore

/// The media keys of the keyboard, the buttons of a headset and the Control Centre: they command
/// the player under the same guards as the keys of the window, and they are shown what it plays.
@MainActor
final class NowPlaying {
    private let player: Player
    private let booth: Booth
    private var subscriptions = Set<AnyCancellable>()
    /// What the remote command centre gave back, kept for as long as the application runs.
    private var targets: [Any] = []
    /// Where the elapsed time was last written, and when: a jump says the track was moved in.
    private var written: (time: Double, at: Date)?
    private var refreshScheduled = false

    init(player: Player, booth: Booth) {
        self.player = player
        self.booth = booth
        installCommands()
        watchPlayer()
    }

    // MARK: The media keys

    /// The commands of the keyboard, the headsets and the Control Centre. Installed once: the
    /// system calls them on the main thread, and the work is done there.
    private func installCommands() {
        let center = MPRemoteCommandCenter.shared()
        targets.append(center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.play() ?? .commandFailed }
        })
        targets.append(center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() ?? .commandFailed }
        })
        targets.append(center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.toggle() ?? .commandFailed }
        })
        targets.append(center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.next() ?? .commandFailed }
        })
        targets.append(center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.previous() ?? .commandFailed }
        })
        targets.append(center.changePlaybackPositionCommand.addTarget { [weak self] event in
            MainActor.assumeIsolated { self?.move(to: event) ?? .commandFailed }
        })
        // The other commands (skip, seek, notation…) stay as the system leaves them: disabled.
        enable(false)
    }

    /// Without a track the keys are left to whatever else plays on this Mac: TuneMender open and
    /// silent must not take them from another player.
    private func enable(_ enabled: Bool) {
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                        center.nextTrackCommand, center.previousTrackCommand, center.changePlaybackPositionCommand] {
            command.isEnabled = enabled
        }
    }

    /// The system asks for the picture on a thread of its own: made here, outside the main actor.
    nonisolated private static func artwork(_ cover: CGImage) -> MPMediaItemArtwork {
        let size = CGSize(width: CGFloat(cover.width), height: CGFloat(cover.height))
        return MPMediaItemArtwork(boundsSize: size) { _ in NSImage(cgImage: cover, size: size) }
    }

    /// A job that rewrites files stops the transport too; nil when a command may go on.
    private func refusal() -> MPRemoteCommandHandlerStatus? {
        guard let model = AppModel.current else { return .commandFailed }
        if model.isBusy, model.progress?.keepsPlaying != true { return .commandFailed }
        guard player.current != nil else { return .noActionableNowPlayingItem }
        return nil
    }

    /// The same guards as the keys, and the booth left alone: starting the player would cut the mix.
    private func transportRefusal() -> MPRemoteCommandHandlerStatus? {
        if let refusal = refusal() { return refusal }
        return booth.onAir ? .commandFailed : nil
    }

    private func play() -> MPRemoteCommandHandlerStatus {
        if let refusal = transportRefusal() { return refusal }
        if !player.isPlaying { player.toggle() }
        return .success
    }

    private func pause() -> MPRemoteCommandHandlerStatus {
        if let refusal = transportRefusal() { return refusal }
        if player.isPlaying { player.toggle() }
        return .success
    }

    private func toggle() -> MPRemoteCommandHandlerStatus {
        if let refusal = transportRefusal() { return refusal }
        player.toggle()
        return .success
    }

    private func next() -> MPRemoteCommandHandlerStatus {
        if let refusal = transportRefusal() { return refusal }
        guard player.hasNext else { return .commandFailed }
        player.next()
        return .success
    }

    private func previous() -> MPRemoteCommandHandlerStatus {
        if let refusal = transportRefusal() { return refusal }
        player.previous()
        return .success
    }

    /// The position asked for by the Control Centre: moving in the player makes no sound, so the
    /// booth on air does not refuse it.
    private func move(to event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        if let refusal = refusal() { return refusal }
        guard let moved = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
        player.seek(to: moved.positionTime)
        refresh()
        return .success
    }

    // MARK: What the Control Centre shows

    /// The display follows the player's own publications: the track being played, a play or a pause,
    /// the cover, the tags that arrive. No timer: the system moves the elapsed time with the rate.
    private func watchPlayer() {
        player.$lineup
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &subscriptions)
        player.$isPlaying
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &subscriptions)
        player.$cover
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &subscriptions)
        player.$albumName
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &subscriptions)
        // A speed changed says a new rate to the system, and moves the elapsed time at that rate.
        player.$shaping
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &subscriptions)
        // The tick of the player moves the position by a quarter of a second; a jump of a second or
        // more is somebody moving in the track, which the system must be told of.
        player.playhead.$position
            .sink { [weak self] position in self?.positionMoved(to: position) }
            .store(in: &subscriptions)
    }

    private func positionMoved(to position: Double) {
        let expected: Double
        if let written {
            expected = written.time + (player.isPlaying ? Date().timeIntervalSince(written.at) * player.shaping.speed : 0)
        } else {
            expected = position
        }
        if abs(position - expected) >= 1 { scheduleRefresh() }
    }

    /// Gathered into the next turn of the main queue: a track change publishes several values at
    /// once, and only the last of them is worth writing.
    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refresh()
        }
    }

    /// What the Control Centre shows of the player, read at this instant and left to the system to
    /// move the elapsed time from here with the playback rate.
    private func refresh() {
        let center = MPNowPlayingInfoCenter.default()
        guard let track = player.current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            written = nil
            enable(false)
            return
        }
        enable(true)
        var info: [String: Any] = [:]
        let title = track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
        if !title.isEmpty { info[MPMediaItemPropertyTitle] = title }
        if !track.artist.isEmpty { info[MPMediaItemPropertyArtist] = track.artist }
        let album = player.albumName.isEmpty ? track.album : player.albumName
        if !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
        if player.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = player.duration }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.position
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.isPlaying ? player.shaping.speed : 0.0
        info[MPNowPlayingInfoPropertyMediaType] = NSNumber(value: (track.isVideo ? MPNowPlayingInfoMediaType.video : .audio).rawValue)
        if let cover = player.cover { info[MPMediaItemPropertyArtwork] = NowPlaying.artwork(cover) }
        center.nowPlayingInfo = info
        center.playbackState = player.isPlaying ? .playing : .paused
        written = (time: player.position, at: Date())
    }
}
