import Foundation

/// A queue position belongs to an occurrence, even when two occurrences point to the same file.
public struct PlayQueue {
    public private(set) var tracks: [Track]
    public private(set) var ids: [UUID]
    public private(set) var index: Int
    public private(set) var order: PlayOrder
    private var drawnRound: PlayOrder?
    public var currentID: UUID? { ids.indices.contains(index) ? ids[index] : nil }

    public init(_ tracks: [Track] = [], first: Int = 0, shuffled: Bool = false) {
        self.tracks = tracks
        ids = tracks.map { _ in UUID() }
        index = tracks.indices.contains(first) ? first : 0
        order = PlayOrder(count: tracks.count, shuffled: shuffled, first: index)
    }

    /// Set by the application: ffmpeg is there to decode Ogg Vorbis and Opus for the player.
    public static var decodesOgg = false

    public static func canDecode(_ file: URL) -> Bool {
        let ext = file.pathExtension.lowercased()
        if RetroMusic.extensions.contains(ext) { return RetroMusic.canDecode(ext, ffmpeg: RetroMusic.decoder) }
        return decodesOgg
    }

    private static let serversLock = NSLock()
    private static var online = Set<String>()
    public static func serversChanged(_ servers: Set<String>) {
        serversLock.withLock { online = servers }
    }

    public static func canPlay(_ track: Track) -> Bool {
        if let item = track.serverItem { return serversLock.withLock { online.contains(item.udn) } }
        return !OpenedFiles.isPiped(track.url) || canDecode(track.url)
    }

    public mutating func setShuffle(_ enabled: Bool) {
        drawnRound = nil
        if enabled {
            var random = SystemRandomNumberGenerator()
            order.shuffle(first: currentID == nil ? nil : index, using: &random)
        } else { order.straighten() }
    }

    public mutating func select(_ position: Int) {
        if tracks.indices.contains(position), position != index { index = position; drawnRound = nil }
    }

    /// Keep the draw at the repeat boundary: preloading, scheduling and adoption use the same successor.
    public struct Next {
        public let id: UUID
        public let index: Int
        fileprivate let order: PlayOrder
    }

    public mutating func next(repeatAll: Bool) -> Next? {
        var ahead = order
        let playable = tracks
        if let i = ahead.next(after: index, again: .off, playable: { Self.canPlay(playable[$0]) }) {
            return Next(id: ids[i], index: i, order: ahead)
        }
        guard repeatAll else { return nil }
        if let drawnRound, let i = drawnRound.order.first(where: { Self.canPlay(playable[$0]) }) {
            return Next(id: ids[i], index: i, order: drawnRound)
        }
        guard let i = ahead.next(after: index, again: .all, playable: { Self.canPlay(playable[$0]) }) else { return nil }
        drawnRound = ahead
        return Next(id: ids[i], index: i, order: ahead)
    }

    public mutating func advance(to next: Next) {
        index = next.index
        order = next.order
        drawnRound = nil
    }

    public mutating func insert(_ added: [Track], at position: Int, playNext: Bool = false) {
        guard !added.isEmpty, (0...tracks.count).contains(position) else { return }
        if tracks.isEmpty {
            self = PlayQueue(added, first: added.firstIndex(where: Self.canPlay) ?? 0, shuffled: order.shuffled)
            return
        }
        order.inserted(at: position, count: added.count, after: playNext ? index : nil)
        drawnRound?.inserted(at: position, count: added.count)
        tracks.insert(contentsOf: added, at: position)
        ids.insert(contentsOf: added.map { _ in UUID() }, at: position)
        if position <= index { index += added.count }
    }

    /// Replaces what every occurrence of the same file says, keeping their places and identities.
    public mutating func refresh(_ track: Track) {
        for index in tracks.indices where tracks[index].id == track.id { tracks[index] = track }
    }

