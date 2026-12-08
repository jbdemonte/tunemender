import Foundation

/// One deck of the booth as the director of transitions sees it at one instant.
public struct MixDeckView: Equatable, Sendable {
    /// Changes every time a track is put on the deck.
    public var load = 0
    /// The file on the deck, nil when it is empty. What a hand took over is remembered by path.
    public var path: String?
    /// Let into the room: without it the deck goes to the headphones alone, whatever its fader.
    public var room = true
    /// Its first seconds are in the engine: it can sound.
    public var loaded = false
    /// The file is still being read from the disk.
    public var loading = false
    /// Seconds of the file read so far.
    public var buffered = 0.0
    public var position = 0.0
    public var duration = 0.0
    public var playing = false
    /// It came to its end by itself since the last look.
    public var ended = false
    /// The speed set on the deck: 1 is the speed of the file.
    public var tempo = 1.0
    public var grid: BeatGrid?
    public var cue = 0.0
    public var looping = false
    public var reverse = false
    public var fader: Float = 1
    /// Where it is in its own list, the length of that list, and the beat grid of the track after it when known.
    public var index: Int?
    public var count = 0
    public var nextGrid: BeatGrid?
    /// The file of the track after it in its list.
    public var nextPath: String?
    /// Its list carries on by itself at the end of a track.
    public var continues = true

    public init() {}

    public var hasTrack: Bool { path != nil }
    /// The place in its list of the track after the one it holds.
    public var following: Int? {
        let next = index.map { $0 + 1 } ?? 0
        return next < count ? next : nil
    }
    /// Seconds, as they are heard, before it reaches its end.
    public var left: Double { (duration - position) / max(0.2, tempo) }
    /// The next track of its list is put on it: nothing of it is read yet.
    mutating func takeNext(path: String?, grid: BeatGrid?) {
        guard let next = following else { return }
        index = next; self.path = path; self.grid = grid; nextPath = nil; nextGrid = nil
        load += 1; loaded = false; loading = path != nil; buffered = 0
        position = 0; duration = 0; cue = 0; playing = false; ended = false; tempo = 1; looping = false
    }

    /// Nothing left to bring in from it: empty, or left at the end of its track.
    public var spent: Bool { !hasTrack || loaded && position >= duration - 0.1 && !loading && !playing }
    /// Read far enough to come in from `start` without falling into what is not read yet.
    public func ready(from start: Double) -> Bool { hasTrack && loaded && (!loading || buffered >= start + 4) }
}

/// The two decks and the mixer between them, read together.
public struct MixView: Equatable, Sendable {
    public var decks = [MixDeckView(), MixDeckView()]
    public var crossfader: Float = 0.5
    /// The crossfader cuts instead of blending.
    public var sharp = false
    /// How many beats a transition lasts.
    public var beats = 16.0
    /// Seconds on a clock that only goes forward.
    public var now = 0.0

    public init() {}

    /// How much of a deck the room is let to hear, from its fader and the crossfader.
    /// `room`: as if its way to the room were that, whatever it is.
    public func through(_ deck: Int, fader: Float? = nil, crossfader: Float? = nil, room: Bool? = nil) -> Float {
        guard room ?? decks[deck].room else { return 0 }
        let x = min(max(crossfader ?? self.crossfader, 0), 1)
        let side: Float = sharp ? min(1, (deck == 0 ? 1 - x : x) * 12) : (deck == 0 ? cos(x * .pi / 2) : sin(x * .pi / 2))
        return (fader ?? decks[deck].fader) * side
    }

    /// Heard, however quietly: only what is shut does not count.
    public func inRoom(_ deck: Int) -> Bool { decks[deck].playing && through(deck) > 0.004 }

    /// The deck the room listens to, when there is one.
    public var outgoing: Int? {
        let playing = (0..<2).filter { decks[$0].playing }
        if playing.count == 1 { return playing[0] }
        guard playing.count == 2 else { return nil }
        // What the room hears of each: a deck kept for the headphones is not the one that leaves.
        return through(1) > through(0) ? 1 : 0
    }
}

