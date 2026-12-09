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

    public static func canPlay(_ track: Track) -> Bool { track.playOnly || track.kind != .ogg || decodesOgg }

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
        for index in tracks.indices where tracks[index].url == track.url { tracks[index] = track }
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
}