    /// New positions are expressed in the old queue so that one permutation updates both orders.
    private mutating func keep(_ positions: [Int], current: Int) {
        order.reindex(keeping: positions)
        drawnRound?.reindex(keeping: positions)
        tracks = positions.map { tracks[$0] }
        ids = positions.map { ids[$0] }
        index = positions.firstIndex(of: current) ?? 0
    }

    public mutating func move(_ offsets: IndexSet, to position: Int) {
        guard let last = offsets.last, last < tracks.count, (0...tracks.count).contains(position) else { return }
        var rest = tracks.indices.filter { !offsets.contains($0) }
        rest.insert(contentsOf: offsets, at: position - offsets.count(in: 0..<position))
        keep(rest, current: index)
    }

    /// The queue arranged at once: `positions[k]` is the index of the track that goes to place k.
    /// It is ignored unless it is a permutation of `0..<tracks.count`; the current occurrence stays
    /// current and the shuffle order stays consistent, as in `move(_:to:)`.
    public mutating func arrange(_ positions: [Int]) {
        guard positions.count == tracks.count, Set(positions) == Set(tracks.indices) else { return }
        keep(positions, current: index)
    }

    public enum PlaybackChange { case unchanged, play, prepare, stop }

    public mutating func remove(_ offsets: IndexSet, playing: Bool, repeatAll: Bool = false) -> PlaybackChange {
        guard let last = offsets.last, tracks.indices.contains(last) else { return .unchanged }
        let rest = tracks.indices.filter { !offsets.contains($0) }
        guard !rest.isEmpty else { self = PlayQueue(shuffled: order.shuffled); return .stop }
        guard offsets.contains(index) else { keep(rest, current: index); return .unchanged }
        let played = order.order
        let place = played.firstIndex(of: index)!
        let tracks = self.tracks
        let available: (Int) -> Bool = { !offsets.contains($0) && Self.canPlay(tracks[$0]) }
        var following = played[(place + 1)...].first(where: available)
        if following == nil, repeatAll {
            if let drawnRound { order = drawnRound; following = order.order.first(where: available) }
            else { following = order.next(after: index, again: .all, playable: available) }
        }
        drawnRound = nil
        keep(rest, current: following ?? played.first(where: available) ?? rest[0])
        return playing && following != nil ? .play : .prepare
    }

    public mutating func clear(keepCurrent: Bool) -> PlaybackChange {
        var offsets = IndexSet(tracks.indices)
        if keepCurrent { offsets.remove(index) }
        return remove(offsets, playing: keepCurrent)
    }

    /// Puts the queue back as it was in `target` (tracks, identities, play order), without cutting what
    /// plays when the occurrence being played is still there.
    public mutating func restore(_ target: PlayQueue, playing: Bool, repeatAll: Bool = false) -> PlaybackChange {
        // 1. What was playing, and what followed it in the order being played.
        let wasEmpty = tracks.isEmpty
        let playingID = currentID
        var followingIDs: [UUID] = []
        if playingID != nil, let place = order.order.firstIndex(of: index) {
            followingIDs = order.order.dropFirst(place + 1).compactMap { ids.indices.contains($0) ? ids[$0] : nil }
        }
        // 2. The queue of before, the shuffle of now.
        let shuffling = order.shuffled
        self = target
        drawnRound = nil
        if order.shuffled != shuffling { setShuffle(shuffling) }
        // 3. Nothing to put back.
        guard !tracks.isEmpty else { return wasEmpty ? .unchanged : .stop }
        // 4. The occurrence being played is still there: the sound goes on where it is.
        if let playingID, let position = ids.firstIndex(of: playingID) {
            index = position
            return .unchanged
        }
        // 5. Else the first occurrence that followed it and is still there and playable.
        for id in followingIDs {
            guard let position = ids.firstIndex(of: id), Self.canPlay(tracks[position]) else { continue }
            index = position
            return playing ? .play : .prepare
        }
        // 6 and 7. Nothing starts by itself: the queue keeps the index it had, prepared.
        return .prepare
    }
}