/// What the booth is told to do, in the order it is to be done.
public enum MixOrder: Equatable, Sendable {
    case seek(Int, Double)
    /// `keepsHeldCue`: a cue button held and let go afterwards must not stop it.
    case play(Int, atSpeed: Bool, keepsHeldCue: Bool)
    case pause(Int)
    case crossfader(Float)
    case fader(Int, Float)
    /// Lets a deck into the room, or keeps it for the headphones.
    case room(Int, Bool)
    /// Brings the deck to this speed, widening the range of its tempo slider when it has to.
    case tempo(Int, rate: Double)
    case synced(Int, Bool)
    /// Ends the slow way back to its own tempo.
    case cancelSettle(Int)
    /// Starts the slow way back to its own tempo.
    case settleTempo(Int)
    /// Puts the next track of its own list on the deck; `start`: it plays as soon as it can.
    case loadNext(Int, start: Bool)
    /// Moves the next track of one list onto the other deck: one list for two decks.
    case deal(from: Int, to: Int)
    /// Thirty seconds before the end: `ready` when the other deck could be mixed in by hand.
    case endsSoon(Int, ready: Bool)
}

/// Decides how the booth goes from one deck to the other. It holds no clock and touches nothing: it is
/// shown the decks, told what the hand does, and answers with orders.
public struct MixDirector: Sendable {
    public enum Reason: Equatable, Sendable {
        case noNext
        /// The track coming in is not read far enough: the one on this deck plays to its end.
        case notReady(playing: Int)
    }
    public enum Phase: Equatable, Sendable { case idle, preparing, armed, running, done, cancelled, failed(Reason) }
    public enum Obstacle: Equatable, Sendable { case nothingPlays, noTrack(Int), stillReading(Int), bothPlay }
    /// What a transition from the deck that plays would be: how long, and whether the two tempos can be married.
    public struct Plan: Equatable, Sendable {
        public let from: Int
        public let seconds: Double
        public let beats: Double?
        public let rate: Double?
    }

    /// One transition asked for, at the end of the track that plays.
    public private(set) var once = false
    /// The booth plays by itself for as long as this is on.
    public private(set) var auto = false
    /// The deck a transition waits for while its file is read.
    public private(set) var pending: Int?
    public private(set) var phase = Phase.idle
    /// How far the transition going is, from 0 to 1.
    public private(set) var progress = 0.0
    public var automatic: Bool { auto || once }
    public var fading: Bool { fade != nil }

    private struct Fade: Sendable {
        var from: Int, start: Double, seconds: Double, startValue: Float, endValue: Float, back: Bool
        /// Where the volume of the deck coming in was set, when it is led up from silence; nil when it is left alone.
        var level: Float?
    }
    private enum Later: Sendable {
        /// Its volume back, unless a hand moved it from where the fade left it.
        case fader(deck: Int, level: Float, left: Float)
        /// Back to its cue point, unless the hand moved it, started it or changed its track.
        case recue(deck: Int, path: String?, place: Double)
    }

    private var fade: Fade?
    /// The wait was started by the automation, not by “Mix now”: it ends with the request.
    private var pendingAsked = false
    /// The two tracks of a transition a hand took over: nothing is started by itself again while either plays.
    private var handed: Set<String> = []
    /// The track “At the end of the track” was asked for.
    private var onceFor: String?
    /// The volume the deck coming in was set to before it was led up from silence.
    private var raised: (deck: Int, level: Float)?
    /// The deck coming in had its volume shut before the transition opened it.
    private var shut: Int?
    /// The deck coming in was kept for the headphones before the transition let it into the room.
    private var opened: Int?
    /// The track coming in ran out by itself during the fade.
    private var ranOut = false
    /// Where the fade last put the volume it leads: found elsewhere, a hand has taken it.
    private var driven: Float?
    private var backFrom = 1.0
    private var doneAt: Double?
    private var warned: String?
    private var later: [(at: Double, what: Later)] = []
    /// The deck whose list was told to carry on by itself at the last end of a track.
    private var carrying: Int?

    public init() {}

    private func kept(_ deck: MixDeckView) -> Bool { deck.path.map { handed.contains($0) } ?? false }

    // MARK: What the screen reads

