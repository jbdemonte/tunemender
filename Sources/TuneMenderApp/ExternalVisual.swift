import SwiftUI
import TuneMenderCore

/// Selection, catalogue and one rendering clock for the player, stage and followers.
/// A candidate becomes the last good selection only when the worker returns an image.
@MainActor
final class ExternalVisual: ObservableObject {
    weak var owner: Visual?
    let imports = StudioImports()
    let available = FileManager.default.isExecutableFile(atPath: VisualWorker.executable.path)
    @Published private(set) var engine: VisualEngine = .native
    @Published private(set) var selected: VisualPreset?
    @Published private(set) var pending = false
    @Published private(set) var glFailed = false
    @Published private(set) var trigger = 0
    @Published private(set) var message: String?
    @Published private(set) var flash: String?
    @Published private(set) var loading = Set<VisualEngine>()
    @Published private(set) var truncated = Set<VisualEngine>()
    @Published private(set) var catalogues: [VisualEngine: [VisualPreset]] = [:]
    @Published private(set) var catalogueVersion = 0

    @Published private(set) var adaptive = false
    @Published var controls: VisualControls {
        didSet {
            if let data = try? JSONEncoder().encode(controls) {
                UserDefaults.standard.set(data, forKey: Self.settingsKey)
            }
            if controls.sharp != oldValue.sharp {
                adaptive = false
                slowFrames = 0
            }
            if controls.goom != oldValue.goom || controls.sharp != oldValue.sharp {
                generation.invalidate()
                deadline = 0
                scheduleUpdate()
            }
        }
    }

    var confirmedAVS: VisualPreset? {
        engine == .avs && !pending && good.engine == .avs && good.item == selected ? good.item : nil
    }

    var policy: VisualPolicy {
        let timing: VisualPolicy.Timing
        switch owner?.cycle {
        case .track: timing = .track
        case .some(let cycle): timing = cycle.interval.map(VisualPolicy.Timing.interval) ?? .never
        case nil: timing = .never
        }
        let player = VisualPolicy(timing, shuffle: owner?.shuffles == true)
        return controls.policy(engine, player: player)
    }

    func toggleShuffle() {
        let shuffle = !policy.shuffle
        switch engine {
        case .avs: controls.avs.shuffle = shuffle
        case .milkdrop: controls.milkdrop.shuffle = shuffle
        default: owner?.shuffles = shuffle
        }
    }

    func trackStarted() {
        if cycle.advance(policy, seconds: 0, boundary: true, active: canAdvance) {
            step(1, random: policy.shuffle, automatic: true)
        }
    }

    private var canAdvance: Bool {
        playing && reference?.active == true && !loading.contains(engine) && !pending && owner?.picker != true
    }

    private var sharp: Bool { engine == .milkdrop && controls.sharp && !adaptive }
    private var pressure: DispatchSourceMemoryPressure?
    private var slowFrames = 0
    private var deadline = 0.0
    private static let settingsKey = "visualControls"

    private func reduceResolution() {
        guard sharp else { return }
        adaptive = true
        releaseWorker()
        reload = true
        scheduleUpdate()
    }

    private struct Choice {
        var engine: VisualEngine
        var item: VisualPreset?
    }

    private struct Step {
        let direction: Int
        let random: Bool
    }

    private enum Intent {
        case manual, restore, stepping(Step), recover
    }

    private var good = Choice(engine: .native)
    var shown: VisualPreset? { pending && good.engine == engine ? good.item : selected }
    private var confirmedOnWorker = false
    private var inFlight: VisualPreset?
    private var intent: Intent = .restore
    private var waiting: Step?
    private var failed = Set<String>()
    private var scans: [VisualEngine: Task<Void, Never>] = [:]
    private var scanSerial: [VisualEngine: Int] = [:]
    private var flashTask: Task<Void, Never>?
    private var generation = VisualGeneration()
    private var worker: VisualWorker?
    private var busy = false
    private var reload = false
    private var commands = GoomCommands()
    private var still = false
    private var cycle = VisualCycleClock()
    private var lastTick: Double?
    private var frameTime = 0.0
    private var timer: Timer?
    private var scheduled = false
    private var picture: CGImage?
    private let screens = NSHashTable<VisualScreen>.weakObjects()
    private weak var reference: VisualScreen?
    private var size: VisualSize?
    private var wasPlaying = false
    private static let engineKey = "visualEngine"
    private func key(_ engine: VisualEngine) -> String { "visualPreset.\(engine.rawValue)" }