    /// A deck whose track is not to be replaced by a slip of the hand.
    public func guards(_ deck: Int, _ view: MixView) -> Bool {
        if view.inRoom(deck) || fade != nil { return true }
        if let pending { return pending == deck }
        if automatic, let from = view.outgoing, from != deck, view.decks[deck].hasTrack, !kept(view.decks[from]), !kept(view.decks[deck]) {
            return !view.decks[deck].spent
        }
        return false
    }

    /// True when this deck is being faded out, or is about to be handed over: its own list must not
    /// start its next track by itself.
    public func leaving(_ deck: Int, _ view: MixView) -> Bool {
        if fade != nil { return true }
        if let pending, pending != deck { return true }
        guard automatic, !kept(view.decks[deck]) else { return false }
        let other = view.decks[1 - deck]
        return !other.playing && other.ready(from: other.cue) && !other.spent
    }

    public func plan(_ view: MixView) -> Plan? {
        guard let rough = rough(view), let playing = view.outgoing else { return nil }
        let other = view.decks[1 - playing]
        guard other.hasTrack, other.loaded, !other.spent, other.duration > 0 else { return rough }
        let ahead = (other.duration - other.cue) / max(0.2, rough.rate ?? 1) - 1
        return Plan(from: rough.from, seconds: min(rough.seconds, max(0.5, ahead)), beats: rough.beats, rate: rough.rate)
    }

    private func rough(_ view: MixView) -> Plan? {
        guard let playing = view.outgoing else { return nil }
        let out = view.decks[playing], other = view.decks[1 - playing]
        // Left at the end of its track, what it brings in is the next of its list.
        let coming = other.spent ? (other.following == nil ? nil : other.nextGrid) : other.grid
        if let theirs = out.grid, let mine = coming {
            let rate = BeatGrid.rate(from: mine.bpm, to: theirs.bpm * out.tempo)
            let period = theirs.period / max(0.2, out.tempo)
            if abs(rate - 1) <= 0.08 { return Plan(from: playing, seconds: view.beats * period, beats: view.beats, rate: rate) }
            return Plan(from: playing, seconds: view.beats * period, beats: nil, rate: nil)
        }
        return Plan(from: playing, seconds: view.beats * 0.5, beats: nil, rate: nil)
    }

    /// Why a transition cannot start now, or nil when it can.
    public func obstacle(_ view: MixView) -> Obstacle? {
        guard let playing = view.outgoing else { return .nothingPlays }
        let other = view.decks[1 - playing]
        if other.spent, other.following == nil { return .noTrack(1 - playing) }
        if !other.spent, !other.ready(from: other.cue) { return .stillReading(1 - playing) }
        if other.playing, fade == nil { return .bothPlay }
        return nil
    }

    /// “Mix now” would start the fade on the spot: the track coming in is on its deck and read far enough to last it.
    /// When this is false with no obstacle, the request is accepted and kept until it can.
    public func startsNow(_ view: MixView) -> Bool {
        guard fade == nil, obstacle(view) == nil, let plan = plan(view) else { return false }
        let other = view.decks[1 - plan.from]
        guard !other.spent, other.loaded else { return false }
        let entry = entry(plan, view)
        return other.ready(from: entry.start + plan.seconds * entry.speed)
    }

    /// Where the track coming in starts from and how fast it plays: on the pulse the two share when the tempos are married.
    private func entry(_ plan: Plan, _ view: MixView) -> (start: Double, speed: Double, married: Bool) {
        let playing = view.decks[plan.from], other = view.decks[1 - plan.from]
        guard plan.rate != nil, let mine = other.grid, let theirs = playing.grid else { return (other.cue, 1, false) }
        // On the pulse the two share: half a beat of the slow one is a whole beat of the fast one.
        let ratio = theirs.bpm * playing.tempo / max(1, mine.bpm)
        let beat = theirs.beat(at: playing.position) * (ratio > 1.5 ? 0.5 : ratio < 0.67 ? 2 : 1)
        return (mine.first + (beat - beat.rounded(.down)) * mine.period, plan.rate ?? 1, true)
    }

    /// Seconds before the transition asked for starts, when one is coming.
    public func countdown(_ view: MixView) -> Double? {
        guard automatic, fade == nil, let plan = plan(view) else { return nil }
        let playing = view.decks[plan.from]
        guard !kept(playing), !view.decks[1 - plan.from].spent, !playing.looping, !playing.reverse else { return nil }
        guard playing.duration > 0 else { return nil }
        return max(0, playing.left - plan.seconds)
    }

    // MARK: What the hand does

    /// Goes to the other deck now.
    public mutating func mixNow(_ view: MixView) -> [MixOrder] {
        guard fade == nil, obstacle(view) == nil, let playing = view.outgoing else { return [] }
        handed = []
        let other = view.decks[1 - playing]
        // Left at the end of its track, with another one waiting in its list: that one is read first, then brought in.
        if other.spent, other.following != nil {
            pending = 1 - playing; pendingAsked = false; phase = .preparing
            return [.loadNext(1 - playing, start: false)]
        }
        guard let plan = plan(view) else { return [] }
        var orders: [MixOrder] = []
        // Not read far enough yet to last the fade: the request is kept and starts as soon as it is.
        if !begin(plan, view, &orders), other.loading { pending = 1 - playing; pendingAsked = false; phase = .preparing; doneAt = nil }
        return orders
    }

    /// Asks for one transition at the end of the track, or takes the request back.
    public mutating func arm(_ view: MixView) {
        guard once || view.outgoing != nil else { return }
        once.toggle()
        if once { handed = [] }
        onceFor = once ? view.outgoing.flatMap { view.decks[$0].path } : nil
        if !once, !auto, fade == nil { phase = .idle }
    }

    public mutating func setAuto(_ on: Bool) {
        auto = on
        if on { handed = [] }
        if !on, !once, fade == nil { phase = .idle }
    }

    /// Before it starts, the transition asked for is dropped. While it runs, the deck that was
    /// leaving comes back, unless it has nothing left to play.
    public mutating func cancel(_ view: MixView) {
        guard let going = fade else {
            once = false; auto = false; pending = nil
            phase = .cancelled; doneAt = view.now
            return
        }
        once = false; auto = false
        let old = view.decks[going.from]
        guard !going.back, old.playing, old.left > 1.3 else { return }
        // The one that was coming in is led down to silence over that second, and gets its volume back once stopped.
        let coming = view.decks[1 - going.from]
        backFrom = progress
        if shut == 1 - going.from { raised = (1 - going.from, 0) } else if raised == nil { raised = (1 - going.from, coming.fader) }
        driven = nil
        fade = Fade(from: going.from, start: view.now, seconds: 1, startValue: view.crossfader, endValue: going.startValue, back: true, level: coming.fader)
    }

    /// A hand on the crossfader takes over: the automation stops there, both decks play on as they sound.
    public mutating func crossfaderTaken(_ view: MixView) {
        guard fade != nil else { return }
        raised = nil; opened = nil
        handed = Set(view.decks.compactMap(\.path))
        fade = nil; once = false; phase = .idle; progress = 0
    }

    /// A track is put by hand on a deck: a transition that was using it is over, where it stands.
    /// `deck`: the one the track is put on. Let into the room by the fade that is cut short, it is kept for the
    /// headphones again before anything is cued on it.
    public mutating func replaced(_ view: MixView, deck: Int? = nil) -> [MixOrder] {
        if pending != nil { pending = nil; phase = .idle }
        guard fade != nil else { return [] }
        var orders: [MixOrder] = []
        if let deck, opened == deck { orders.append(.room(deck, false)); opened = nil }
        settle(&orders)
        fade = nil; once = false; progress = 0; driven = nil
        phase = .idle
        return orders
    }

    /// The ordinary player has the sound now: nothing the booth was waiting to start comes in over it.
    public mutating func playerStarted() {
        if pending != nil { pending = nil; phase = .idle }
    }

    // MARK: Twenty times a second