    #if DEBUG
    private var debugKey: String?
    private var frames = 0, drops = 0, timeouts = 0
    private var latency = 0.0, worst = 0.0
    var metrics: String {
        let count = screens.allObjects.filter { !$0.thumbnail && $0.active }.count
        let pixels = size.map { "\($0.width)x\($0.height)" } ?? "-"
        let average = Int(1000 * latency / Double(max(1, frames)))
        return "engine=\(engine) preset=\(selected?.id ?? "-") views=\(count) pending=\(pending) worker=\(worker != nil) size=\(pixels) frames=\(frames) drops=\(drops) avgMs=\(average) maxMs=\(Int(worst * 1000)) timeouts=\(timeouts) error=\(message ?? "-")"
    }
    #endif

    init() {
        let defaults = UserDefaults.standard
        var config = defaults.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(VisualControls.self, from: $0) } ?? VisualControls()
        #if DEBUG
        let debug = ProcessInfo.processInfo.environment
        if let value = debug["TUNEMENDER_SHARP"] { config.sharp = value == "1" }
        if let value = debug["TUNEMENDER_CUBE"] { config.goom.cube = value == "1" }
        #endif
        controls = config
        guard available else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reduceResolution() } }
        source.resume()
        pressure = source
        engine = VisualEngine(rawValue: defaults.integer(forKey: Self.engineKey)) ?? .native
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let name = env["TUNEMENDER_ENGINE"]?.lowercased() {
            engine = name == "projectm" ? .milkdrop : VisualEngine.allCases.first { String(describing: $0) == name } ?? .native
            debugKey = env["TUNEMENDER_PRESET"]
        }
        #endif
    }

    func folder(_ engine: VisualEngine) -> URL? {
        engine.folder.map { LibraryIndex.supportDirectory.appendingPathComponent($0, isDirectory: true) }
    }

    func reveal(_ engine: VisualEngine) {
        guard let url = folder(engine) else { return }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw VisualPreset.Failure.unavailable }
            NSWorkspace.shared.open(url)
        } catch { warn(L("Preset unavailable"), name: engine.title) }
    }

    func scan(_ engine: VisualEngine, refresh: Bool = false) {
        guard available, let root = folder(engine), let name = engine.folder,
              let bundle = Bundle.main.resourceURL?.appendingPathComponent(name, isDirectory: true),
              refresh || !loading.contains(engine) else { return }
        scans[engine]?.cancel()
        loading.insert(engine)
        scanSerial[engine, default: 0] += 1
        let serial = scanSerial[engine]
        let work = Task.detached(priority: .userInitiated) {
            VisualPreset.scan(engine, supplied: bundle, user: root)
        }
        scans[engine] = Task { [weak self] in
            let result = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            guard let self, !Task.isCancelled, self.scanSerial[engine] == serial else { return }
            self.scans[engine] = nil
            self.catalogues[engine] = result.items
            if result.truncated { self.truncated.insert(engine) } else { self.truncated.remove(engine) }
            if refresh { self.failed = self.failed.filter { !$0.hasPrefix("\(engine.rawValue):") } }
            self.catalogueVersion += 1
            self.loading.remove(engine)
            guard engine == self.engine else { return }
            if self.selected == nil {
                self.restore()
            } else if let selected = self.selected {
                if let current = result.items.first(where: { $0.id == selected.id }) {
                    if refresh {
                        // A new scan may have changed a pack's texture map.
                        self.selected = current
                        if self.good.item == selected { self.good.item = current }
                        self.generation.invalidate()
                        self.reload = true
                        self.scheduleUpdate()
                    }
                } else {
                    self.warn(L("Preset unavailable"), name: selected.name)
                    self.good = Choice(engine: .native)
                    self.selectDefault()
                }
            }
            self.performWaitingStep()
        }
    }

    private func restore() {
        var saved = UserDefaults.standard.string(forKey: key(engine))
        #if DEBUG
        if let debugKey { saved = debugKey; self.debugKey = nil }
        #endif
        guard let preset = VisualPreset.restore(saved, in: catalogues[engine] ?? [], excluding: failed) else {
            warn(L("Preset unavailable"), name: engine.title)
            native()
            return
        }
        if let saved, saved != preset.id { warn(L("Preset unavailable"), name: engine.title) }
        selected = preset
        reload = true
        pending = true
        if preset.id == UserDefaults.standard.string(forKey: key(engine)), reference == nil || !playing {
            UserDefaults.standard.set(engine.rawValue, forKey: Self.engineKey)
            pending = false
        }
        scheduleUpdate()
    }

    func retryMilkDrop() {
        glFailed = false
        choose(.milkdrop)
    }

    func choose(_ engine: VisualEngine, preset: VisualPreset? = nil, trigger: Int = 0) {
        guard offers(engine), preset == nil || preset?.engine == engine else { return }
        if engine == .native { native(); message = nil; flash = nil; return }
        if let preset { failed.remove(preset.id) }
        message = nil
        waiting = nil
        switchTo(Choice(engine: engine, item: preset), intent: preset == nil ? .restore : .manual,
                 command: trigger, allowStill: true)
        if engine.usesPresets && preset == nil { scan(engine) }
        if engine == .goom, !playing && !still, UserDefaults.standard.bool(forKey: "visualGoomUsed") {
            UserDefaults.standard.set(engine.rawValue, forKey: Self.engineKey)
            pending = false
        }
    }

    func native() {
        releaseWorker()
        owner?.restartNativeCycle()
        engine = .native
        selected = nil
        good = Choice(engine: .native)
        picture = nil
        pending = false
        still = false
        waiting = nil
        trigger = 0
        commands = GoomCommands()
        UserDefaults.standard.set(0, forKey: Self.engineKey)
        scheduleUpdate()
    }

    private func switchTo(_ choice: Choice, intent: Intent, command: Int = 0, allowStill: Bool) {
        generation.invalidate()
        if engine != choice.engine { releaseWorker() }
        self.intent = intent
        engine = choice.engine
        selected = choice.item
        commands.enqueue(command)
        trigger = command
        // A choice made in Settings without a screen only updates the pending
        // selection. Picking over a temporarily covered stage can request a still.
        let playerShowing = owner?.stage == true || owner?.expanded == true
        still = allowStill && (playerShowing || owner?.panelFollows == true || owner?.studioVisible == true)
        cycle.reset()
        pending = true
        reload = choice.item != nil
        scheduleUpdate()
    }

    func step(_ direction: Int, random: Bool, automatic: Bool = false) {
        guard engine != .native else { return }
        if automatic && (!playing || reference == nil || pending || owner?.picker == true) { return }
        let order = Step(direction: direction, random: random)
        if engine == .goom {
            let number: Int
            if random { number = (1...8).filter { $0 != trigger }.randomElement() ?? 1 }
            else if trigger == 0 { number = direction < 0 ? 8 : 1 }
            else { number = (trigger - 1 + direction + 8) % 8 + 1 }
            switchTo(Choice(engine: .goom), intent: .manual, command: number, allowStill: !automatic)
        } else if loading.contains(engine) || selected == nil {
            if !automatic { waiting = order; scan(engine) }
        } else {
            advance(order, after: selected?.id, allowStill: !automatic)
        }
    }

    private func performWaitingStep() {
        guard let order = waiting, selected != nil else { return }
        waiting = nil
        step(order.direction, random: order.random)
    }

    private func advance(_ order: Step, after id: String?, allowStill: Bool) {
        cycle.reset()
        guard let next = VisualPreset.step(in: catalogues[engine] ?? [], after: id,
                                          direction: order.direction, random: order.random, excluding: failed)
        else { return }
        switchTo(Choice(engine: engine, item: next), intent: .stepping(order), allowStill: allowStill)
    }

    private func selectDefault() {
        if let first = VisualPreset.restore(nil, in: catalogues[engine] ?? [], excluding: failed) {
            switchTo(Choice(engine: engine, item: first), intent: .recover, allowStill: still)
        } else { native() }
    }

    private func reject(_ reason: String) {
        guard let selected else { native(); return }
        warn(reason, name: selected.name)
        failed.insert(selected.id)
        switch intent {
        case .stepping(let order):
            // Do not rotate back through the still-visible selection as a new choice.
            if let next = VisualPreset.step(in: catalogues[engine] ?? [], after: selected.id,
                                            direction: order.direction, random: order.random,
                                            excluding: failed.union([good.item?.id].compactMap { $0 })) {
                switchTo(Choice(engine: engine, item: next), intent: intent, allowStill: still)
                return
            }
        case .restore:
            if selected.supplied && selected == catalogues[engine]?.first { native() } else { selectDefault() }
            return
        case .recover: native(); return
        case .manual: break
        }
        guard good.engine != .native else { native(); return }
        if good.engine == engine, confirmedOnWorker {
            self.selected = good.item
            pending = false
            still = false
            reload = false
            intent = .recover
            scheduleUpdate()
        } else {
            switchTo(good, intent: .recover, allowStill: still)
        }
    }

    private func confirm() {
        confirmedOnWorker = true
        intent = .restore
        guard pending || good.engine != engine || good.item != selected else { return }
        good = Choice(engine: engine, item: selected)
        UserDefaults.standard.set(engine.rawValue, forKey: Self.engineKey)
        if let selected { UserDefaults.standard.set(selected.id, forKey: key(engine)) }
        pending = false
        if engine == .goom {
            UserDefaults.standard.set(true, forKey: "visualGoomUsed")
            if trigger != 0 { announce(VisualEngine.goomName(trigger)) }
        }
    }

    func unavailable(_ key: String) { warn(L("Preset unavailable"), name: key) }

    private func warn(_ reason: String, name: String) {
        message = reason + " · " + name
        announce(message!)
    }

    private func announce(_ text: String) {
        flashTask?.cancel()
        flash = text
        flashTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.flash = nil
        }
    }


    // MARK: Visibility and playback

    private var playing: Bool { owner?.live?.onAir == true || owner?.player?.isPlaying == true }
    private(set) var wantsAudio = false
    var snapshot: VisualPCM = .silence

    func attach(_ view: VisualScreen) {
        screens.add(view)
        view.display(picture)
        scheduleUpdate()
    }

    func detach(_ view: VisualScreen) {
        screens.remove(view)
        scheduleUpdate()
    }

    func scheduleUpdate() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.scheduled = false
            self?.update()
        }
    }

    func discontinuity() {
        generation.invalidate()
        snapshot = .silence
        lastTick = nil
        frameTime = 0
        scheduleUpdate()
    }

    private func update() {
        let visible = screens.allObjects.filter { !$0.thumbnail && $0.active }
        let playing = self.playing
        if playing != wasPlaying {
            wasPlaying = playing
            generation.invalidate()
            lastTick = nil
        }
        guard engine != .native, !visible.isEmpty else {
            if engine != .native, reference != nil, owner?.picker != true { still = false }
            reference = nil
            size = nil
            releaseWorker()
            return
        }
        var best = visible.first(where: { $0 === reference }) ?? visible[0]
        func area(_ view: VisualScreen) -> CGFloat {
            let pixels = view.convertToBacking(view.bounds)
            return pixels.width * pixels.height
        }
        for view in visible where area(view) > area(best) { best = view }
        var pixels = best.convertToBacking(best.bounds).size
        var aspect = best.bounds.width / max(1, best.bounds.height)
        #if DEBUG
        // Exercise the same cap as a 6016 × 3384 display on a smaller desktop.
        if ProcessInfo.processInfo.environment["TUNEMENDER_SIMULATE_6K"] == "1" {
            aspect = 6016.0 / 3384.0
            pixels = CGSize(width: 6016, height: 3384)
        }
        #endif
        let geometry = VisualSize(engine: engine, aspect: aspect, shared: visible.count > 1,
                                  sharpPixels: sharp ? pixels : nil, goom: controls.goom)
        if (reference !== best || geometry != size) && (size == nil || !best.inLiveResize) {
            reference = best
            size = geometry
            generation.invalidate()
        }
        if let picture {
            for screen in screens.allObjects where screen.active { screen.display(picture) }
        }
        guard playing || still else { stopClock(); return }
        if engine.usesPresets && selected == nil {
            if !loading.contains(engine) {
                if catalogues[engine] == nil { scan(engine) } else { restore() }
            }
            return
        }
        wantsAudio = playing
        if !playing {
            stopClock()
            if !busy { render() }
            return
        }
        if timer == nil {
            let clock = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            }
            RunLoop.main.add(clock, forMode: .common)
            timer = clock
        }
    }

    private func stopClock() {
        timer?.invalidate()
        timer = nil
        deadline = 0
        lastTick = nil
        frameTime = 0
        wantsAudio = false
        snapshot = .silence
    }

    func releaseWorker() {
        stopClock()
        generation.invalidate()
        worker?.stop()
        worker = nil
        confirmedOnWorker = false
        inFlight = nil
        busy = false
    }

    func shutdown() {
        imports.cancel()
        pressure?.cancel()
        scans.values.forEach { $0.cancel() }
        releaseWorker()
    }

    private func failedWorker(_ worker: VisualWorker, gl: Bool = false) {
        guard self.worker === worker else { return }
        let rendering = inFlight ?? (good.engine == engine ? good.item : nil)
        if gl { glFailed = true }
        else if let rendering { failed.insert(rendering.id) }
        warn(gl ? L("OpenGL unavailable") : L("Visualization stopped"), name: rendering?.name ?? engine.title)
        native()
    }

    private func render() {
        guard let owner, let reference, reference.active, let size, engine != .native,
              !engine.usesPresets || selected != nil, playing || still else { scheduleUpdate(); return }
        let now = CACurrentMediaTime()
        let delta = min(1, max(0, now - (lastTick ?? now)))
        lastTick = now
        if playing {
            _ = owner.tick()
            frameTime += delta
            if cycle.advance(policy, seconds: delta, active: canAdvance) {
                step(1, random: policy.shuffle, automatic: true)
                return
            }
            if now + 0.002 < deadline { return }
        }
        guard !busy else {
            #if DEBUG
            drops += 1
            #endif
            return
        }
        if worker == nil {
            worker = VisualWorker(engine: engine) { [weak self] child in self?.failedWorker(child) }
        }
        guard let worker else { return }
        busy = true
        inFlight = selected
        let ticket = generation.value
        let ms = playing ? min(1000, max(1, Int((frameTime * 1000).rounded()))) : 0
        frameTime = 0
        let fps = engine == .goom ? controls.goom.frameRate :
            (sharp && size.bytes > 1280 * 720 * 4 ? (size.bytes > 1920 * 1080 * 4 ? 15 : 30) : 60)
        deadline = fps == 60 ? 0 : now + 1 / Double(fps)
        worker.render(size: size, preset: selected, reload: reload, trigger: commands.take(), elapsed: ms,
                      goom: controls.goom, sound: playing ? snapshot : .silence) { [weak self, weak worker] reply in
            guard let self, let worker, self.worker === worker else { return }
            self.busy = false
            switch reply {
            case .noGL: self.failedWorker(worker, gl: true); return
            case .pressure where self.sharp, .timedOut where self.sharp:
                self.reduceResolution()
                return
            case .timedOut:
                #if DEBUG
                self.timeouts += 1
                #endif
                self.failedWorker(worker)
                return
            case .failed, .pressure: self.failedWorker(worker); return
            default: break
            }
            self.inFlight = nil
            guard self.generation.accepts(ticket), self.reference?.active == true else {
                self.scheduleUpdate()
                return
            }
            switch reply {
            case .image(let frame):
                #if DEBUG
                Measure.shared.frame(self)
                #endif
                self.picture = frame
                for view in self.screens.allObjects where view.active { view.display(frame) }
                self.confirm()
                self.still = !self.commands.isEmpty
                if self.still { self.scheduleUpdate() }
                self.reload = false
                if self.sharp {
                    self.slowFrames = CACurrentMediaTime() - now > 0.15 ? self.slowFrames + 1 : 0
                    if self.slowFrames >= 3 { self.reduceResolution() }
                }
                #if DEBUG
                self.frames += 1
                let lag = CACurrentMediaTime() - now
                self.latency += lag
                self.worst = max(self.worst, lag)
                #endif
            case .unavailable: self.reject(L("Preset unavailable"))
            case .rejected: self.reject(L("Preset rejected"))
            default: break
            }
        }
    }
}