    public mutating func tick(_ shown: MixView) -> [MixOrder] {
        var orders: [MixOrder] = [], view = shown, taken = 0
        // What is decided first shows at once on the decks the next decision looks at: nothing is decided from
        // what an order of this same look has already changed.
        func absorb(_ view: inout MixView, _ orders: [MixOrder], _ taken: inout Int) {
            for order in orders[taken...] { MixDirector.apply(order, to: &view) }
            taken = orders.count
        }
        runLater(view, &orders)
        // A handoff that ended any other way than by its fade, with the deck it had let into the room stopped:
        // that deck is kept for the headphones again, as it was.
        // Called off, or cut short by another track put on a deck: anything but a fade gone all the way.
        if let deck = opened, fade == nil, phase != .done, !view.decks[deck].playing { orders.append(.room(deck, false)) }
        // Nothing is under way any more: whatever the handoff became, the room is as it left it.
        if fade == nil { opened = nil }
        absorb(&view, orders, &taken)
        // A track that reached its end is seen to first, deck A before deck B.
        for deck in 0..<2 where view.decks[deck].ended && view.decks[deck].hasTrack {
            defer { absorb(&view, orders, &taken) }
            orders.append(.seek(deck, view.decks[deck].duration))
            let state = view.decks[deck]
            if state.continues, !leaving(deck, view), state.following != nil {
                // Its own list carries on: a single transition asked for the track that just ended is over.
                if once, !auto, fade == nil { once = false; phase = .idle }
                if pending != nil { pending = nil; phase = .idle }
                orders.append(.loadNext(deck, start: true))
                carrying = deck
                continue
            }
            ended(deck, view, &orders)
        }
        autoMix(view, &orders)
        absorb(&view, orders, &taken)
        warn(view, &orders)
        return orders
    }

    /// What an order does to the decks, as far as the next decision of the same look needs to know.
    static func apply(_ order: MixOrder, to view: inout MixView) {
        switch order {
        case .seek(let deck, let seconds): view.decks[deck].position = seconds; view.decks[deck].ended = false
        case .play(let deck, _, _): view.decks[deck].playing = view.decks[deck].hasTrack
        case .pause(let deck): view.decks[deck].playing = false
        case .crossfader(let value): view.crossfader = value
        case .fader(let deck, let value): view.decks[deck].fader = value
        case .room(let deck, let open): view.decks[deck].room = open
        case .tempo(let deck, let rate): view.decks[deck].tempo = rate
        case .loadNext(let deck, _): view.decks[deck].takeNext(path: view.decks[deck].nextPath, grid: view.decks[deck].nextGrid)
        case .deal(let from, let to):
            guard let next = view.decks[from].following else { break }
            let path = view.decks[from].nextPath, grid = view.decks[from].nextGrid
            view.decks[from].count -= 1; view.decks[from].nextPath = nil; view.decks[from].nextGrid = nil
            _ = next
            view.decks[to].count += 1; view.decks[to].index = view.decks[to].count - 2
            view.decks[to].takeNext(path: path, grid: grid)
        case .synced, .cancelSettle, .settleTempo, .endsSoon: break
        }
    }

    private mutating func runLater(_ view: MixView, _ orders: inout [MixOrder]) {
        let due = later.filter { $0.at <= view.now }
        later.removeAll { $0.at <= view.now }
        for item in due {
            switch item.what {
            case .fader(let deck, let level, let left):
                if raised == nil, abs(view.decks[deck].fader - left) < 0.001 { orders.append(.fader(deck, level)) }
            case .recue(let deck, let path, let place):
                let state = view.decks[deck]
                // Started again meanwhile and just come to its end: that end is its list's to carry on from.
                if !state.playing, !state.ended, state.path == path, abs(state.position - place) < 1 { orders.append(.seek(deck, state.cue)) }
            }
        }
    }

    private mutating func settle(_ orders: inout [MixOrder]) {
        if let raised { orders.append(.fader(raised.deck, raised.level)) }
        raised = nil
    }

    /// Gives a deck the volume it had before it was led up from silence, once it has stopped sounding.
    private mutating func settleLater(_ view: MixView, left: Float? = nil) {
        guard let back = raised else { return }
        raised = nil
        later.append((view.now + 0.6, .fader(deck: back.deck, level: back.level, left: left ?? view.decks[back.deck].fader)))
    }

    /// A track reached its end and its list does not carry on.
    private mutating func ended(_ deck: Int, _ view: MixView, _ orders: inout [MixOrder]) {
        guard fade == nil else { return }
        let mine = view.decks[deck], other = view.decks[1 - deck]
        // The end came before the transition asked for could start: the track that waits takes the room at once.
        if automatic, !kept(mine), !kept(other), !other.playing, other.ready(from: other.cue), !other.spent {
            takeOver(1 - deck, view, &orders)
            return
        }
        // The one that waits is still being read: it takes the room as soon as it can.
        if automatic, !kept(mine), !kept(other), !other.playing, other.hasTrack, other.loading, !other.spent {
            pending = 1 - deck; pendingAsked = true; phase = .preparing
            return
        }
        guard once, !auto else { return }
        once = false
        phase = .failed(.noNext); doneAt = view.now
    }

    /// The room is silent and this deck is ready: it starts from its cue point with the room to itself.
    private mutating func takeOver(_ deck: Int, _ view: MixView, _ orders: inout [MixOrder]) {
        orders.append(.crossfader(deck == 0 ? 0 : 1))
        if view.decks[deck].fader < 0.02 { orders.append(.fader(deck, 1)) }
        // The only deck left to play: the room is not left silent because it was kept for the headphones.
        if !view.decks[deck].room { orders.append(.room(deck, true)) }
        orders.append(.seek(deck, view.decks[deck].cue))
        orders.append(.play(deck, atSpeed: true, keepsHeldCue: false))
        once = false
        phase = .done; doneAt = view.now
    }

    /// True when the transition really started.
    private mutating func begin(_ plan: Plan, _ view: MixView, _ orders: inout [MixOrder]) -> Bool {
        let playing = view.decks[plan.from], other = view.decks[1 - plan.from], coming = 1 - plan.from
        guard other.hasTrack, other.loaded else {
            phase = .failed(.notReady(playing: plan.from)); doneAt = view.now
            return false
        }
        let (start, speed, married) = entry(plan, view)
        // Read far enough to last the whole fade, at the speed it will play at.
        if !other.ready(from: start + plan.seconds * speed) {
            phase = .failed(.notReady(playing: plan.from)); doneAt = view.now
            return false
        }
        var fader = other.fader
        shut = fader < 0.02 ? coming : nil
        if fader < 0.02 { fader = 1; orders.append(.fader(coming, 1)) }
        // With the crossfader already letting it through, it would burst in: its volume is led up from silence.
        let level: Float? = view.through(coming, fader: fader, room: true) > 0.004 ? fader : nil
        if let level { raised = (coming, level); orders.append(.fader(coming, 0)) }
        // Kept for the headphones until now: let into the room once its volume is where the fade starts from,
        // and at the level it was set to, not at full.
        opened = other.room ? nil : coming
        if !other.room { orders.append(.room(coming, true)) }
        orders.append(.cancelSettle(plan.from)); orders.append(.cancelSettle(coming))
        if married {
            orders.append(.tempo(coming, rate: speed))
        } else {
            // No marrying of the tempos: the one that plays keeps its speed, the other its own, and the two cross.
            orders.append(.synced(coming, false)); orders.append(.synced(plan.from, false))
            orders.append(.tempo(coming, rate: 1))
        }
        orders.append(.seek(coming, start))
        orders.append(.play(coming, atSpeed: true, keepsHeldCue: true))
        // Never longer than what the track that leaves has left, nor than what the one coming in has to play.
        let ahead = (other.duration - start) / max(0.2, speed)
        fade = Fade(from: plan.from, start: view.now, seconds: min(plan.seconds, max(0.5, playing.left - 0.2), max(0.5, ahead - 1)),
                    startValue: view.crossfader, endValue: plan.from == 0 ? 1 : 0, back: false, level: level)
        phase = .running
        progress = 0
        ranOut = false
        driven = nil
        return true
    }

    private mutating func autoMix(_ view: MixView, _ orders: inout [MixOrder]) {
        if let going = fade {
            let towards = going.back ? going.from : 1 - going.from, coming = 1 - going.from
            if !view.decks[towards].playing {
                // Stopped by hand, the automation steps aside; a short track that simply ended is no such thing.
                let target = view.decks[towards]
                let ran = target.duration > 0 && target.position >= target.duration - 0.1
                driven = nil
                // A return that lost the deck it was going back to: the one that still plays keeps the room.
                if going.back, view.decks[coming].playing {
                    let level = raised?.level ?? going.level ?? view.decks[coming].fader
                    raised = nil; shut = nil; opened = nil
                    orders.append(.fader(coming, level > 0.02 ? level : 1))
                    orders.append(.crossfader(going.from == 0 ? 1 : 0))
                    fade = nil; progress = 0; once = false
                    phase = .done; doneAt = view.now
                    return
                }
                // A record stopped by hand still sounds as it slows down: its volume comes back once it is silent.
                if ran { settle(&orders) } else { settleLater(view) }
                ranOut = ran
                if !ran { handed = Set(view.decks.compactMap(\.path)) }
                if !going.back, view.decks[going.from].playing {
                    backFrom = progress
                    fade = Fade(from: going.from, start: view.now, seconds: 1, startValue: view.crossfader, endValue: going.startValue, back: true, level: nil)
                } else {
                    fade = nil; progress = 0
                    phase = .cancelled; doneAt = view.now
                    // Both ran out within the same second: with the mix left to itself, a list carries on.
                    if auto, ran, !view.decks.contains(where: \.playing) {
                        for deck in [going.from, coming] where view.decks[deck].following != nil && view.decks[deck].following != view.decks[deck].index {
                            orders.append(.loadNext(deck, start: true))
                            orders.append(.crossfader(deck == 0 ? 0 : 1))
                            break
                        }
                    }
                }
                once = false
                return
            }
            var done = min(1, (view.now - going.start) / max(0.5, going.seconds))
            // The one that was leaving stopped before the end of the fade: the other one has the room at once.
            if !going.back, !view.decks[going.from].playing { done = 1 }
            orders.append(.crossfader(going.startValue + (going.endValue - going.startValue) * Float(done)))
            if let level = going.level {
                // Up over the first third of the way, and back down with a return.
                let part = Float(going.back ? 1 - done : min(1, done * 3))
                if let driven, abs(view.decks[coming].fader - driven) > 0.015 {
                    // A hand is on that volume: it is theirs from here on.
                    fade?.level = nil; raised = nil; self.driven = nil
                } else if !going.back, part >= 1 {
                    orders.append(.fader(coming, level))
                    fade?.level = nil; raised = nil; driven = nil
                } else {
                    orders.append(.fader(coming, level * part))
                    driven = level * part
                }
            }
            progress = going.back ? backFrom * (1 - done) : done
            guard done >= 1 else { return }
            fade = nil
            progress = 0
            if going.back {
                // Called back: the one that was coming in stops, then waits at its cue point again.
                orders.append(.pause(coming))
                // Kept for the headphones before: it is again from the moment it stops, whatever a hand did to its volume.
                if opened == coming { orders.append(.room(coming, false)) }
                opened = nil
                settleLater(view, left: driven ?? view.decks[coming].fader)
                driven = nil
                if !ranOut { later.append((view.now + 0.6, .recue(deck: coming, path: view.decks[coming].path, place: view.decks[coming].position))) }
                ranOut = false
                orders.append(.tempo(coming, rate: 1))
                phase = .cancelled; doneAt = view.now
                return
            }
            settle(&orders)
            orders.append(.pause(going.from))
            // It is done with its track: left at its end, it is not brought in again.
            orders.append(.seek(going.from, view.decks[going.from].duration))
            once = false
            phase = .done; doneAt = view.now
            orders.append(.synced(coming, false))
            orders.append(.settleTempo(coming))
            if auto { feed(going.from, view, &orders, own: false) }
            return
        }
        // What was said of the last transition stays a moment, then gives way.
        if let since = doneAt, view.now - since > 4 { doneAt = nil; if phase != .running { phase = .idle } }
        if pending != nil, pendingAsked, !automatic { pending = nil; phase = .idle }
        if pending == nil { carrying = nil }
        if let target = pending {
            let other = view.decks[target], from = view.decks[1 - target]
            let ended = from.duration > 0 && from.position >= from.duration - 0.1
            // Started by hand meanwhile, or the track that played stopped by hand: nothing is waited for any more.
            if other.playing || !from.playing && !ended {
                // Its own list started it while the other one had run out: nobody else plays, so the room is given
                // to it rather than left on the side of a deck that is silent.
                // Only what the booth itself told to start: a deck started by a hand, or heard under a held Cue, is
                // a hand's business and its levels are left alone.
                if other.playing, !from.playing, ended, carrying == target, !view.inRoom(target) {
                    orders.append(.crossfader(target == 0 ? 0 : 1))
                    if other.fader < 0.02 { orders.append(.fader(target, 1)) }
                    if !other.room { orders.append(.room(target, true)) }
                }
                pending = nil; carrying = nil; phase = .idle
                return
            }
            if other.ready(from: other.cue), !other.spent {
                // The request is kept until the fade has really started.
                if from.playing, let plan = plan(view) {
                    if begin(plan, view, &orders) { pending = nil } else { phase = .preparing; doneAt = nil }
                } else { pending = nil; takeOver(target, view, &orders) }
            } else if !other.hasTrack || !other.loading && other.spent {
                // That one could not be read: the next of its list is tried, as long as there is one.
                if other.following != nil, other.following != other.index {
                    orders.append(.loadNext(target, start: false))
                } else {
                    pending = nil; phase = .failed(.noNext); doneAt = view.now
                }
            }
            return
        }
        guard automatic else { return }
        let playingDecks = (0..<2).filter { view.decks[$0].playing }
        guard playingDecks.count == 1 else { return }
        let from = playingDecks[0], playing = view.decks[from], other = view.decks[1 - from]
        // A hand took this one over: the automation comes back with the next track.
        if !handed.isEmpty { if kept(playing) { return } else { handed = [] } }
        if once, !auto {
            // Asked for one track: it is not passed on to another one.
            if onceFor == nil { onceFor = playing.path }
            if onceFor != playing.path { once = false; onceFor = nil; phase = .idle; return }
        }
        let spent = !other.hasTrack || other.position >= other.duration - 0.1 && !other.loading
        if spent { feed(1 - from, view, &orders, own: !auto) }
        if doneAt == nil {
            let waiting: Phase = !other.hasTrack || spent ? .failed(.noNext) : !other.loaded ? .preparing : .armed
            if phase != waiting { phase = waiting }
        }
        // Nothing left to bring in: the last track plays to its end.
        guard !spent || other.loading, other.hasTrack, other.loaded, let plan = plan(view) else { return }
        // In a loop or played backwards, it is not on its way to its end.
        guard playing.duration > 0, playing.left <= plan.seconds + 0.3, !playing.looping, !playing.reverse else { return }
        _ = begin(plan, view, &orders)
    }

    /// Puts the next track on a deck that has none to play: from its own list, else from the other's.
    /// `own`: only what waits in its own list, for a single transition asked for.
    private func feed(_ deck: Int, _ view: MixView, _ orders: inout [MixOrder], own: Bool) {
        let mine = view.decks[deck], other = view.decks[1 - deck]
        if let next = mine.following, next != mine.index { orders.append(.loadNext(deck, start: false)); return }
        if own { return }
        guard mine.count == 0 || mine.following == nil, other.following != nil, other.count > (other.index ?? 0) + 1 else { return }
        orders.append(.deal(from: 1 - deck, to: deck))
    }

    /// Told once per playing, thirty seconds before a track the room hears ends with nothing asked to follow it.
    private mutating func warn(_ view: MixView, _ orders: inout [MixOrder]) {
        guard fade == nil, pending == nil, let from = view.outgoing, view.inRoom(from), let path = view.decks[from].path else { return }
        let deck = view.decks[from], other = view.decks[1 - from]
        // With a transition asked for, only the very last track of the set is worth a warning.
        if automatic, !other.spent || other.following != nil || (auto || deck.continues) && deck.following != nil { return }
        let left = deck.left
        if left > 31, warned == path { warned = nil }
        guard deck.duration > 31, left < 30, left > 20, warned != path, !other.playing else { return }
        let ready = other.hasTrack && other.loaded && !other.spent
        // Its own list carries on by itself; a track still being read is waited for.
        if !ready, deck.continues && deck.following != nil || other.hasTrack && !other.spent { return }
        warned = path
        orders.append(.endsSoon(from, ready: ready))
    }
}
