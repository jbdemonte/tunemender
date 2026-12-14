#if DEBUG
import AppKit
import Combine
import QuartzCore
import TuneMenderCore

/// For checks while developing: `TUNEMENDER_DO="listen:Night;wait:1;q.remove:1;undo;print"` plays those
/// gestures one after the other, without the pointer, and `print` writes what the app holds to the
/// standard output. Not in a release build.
@MainActor
enum DebugScript {
    static let sceneSettings = PassthroughSubject<(String, String), Never>()

    /// What a check writes for a switch: 1 or 0, and the words that mean the same.
    private static func flag(_ text: String) -> Bool? {
        switch text.lowercased() {
        case "1", "true", "on": return true
        case "0", "false", "off": return false
        default: return nil
        }
    }

    static func run(_ script: String, model: AppModel) async {
        if !script.hasPrefix("vis.") {
            for _ in 0..<60 where model.library.albums.count < 2 { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        // A drive that would not open, or an album that was not found: no later step confirms anything.
        var driveFailed = false
        // The question drive.delete asked: confirm answers that one only, never an older one.
        var expected: Confirmation.ID?
        /// A drive step ran: from then on, confirm answers only the question drive.delete asked.
        var driveSteps = false
        /// What the last drive.open opened: drive.delete works only on that very drive, still open.
        var opened: (path: String, drive: DriveStamp?)?
        /// Still the drive drive.open opened: another one put in its place (and opened by itself) is not the
        /// one the script is about.
        func stillOpened() -> Bool {
            guard let opened, model.source?.standardizedFileURL.path == opened.path,
                  model.driveStamp(for: model.source) == opened.drive, opened.drive.map({ model.isCurrent($0) }) ?? true else { return false }
            return true
        }
        for step in script.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            let name = parts[0], value = parts.count > 1 ? parts[1] : ""
            let numbers = value.split(separator: ",").compactMap { Int($0) }
            let player = model.player, lists = model.playlists
            func album(_ title: String) -> LibraryAlbum? { model.library.albums.first { $0.title.localizedCaseInsensitiveContains(title) } }
            switch name {
            case "booth.open":
                let began = CFAbsoluteTimeGetCurrent()
                model.booth.open()
                print("DO booth.open took \(String(format: "%.0f", (CFAbsoluteTimeGetCurrent() - began) * 1000)) ms")
            case "booth.x":
                if let x = Int(value), (0...100).contains(x) { model.booth.takeCrossfader(Float(x) / 100) }
            case "player.volume":
                if let volume = Int(value), (0...100).contains(volume) { player.volume = Float(volume) / 100 }
            case "booth.fader":
                // "booth.fader:0,25": the fader of a deck (0 is A), in hundredths.
                if numbers.count == 2, model.booth.decks.indices.contains(numbers[0]) { model.booth.decks[numbers[0]].fader = Float(numbers[1]) / 100 }
            case "booth.loop":
                // Both decks play round a loop, for as long as a measure lasts.
                for deck in model.booth.decks where deck.track != nil { deck.seek(to: 2); deck.play(); if deck.loop == nil { deck.toggleLoop() } }
            case "booth.seek":
                // "booth.seek:0,2": a deck (0 is A) is put at a place, in seconds.
                if numbers.count == 2, model.booth.decks.indices.contains(numbers[0]) { model.booth.decks[numbers[0]].seek(to: Double(numbers[1])) }
            case "booth.hand":
                // "booth.hand:0,-200": a hand on the track of a deck for half a second, at a speed in hundredths.
                if numbers.count == 2, model.booth.decks.indices.contains(numbers[0]) {
                    model.booth.engine.scratch(numbers[0], touching: true, speed: Double(numbers[1]) / 100)
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    model.booth.engine.scratch(numbers[0], touching: false)
                }
            case "booth.drag", "booth.swipe":
                // "booth.drag:900,170,1300,170": the mouse pressed at a point of the largest window, counted from its
                // top left, and dragged to another; "booth.swipe:900,170,400": two fingers sideways at a point.
                // Events are put in the queue of the app: the pointer of the Mac does not move.
                guard numbers.count >= 3, let window = NSApp.windows.filter(\.isVisible).max(by: { $0.frame.width < $1.frame.width }) else { break }
                let height = window.contentView?.bounds.height ?? window.frame.height
                func at(_ x: Int, _ y: Int) -> NSPoint { NSPoint(x: CGFloat(x), y: height - CGFloat(y)) }
                func mouse(_ type: NSEvent.EventType, _ point: NSPoint) {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                        window.sendEvent(event)
                    }
                }
                if name == "booth.drag", numbers.count == 4 {
                    mouse(.leftMouseDown, at(numbers[0], numbers[1]))
                    for step in 1...20 {
                        try? await Task.sleep(nanoseconds: 25_000_000)
                        mouse(.leftMouseDragged, at(numbers[0] + (numbers[2] - numbers[0]) * step / 20, numbers[1] + (numbers[3] - numbers[1]) * step / 20))
                    }
                    try? await Task.sleep(nanoseconds: 25_000_000)
                    mouse(.leftMouseUp, at(numbers[2], numbers[3]))
                } else if name == "booth.swipe" {
                    let place = window.convertPoint(toScreen: at(numbers[0], numbers[1]))
                    let top = NSScreen.screens.first?.frame.height ?? 0
                    for _ in 0..<20 {
                        if let made = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(numbers[2] / 20), wheel3: 0) {
                            made.location = CGPoint(x: place.x, y: top - place.y)
                            made.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                            if let event = NSEvent(cgEvent: made) { window.sendEvent(event) }
                        }
                        try? await Task.sleep(nanoseconds: 25_000_000)
                    }
                }
            case "booth.cue":
                // "booth.cue:0": Cue pressed and let go on a deck.
                if let deck = numbers.first, model.booth.decks.indices.contains(deck) { model.booth.decks[deck].cueDown(); model.booth.decks[deck].cueUp() }
            case "booth.play":
                if let deck = numbers.first, model.booth.decks.indices.contains(deck) { model.booth.decks[deck].toggle() }
            case "booth.back": model.booth.backToPlayer()
            case "booth.hide": model.booth.shown = false
            case "booth.route":
                // "booth.route:0,1,0": deck A to the headphones (pfl 1) and out of the room (room 0).
                if numbers.count == 3, model.booth.decks.indices.contains(numbers[0]) {
                    let deck = model.booth.decks[numbers[0]]
                    deck.pfl = numbers[1] != 0; deck.room = numbers[2] != 0
                }
                print("DO booth.route phones \(model.booth.phonesOn) split \(model.booth.audio.splitInEffect) " + model.booth.decks.map { "\($0.letter) pfl \($0.pfl) room \($0.room) open \($0.open)" }.joined(separator: " | "))
            case "booth.print":
                print("DO room playerSound \(model.booth.usesPlayerSound) split \(model.booth.audio.splitInEffect) headphones \(model.booth.audio.phonesRunning) crossfader \(model.booth.mix.crossfader) master \(model.booth.mix.master) even \(model.booth.evenLevel)")
                print("DO booth " + model.booth.decks.map { "\($0.letter) \($0.title) playing \($0.playing) fader \($0.fader) at \(String(format: "%.2f", $0.status.position))" }.joined(separator: " | ") + " player \(player.isPlaying)")
            case "wait": try? await Task.sleep(nanoseconds: UInt64((Double(value) ?? 1) * 1_000_000_000))
            case "listen": if let found = album(value) { player.play(in: found, cover: model.library.image(found.coverHash)) }
            case "pause": if player.isPlaying { player.toggle() }
            case "play": if !player.isPlaying { player.toggle() }
            case "lib.refresh": model.library.refresh()
            case "lib.print": print("DO lib " + model.library.albums.map { "\($0.title)(\($0.tracks.count))" }.joined(separator: ", ") + " decoder \(RetroMusic.decoder?.path ?? "-")")
            case "volumes.print": print("DO volumes \(model.volumes.map(\.url.path).joined(separator: " | "))")
            case "now.print": print("DO now “\(player.current?.title ?? "-")” \(String(format: "%.1f", player.currentTime))/\(String(format: "%.1f", player.duration)) playing \(player.isPlaying) index \(player.index) current \(player.lineup.currentID.flatMap { player.lineup.ids.firstIndex(of: $0) }.map(String.init) ?? "-") of \(player.queue.count): \(player.queue.map(\.title).joined(separator: " | "))")
            case "resume.print": print("DO resume " + player.debugResume)
            case "q.remove": if let first = numbers.first { player.remove(at: first, byHand: true) }
            case "q.clear": player.clearRest()
            case "q.move": if numbers.count == 2 { player.move(from: numbers[0], to: numbers[1], byHand: true) }
            case "q.next": if let found = album(value) { player.playNext(found.tracks) }
            case "q.add": if let found = album(value) { player.enqueue(found.tracks) }
            case "q.jump": if let first = numbers.first { player.jump(to: first) }
            case "stop": player.stop()
            case "sleep":
                // "sleep:15", "sleep:track", "sleep:off".
                switch value.lowercased() {
                case "off", "cancel", "": player.setSleep(nil)
                case "track", "end", "endoftrack": player.setSleep(.endOfTrack)
                case "queue", "endofqueue": player.setSleep(.endOfQueue)
                default:
                    if let minutes = Int(value) { player.setSleep(.minutes(minutes)) } else { print("DO unknown step \(step)") }
                }
            case "sleep.print":
                if let sleep = player.sleep {
                    let now = Date()
                    let left = sleep.remaining(at: now).map { String(format: "%.1f", $0) } ?? "-"
                    print("DO sleep \(sleep.choice) left \(left) fade \(String(format: "%.2f", sleep.fade(at: now))) label \(sleep.label(at: now) ?? "-") stopafter \(player.stopsAfterTrack ? 1 : 0)")
                } else {
                    print("DO sleep none stopafter \(player.stopsAfterTrack ? 1 : 0)")
                }
            case "stopafter":
                if let flag = DebugScript.flag(value) { player.stopsAfterTrack = flag }
            case "loop.mark": player.markLoop()
            case "loop.print":
                let a = player.loop.start.map { String(format: "%.2f", $0) } ?? "-"
                let b = player.loop.end.map { String(format: "%.2f", $0) } ?? "-"
                print("DO loop \(a) \(b) at \(String(format: "%.2f", player.currentTime))")
            case "unplug": player.outputWentAway()
            case "dock.print": print("DO dock " + (NSApp.dockTile.contentView == nil ? "none" : "cover"))
            case "undo": model.undo.undo()
            case "redo": model.undo.redo()
            case "pl.new": lists.create(with: model.library.albums.flatMap(\.tracks), named: value.isEmpty ? "Test" : value)
            case "pl.open": lists.open = lists.all.first { $0.name == value }?.id
            case "pl.rm": if let list = lists.all.last, let first = numbers.first, list.entries.indices.contains(first) { lists.remove(list.entries[first].id, from: list.id) }
            case "pl.move": if let list = lists.all.last, numbers.count == 2 { lists.move(in: list.id, from: numbers[0], to: numbers[1]) }
            case "pl.rename": if let list = lists.all.last { lists.rename(list.id, to: value) }
            case "pl.del": if let list = lists.all.last { lists.delete(list.id) }
            // As the button does: refused when the drive it is about changed.
            case "confirm":
                // Never after a drive that would not open: what is confirmed would be about another one.
                if driveFailed { print("DO confirm refused: an earlier drive step failed"); break }
                if driveSteps, expected == nil || model.confirmation?.id != expected { print("DO confirm refused: not the question asked"); break }
                if let asked = model.confirmation { model.confirm(asked, typed: nil) }; print("DO confirm message “\(model.message ?? "")”")
                expected = nil
            case "drive.open":
                let wanted = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL
                driveSteps = true
                // The deletion the script asked before is about the drive as it was: never confirmed after
                // this. Any other question is left as it is (a transfer may be waiting on it).
                if let expected, model.confirmation?.id == expected { model.confirmation = nil }
                expected = nil
                // Opened only when the app says it accepted it: the same folder already open is no proof.
                driveFailed = !model.open(wanted) || model.source?.standardizedFileURL.path != wanted.path
                opened = driveFailed ? nil : (wanted.path, model.driveStamp(for: wanted))
                print("DO drive.open \(model.source?.path ?? "-")\(driveFailed ? " FAILED" : "")")
            case "drive.delete":
                // Exactly one album of that name, or nothing is asked: a typo must never pick another album.
                let matching = model.albums.filter { $0.displayName == value }
                driveSteps = true
                if !stillOpened() { driveFailed = true }
                // A question already asked (an eject, a transfer waiting) is never replaced by this one.
                if model.confirmation != nil { driveFailed = true }
                let before = model.confirmation?.id
                if !driveFailed, matching.count == 1 { model.delete(matching[0]) }
                // Only a question just asked is the one to confirm (a job running refuses to ask).
                if let asked = model.confirmation?.id, asked != before, !driveFailed, matching.count == 1 { expected = asked } else { expected = nil; driveFailed = true }
                print("DO drive.delete \(matching.count) matching, asked \(model.confirmation?.title ?? "-") stamped \(model.confirmation?.drive.map { "\($0.path) \($0.identity ?? "-")" } ?? "-")")
            // As the button does, without the script's check of which drive is open now (a drive opened by itself
            // in place of the one drive.open opened is the app's alone to guard). A drive step that failed is
            // never forgotten: nothing is asked after it. The question asked is the one confirm will answer.
            case "drive.delete!":
                driveSteps = true
                let matching = model.albums.filter { $0.displayName == value }
                let before = model.confirmation?.id
                if !driveFailed, model.confirmation == nil, matching.count == 1 { model.delete(matching[0]) }
                if !driveFailed, let asked = model.confirmation?.id, asked != before { expected = asked } else { expected = nil }
                print("DO drive.delete! \(matching.count) matching, asked \(model.confirmation?.title ?? "-") stamped \(model.confirmation?.drive.map { "\($0.path) \($0.identity ?? "-") #\($0.departures)" } ?? "-")")
            case "drive.profile":
                // "drive.profile:<name>": the drive drive.open opened, still open, is given that player, as its
                // question would. Nothing after a drive step that failed.
                driveSteps = true
                if !driveFailed, stillOpened(), let source = model.source,
                   let profile = (model.profiles + [.plainCopy]).first(where: { $0.name.localizedCaseInsensitiveContains(value) }) {
                    let done = model.chooseProfile(profile, for: source, drive: model.sourceDrive)
                    if done { model.profileQuestion = nil } else { driveFailed = true }
                    print("DO drive.profile \(profile.name) \(done) renames \(profile.renamesFiles)")
                } else { driveFailed = true; print("DO drive.profile refused") }
            case "send":
                // "send:<end of a folder>": the album of the collection whose folder ends so goes to the drive
                // drive.open opened, still open. Nothing after a drive step that failed.
                driveSteps = true
                let found = model.library.albums.filter { $0.root.hasSuffix(value) }
                if !driveFailed, stillOpened(), found.count == 1, let place = model.destinations.first(where: \.isOpen) {
                    model.library.send([found[0].id], to: place)
                    print("DO send \(found[0].title) (\(found[0].tracks.count))")
                } else { driveFailed = true; print("DO send refused, \(found.count) matching") }
            case "transfer.stop": model.stopTransfer(); print("DO transfer.stop asked \(model.confirmation?.title ?? "-")")
            // As the stop question's own button: what waits is given up.
            case "transfer.cancel": model.cancelTransfer(); print("DO transfer.cancel")
            case "transfer.print":
                print("DO transfer active \(model.transfer.isActive) current \(model.transfer.current?.title ?? "-") waiting \(model.transfer.pending.count) asked \(model.confirmation?.title ?? "-") said \(model.toasts.last.map { $0.title + " " + $0.message } ?? "-") report \(model.report.map { $0.title + ": " + $0.lines.joined(separator: " | ") } ?? "-")")
            case "cancel":
                // The question at hand dismissed as its Cancel button does.
                if let asked = model.confirmation { model.confirmation = nil; asked.cancelAction?() }
                print("DO cancel, now asked \(model.confirmation?.title ?? "-")")
            case "drive.tags":
                // "drive.tags:<end of a folder>=<album name>": the album of the open drive whose folder ends so is
                // given that name, asked as its button does; a later "confirm" answers that question only.
                // Exactly one album whose folder ends so, no question already asked, and a question just asked:
                // or nothing is confirmed after it.
                driveSteps = true
                let parts = value.components(separatedBy: "=")
                let matching = parts.count == 2 && !parts[0].isEmpty ? model.albums.filter { $0.folder.path.hasSuffix("/" + parts[0]) } : []
                if !stillOpened() || model.confirmation != nil || matching.count != 1 { driveFailed = true }
                let before = model.confirmation?.id
                if !driveFailed { model.saveTags(AlbumEdit(album: parts[1]), for: matching[0]) }
                if !driveFailed, let asked = model.confirmation?.id, asked != before { expected = asked } else { expected = nil; driveFailed = true }
                print("DO drive.tags \(matching.count) matching, asked \(model.confirmation?.title ?? "-")")
            case "drive.fix":
                // "drive.fix:<end of a folder>": the album of the open drive whose folder ends so is fixed, asked
                // as its button does, with the same guards as drive.tags.
                driveSteps = true
                let matching = value.isEmpty ? [] : model.albums.filter { $0.folder.path.hasSuffix("/" + value) }
                if !stillOpened() || model.confirmation != nil || matching.count != 1 { driveFailed = true }
                let before = model.confirmation?.id
                if !driveFailed { model.fix(matching[0]) }
                if !driveFailed, let asked = model.confirmation?.id, asked != before { expected = asked } else { expected = nil; driveFailed = true }
                print("DO drive.fix \(matching.count) matching, asked \(model.confirmation?.title ?? "-") \(model.message ?? "")")
            case "drive.refresh":
                // As the "Refresh" button does.
                driveSteps = true
                model.refreshDrive()
                print("DO drive.refresh")
            // As the progress window's Stop button does.
            case "job.stop": model.cancel(); print("DO job.stop")
            case "drive.chosen":
                // The albums of the open drive, and the titles typed for them.
                driveSteps = true
                print("DO drive chosen \(model.albums.count) albums: " + model.albums.compactMap { album in
                    model.chosenTitles[album.folder].map { "\(album.folder.lastPathComponent)=\($0)" }
                }.sorted().joined(separator: ", "))
            case "drive.choose":
                // "drive.choose:<end of a folder>=<title>": a title typed for that album, not saved.
                driveSteps = true
                let parts = value.components(separatedBy: "=")
                let matching = parts.count == 2 && !parts[0].isEmpty ? model.albums.filter { $0.folder.path.hasSuffix("/" + parts[0]) } : []
                if matching.count == 1 { model.chosenTitles[matching[0].folder] = parts[1] }
                print("DO drive.choose \(matching.count) matching")
            case "drive.albums":
                driveSteps = true
                print("DO drive albums " + model.albums.map { album in
                    "\(album.folder.lastPathComponent)(\(album.tracks.count))" + (model.chosenTitles[album.folder].map { "[\($0)]" } ?? "")
                }.sorted().joined(separator: ", "))
            case "drive.print": driveSteps = true; print("DO drive source \(model.source?.path ?? "-") albums \(model.albums.count) asked \(model.confirmation?.title ?? "-") volumes \(model.volumes.map { "\($0.url.path)=\($0.identity ?? "-")" }.joined(separator: " | "))")
            case "fav.rm": if let first = numbers.first, lists.listening.favorites.indices.contains(first) { lists.remove(lists.listening.favorites[first].id, from: Listening.favoritesID) }
            case "m3u.export": if let list = lists.playlist(lists.open) ?? lists.all.last { lists.export(list, to: URL(fileURLWithPath: value)) }
            case "m3u.import": lists.importList(from: URL(fileURLWithPath: value))
            case "fav.open": lists.open = Listening.favoritesID
            case "seek": player.seek(to: Double(value) ?? 0)
            case "vis.media":
                guard ProcessInfo.processInfo.environment["TUNEMENDER_DATA"] != nil else { break }
                let passed = await MovieWindow.checkPlayback(folder: URL(fileURLWithPath: value), player: player)
                player.stop()
                exit(passed ? 0 : 1)
            case "vis.studio": player.visual.flyingPlayer?.modules.show(.studio, flag(value) ?? true)
            case "vis.print":
                print("DO vis \(player.visual.external.metrics) time=\(CACurrentMediaTime())")
                fflush(stdout)
            case "vis.engine":
                if let engine = VisualEngine.allCases.first(where: { String(describing: $0) == value }) {
                    player.visual.external.choose(engine)
                }
            case "vis.preset":
                let external = player.visual.external
                if let item = external.catalogues[external.engine]?.first(where: { $0.id == value }) {
                    external.choose(item.engine, preset: item)
                }
            case "vis.next": player.visual.step(1)
            case "vis.large": player.visual.expanded = flag(value) ?? true
            case "vis.stage": player.visual.setStage(flag(value) ?? true, windowed: true)
            case "vis.picker": player.visual.picker = flag(value) ?? true
            case "vis.panel":
                let visual = player.visual
                if value == "booth", let screen = visual.screenNames.first {
                    visual.newPanel(onScreen: screen.id, full: false)
                } else if value == "close" { visual.closePanels() }
                else {
                    visual.newPanel()
                    if value == "fixed", let last = visual.panels.last { visual.setMode(last.id, .fixed) }
                }
            case "vis.mini":
                if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
                    if flag(value) == true { window.miniaturize(nil) } else { window.deminiaturize(nil) }
                }
            case "panel.new": player.visual.newPanel(); print("DO panel.new \(player.visual.panels.count)")
            case "panel.pick": player.visual.showPanelPicker(value == "0" ? nil : player.visual.panels.first?.id); print("DO panel.pick")
            case "panel.size":
                // "panel.size:240,135": the first panel's window at that size (its top left kept).
                let numbers = value.split(separator: ",").compactMap { Double($0) }
                if numbers.count == 2, let id = player.visual.panels.first?.id, let window = player.visual.panelWindows[id] {
                    window.setFrame(CGRect(x: window.frame.minX, y: window.frame.maxY - numbers[1], width: numbers[0], height: numbers[1]), display: true)
                    print("DO panel.size \(window.frame.size)")
                }
            case "panel.hit":
                // What a click would reach in the first panel: its bottom right corner (the grip) and the middle of its top
                // (the header that moves it), in the window as it is now.
                if let id = player.visual.panels.first?.id, let window = player.visual.panelWindows[id], let content = window.contentView {
                    content.layoutSubtreeIfNeeded()
                    func reached(_ point: CGPoint) -> String {
                        // hitTest takes a point in the coordinates of the view's superview.
                        guard let frame = content.superview, let hit = content.hitTest(frame.convert(point, from: nil)) else { return "nothing" }
                        var names: [String] = [], view: NSView? = hit
                        while let here = view, names.count < 3 { names.append(String(String(describing: type(of: here)).prefix(40))); view = here.superview }
                        return names.joined(separator: "<")
                    }
                    let size = content.bounds.size
                    print("DO panel.hit \(size) corner \(reached(CGPoint(x: size.width - 8, y: 8))) header \(reached(CGPoint(x: size.width / 2, y: size.height - 6)))")
                }
            case "panel.grip":
                // "panel.grip:200,100": the corner of the first panel's list dragged that far right and down.
                let numbers = value.split(separator: ",").compactMap { Double($0) }
                func grips(_ view: NSView) -> [NSView] { (view is WindowGrip.Grip ? [view] : []) + view.subviews.flatMap(grips) }
                if numbers.count == 2, let id = player.visual.panels.first?.id, let window = player.visual.panelWindows[id],
                   let content = window.contentView, let grip = grips(content).first {
                    let start = grip.convert(CGPoint(x: grip.bounds.midX, y: grip.bounds.midY), to: nil)
                    func send(_ type: NSEvent.EventType, _ screen: CGPoint) {
                        let point = window.convertPoint(fromScreen: screen)
                        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                        switch type {
                        case .leftMouseDown: grip.mouseDown(with: event)
                        case .leftMouseDragged: grip.mouseDragged(with: event)
                        default: grip.mouseUp(with: event)
                        }
                    }
                    let origin = window.convertPoint(toScreen: start)
                    let before = window.frame
                    send(.leftMouseDown, origin)
                    for step in 1...5 { send(.leftMouseDragged, CGPoint(x: origin.x + numbers[0] * Double(step) / 5, y: origin.y - numbers[1] * Double(step) / 5)) }
                    send(.leftMouseUp, CGPoint(x: origin.x + numbers[0], y: origin.y - numbers[1]))
                    print("DO panel.grip \(before) -> \(window.frame) saved \(player.visual.panels.first?.frame ?? .zero)")
                } else { print("DO panel.grip none") }
            case "panel.snap":
                // "panel.snap:flying-queue=/path.png": a panel's layers rendered off screen, rows and all.
                let pair = value.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2, let panel = NSApp.windows.first(where: { $0.identifier?.rawValue == pair[0] }),
                   let view = panel.contentView, let layer = view.layer {
                    // An occluded window (a locked screen) skips its display cycles: draw what waits.
                    view.displayIfNeeded()
                    print("DO panel \(pair[0]) \(panel.frame) visible \(panel.isVisible)")
                    let width = Int(view.bounds.width), height = Int(view.bounds.height)
                    if width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                        if view.isFlipped { context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1) }
                        layer.render(in: context)
                        if let image = context.makeImage() {
                            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pair[1]))
                        }
                    }
                } else { print("DO panel \(pair.first ?? "-") none") }
            case "classic.seen": ClassicMainView.assumeSeen = value != "0"
            case "classic.key":
                // "classic.key:flying-reader=48" (",shift" for Shift): a key handed to the focus of a
                // Classic window, as the controller hands it when the window has the keys.
                let pair = value.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2, let window = NSApp.windows.first(where: { $0.identifier?.rawValue == pair[0] }),
                   let view = window.contentView as? ClassicKeyboardFocus {
                    ClassicMainView.assumeKey = true
                    let parts = pair[1].split(separator: ",")
                    let code = UInt16(parts.first ?? "") ?? 0
                    let flags: NSEvent.ModifierFlags = parts.contains("shift") ? .shift : []
                    let characters = code == 49 ? " " : code == 48 ? "\t" : ""
                    if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                    characters: characters, charactersIgnoringModifiers: characters,
                                                    isARepeat: false, keyCode: code) {
                        print("DO key \(pair[0]) \(code) used \(view.handleFocusKey(event)) key \(window.isKeyWindow)")
                    }
                } else { print("DO key \(pair.first ?? "-") none") }
            case "classic.menu":
                // "classic.menu:remove=removeSelected" opens that menu of the playlist window in
                // click mode, the item highlighted, so a screenless run can snapshot it with
                // "panel.snap:flying-queue=/path.png"; "classic.menu:close" closes it again.
                if value == "close" {
                    if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "flying-queue" }),
                       let view = window.contentView as? ClassicPlaylistView {
                        view.debugCloseMenu()
                        print("DO classic.menu closed")
                    } else { print("DO classic.menu none") }
                } else {
                    let pair = value.split(separator: "=", maxSplits: 1).map(String.init)
                    if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "flying-queue" }),
                       let view = window.contentView as? ClassicPlaylistView {
                        let name = pair.first ?? ""
                        let item = pair.count > 1 ? pair[1] : nil
                        let opened = view.debugOpenMenu(named: name, item: item)
                        print("DO classic.menu \(name)\(item.map { "=\($0)" } ?? "") opened \(opened)")
                    } else { print("DO classic.menu none") }
                }
            case "classic.addfolder":
                // "classic.addfolder:/path": what the playlist's "Add a folder" does with that folder.
                let model = player.visual.flyingPlayer?.model
                let folder = URL(fileURLWithPath: value)
                let files = await Task.detached { OpenedBatch.withFolderContents([folder]) }.value
                print("DO classic.addfolder \(files.urls.map(\.lastPathComponent).joined(separator: " | "))")
                if let model { model.receive(await OpenedBatch.expand(files), startsPlaying: false) }
            case "classic.settings":
                // "classic.settings:1": the settings window on the page of the Classic skins;
                // "classic.settings:size" scrolls to the size gauge.
                player.visual.classicSettingsAnchor = value == "size" ? "classic-size" : "classic-skins"
                player.visual.openClassicSettings()
                print("DO classic.settings")
            case "classic.scale":
                // "classic.scale:2.5": the size the Classic pictures are drawn at; Visual snaps
                // anything else to the nearest of the eight values.
                if let scale = Double(value) { player.visual.classicScale = scale }
                print("DO classic.scale \(player.visual.classicScale)")
            case "classic.hd":
                // "classic.hd:0|1": the HD pictures switch.
                if let hd = DebugScript.flag(value) { player.visual.classicHD = hd }
                print("DO classic.hd \(player.visual.classicHD ? 1 : 0)")
            case "classic.options":
                (player.visual.flyingPlayer?.reader.contentView as? ClassicMainView)?.showOptionsMenu()
            case "classic.drop":
                let urls = value.components(separatedBy: "|").map { URL(fileURLWithPath: $0) }
                let accepted = player.visual.flyingPlayer?.acceptSkinDrop(urls) ?? false
                print("DO classic.drop \(accepted)")
            case "classic.picker":
                let visual = player.visual
                if value == "open" { visual.flyingPlayer?.showSkinPicker() }
                if value == "close" { visual.flyingPlayer?.skinPicker?.close() }
                print("DO classic.picker open=\(visual.classicPickerOpen) selected=\(visual.classicSkin) ticket=\(visual.classicLoad) answered=\(visual.classicLoadAnswered)")
                if value == "print" {
                    for tile in visual.skinTiles {
                        print("DO classic.picker tile \(tile.id) \(tile.name)")
                    }
                }
            case "classic.rename":
                let pair = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if pair.count == 2 {
                    let error = player.visual.renameClassicSkin(String(pair[0]), to: String(pair[1]))
                    print("DO classic.rename \(error ?? "ok")")
                }
            case "classic.import":
                // "classic.import:/path.wsz" or an unpacked folder: imported away from the main
                // actor, selected as the skin in use, and waited for until it is read; its
                // report's lines follow. The skin's status when it was read, "unreadable" and the
                // problem when the read failed, "replaced" when another choice came before its
                // answer (nothing of that other skin is said), "timeout" after 30 seconds.
                let visual = player.visual
                let url = URL(fileURLWithPath: value)
                let outcome = await withCheckedContinuation { continuation in
                    visual.importClassicSkins([url], mode: .debug, completion: { result in
                        continuation.resume(returning: result)
                    })
                }
                switch outcome {
                case .success(let imported):
                    let ticket = imported.ticket
                    var waited = 0.0
                    while visual.classicLoad == ticket, visual.classicLoadAnswered < ticket, waited < 30 {
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        waited += 0.05
                    }
                    let outcome: String
                    if visual.classicLoad != ticket {
                        outcome = "replaced"
                    } else if visual.classicLoadAnswered < ticket {
                        outcome = "timeout"
                    } else if visual.loadedClassicID == imported.id {
                        outcome = imported.report.status.rawValue
                    } else {
                        outcome = "unreadable \(visual.classicProblem ?? "-")"
                    }
                    print("DO classic.import \(imported.id) \(outcome)")
                    for line in imported.report.lines {
                        print("DO classic.import line \(line.shownText)")
                    }
                case .failure(let error):
                    print("DO classic.import error \(classicSkinImportMessage(error))")
                }
            case "classic.hd.wait":
                // "classic.hd.wait:<seconds>": waits until no preparation is running and the last
                // result is published, or the time is up. A cancelled request is forgotten at
                // once, its task is not: a preparation held by the probe keeps the wait from ever
                // being ready.
                let seconds = Double(value) ?? 0
                let began = CFAbsoluteTimeGetCurrent()
                while CFAbsoluteTimeGetCurrent() - began < seconds {
                    if !player.visual.classicHDState.preparing, player.visual.classicHDTasksAlive == 0 { break }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                let ready = !player.visual.classicHDState.preparing && player.visual.classicHDTasksAlive == 0
                print("DO classic.hd.wait \(ready ? "ready" : "timeout")")
            case "classic.density":
                // "classic.density:<c>|auto": the composed density forced through the budget (1 to
                // 8), or the automatic choice again; the density is asked again at once, so the
                // three windows are drawn again in the new mode.
                if value == "auto" {
                    player.visual.flyingPlayer?.classicForcedDensity = nil
                    player.visual.flyingPlayer?.classicDensityChanged()
                    print("DO classic.density auto")
                } else if let forced = Int(value) {
                    let clamped = min(8, max(1, forced))
                    player.visual.flyingPlayer?.classicForcedDensity = clamped
                    player.visual.flyingPlayer?.classicDensityChanged()
                    print("DO classic.density \(clamped)")
                } else {
                    print("DO unknown step \(step)")
                }
            case "classic.tiles":
                // "classic.tiles:0|1": the HD picture as one whole image (0) instead of tiles (1,
                // the default); the three windows are drawn again in the new mode at once.
                if let tiles = DebugScript.flag(value) { player.visual.flyingPlayer?.classicTiles = tiles }
                print("DO classic.tiles \(player.visual.flyingPlayer?.classicTiles == true ? 1 : 0)")
            case "classic.verify":
                // Every tile surface of the Classic windows against its pixels composed afresh:
                // partial renewals must leave the same bytes as whole ones (B2).
                for surface in ClassicHDSurface.alive {
                    let result = surface.verifyTiles()
                    print("DO classic.verify \(surface.windowName) tiles=\(result.checked) differing=\(result.differing) bytes=\(result.bytes) unreadable=\(result.unreadable)")
                }
            case "classic.freeze":
                // "classic.freeze:1|0": the Classic clocks stopped (1) — the ticker back at its
                // first step — or running again (0), so two runs give the same picture.
                if let frozen = DebugScript.flag(value) { player.visual.flyingPlayer?.classicFrozen = frozen }
                print("DO classic.freeze \(player.visual.flyingPlayer?.classicFrozen == true ? 1 : 0)")
            case "classic.density.print":
                // What the windows draw with: the ask, the composed density, the shown density,
                // the budget, the switch, the prepared bytes, and every sheet's choice with its
                // failures.
                let state = player.visual.classicHDState
                let playlistHD = (player.visual.flyingPlayer?.queue.contentView as? ClassicPlaylistView)?.frameInHD
                print("DO classic.density asked=\(state.wanted.asked) wanted=\(state.wanted.composed) shown=\(state.shown) budget=\(state.wanted.budgetLimited ? 1 : 0) hd=\(player.visual.classicHD ? "on" : "off") prepared=\(state.preparedBytes) playlist=\(playlistHD.map { $0 ? "c" : "1" } ?? "-")")
                // One line per choice, its failures at the end of it.
                for choice in state.choices {
                    let name = choice.sheet.fileName
                    let used = choice.used.map { "\($0.density) \($0.path)" } ?? "none"
                    let failures = choice.failures.isEmpty ? "" : " failures=\(choice.failures.count)" +
                        choice.failures.map { " \($0.path)@\($0.density): \($0.detail)" }.joined()
                    print("DO classic.density \(name) used \(used)\(failures)")
                }
            case "classic.hd.hold", "classic.hd.release":
                // The probe's gates (B4): "classic.hd.hold:start|end|off" holds the preparations
                // reaching that gate from now on ("off" lets every held one go);
                // "classic.hd.release" lets the oldest held one go and prints its serial.
                if name == "classic.hd.hold" {
                    switch value.lowercased() {
                    case "start":
                        ClassicHDProbe.shared.hold(.start)
                        print("DO classic.hd.hold start")
                    case "end":
                        ClassicHDProbe.shared.hold(.end)
                        print("DO classic.hd.hold end")
                    case "off":
                        ClassicHDProbe.shared.hold(nil)
                        print("DO classic.hd.hold off")
                    default:
                        print("DO unknown step \(step)")
                    }
                } else {
                    let serial = ClassicHDProbe.shared.releaseNext()
                    print("DO classic.hd.release \(serial.map(String.init) ?? "none")")
                }
            case "classic.hd.log":
                // One line per event the probe recorded, then the most preparations ever past the
                // start gate at once (it must stay at most 1), those running now and the serials
                // held.
                let report = ClassicHDProbe.shared.report()
                for event in report.events {
                    print("DO classic.hd.log \(event.serial) \(event.what) \(String(format: "%.3f", event.time))")
                }
                print("DO classic.hd.log most=\(report.mostRunning) running=\(report.running) held=\(report.held.map(String.init).joined(separator: ","))")
            case "classic.drag":
                // "classic.drag:flying-reader=150,62,110,62,2": the mouse pressed at a point of a Classic
                // window, in skin pixels from its top left, dragged to another in 40 steps over that many
                // seconds, then released. It runs on its own: the script goes on during the drag (to
                // publish HD in the middle of it). The pointer of the Mac does not move.
                let pair = value.split(separator: "=", maxSplits: 1).map(String.init)
                let numbers = pair.count == 2 ? pair[1].split(separator: ",").compactMap { Double($0) } : []
                guard numbers.count == 5, numbers[4].isFinite, numbers[4] >= 0, numbers[4] <= 600,
                      let window = NSApp.windows.first(where: { $0.identifier?.rawValue == pair[0] }),
                      let view = window.contentView else { print("DO classic.drag none"); break }
                let scale = Double(player.visual.flyingPlayer?.classicDrawnScale() ?? 1)
                let skinHeight = Double(view.bounds.height) / scale
                let startOrigin = window.frame.origin
                func at(_ x: Double, _ y: Double) -> NSPoint {
                    window.convertPoint(fromScreen: NSPoint(x: startOrigin.x + x * scale,
                                                            y: startOrigin.y + (skinHeight - y) * scale))
                }
                func mouse(_ type: NSEvent.EventType, _ point: NSPoint) {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                      clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                        window.sendEvent(event)
                    }
                }
                let visual = player.visual
                Task { @MainActor in
                    mouse(.leftMouseDown, at(numbers[0], numbers[1]))
                    for step in 1...40 {
                        try? await Task.sleep(nanoseconds: UInt64(numbers[4] * 1_000_000_000 / 40))
                        let t = Double(step) / 40
                        mouse(.leftMouseDragged, at(numbers[0] + (numbers[2] - numbers[0]) * t,
                                                    numbers[1] + (numbers[3] - numbers[1]) * t))
                    }
                    mouse(.leftMouseUp, at(numbers[2], numbers[3]))
                    print("DO classic.drag done shown=\(visual.classicHDState.shown) volume=\(String(format: "%.3f", player.volume))")
                }
                print("DO classic.drag started volume=\(String(format: "%.3f", player.volume))")
            case "classic.report":
                // "classic.report:1": the skin's report in its window, as the reader's menu opens it.
                if let view = player.visual.flyingPlayer?.reader.contentView as? ClassicMainView {
                    view.debugShowReport()
                    print("DO classic.report")
                    // The "In use now" lines the sheet shows under the report, for a screenless run.
                    // As the sheet shows them: the skin drawn, and no heading without a choice.
                    if let inUse = ClassicSkinReportSheet.inUse(player.visual, skinID: view.shownSkinID),
                       !inUse.choices.isEmpty {
                        print("DO classic.report \(L("In use now"))")
                        for line in ClassicSkinReportSheet.inUseChoiceLines(inUse) {
                            print("DO classic.report \(line)")
                        }
                    }
                } else { print("DO classic.report none") }
            case "classic.hd.clear":
                ClassicHDProbe.shared.clear()
                print("DO classic.hd.clear")
            case "classic.perf.bg":
                // "classic.perf.bg:<seconds>": the same measurement, on its own: the script goes on
                // meanwhile (a skin switched during it, for the footprint's peak of a swap).
                let seconds = Double(value) ?? 5
                let visual = player.visual
                Task { @MainActor in
                    await ClassicHDMeasure.measure(seconds: seconds, visual: visual)
                }
                print("DO classic.perf.bg started")
            case "classic.perf":
                // "classic.perf:<seconds>": measures while the app runs normally and prints what
                // the three Classic views and the app did (ClassicHDMeasure.swift).
                let seconds = Double(value) ?? 5
                await ClassicHDMeasure.measure(seconds: seconds, visual: player.visual)
            case "reader.snap":
                // "reader.snap:/path.png": the reader's frame, and its picture when it is a layer's (the Classic window).
                let reader = NSApp.windows.first { $0.identifier?.rawValue == "flying-reader" }
                print("DO reader \(reader.map { "\($0.frame)" } ?? "none") content \(reader?.contentView.map { String(describing: type(of: $0)) } ?? "-")")
                if let contents = reader?.contentView?.layer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
                    let image = contents as! CGImage
                    let rep = NSBitmapImageRep(cgImage: image)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: value))
                }
            case "lyrics": print("DO lyrics " + (player.lyrics.map { "\($0.synced ? "synced" : "plain") \($0.lines.count) lines: " + $0.lines.prefix(3).map(\.text).joined(separator: " / ") } ?? "none"))
            case "hist.open": lists.open = Listening.historyID
            case "time.lists":
                // What drawing the head of the two lists costs: the tracks behind the entries, and their covers.
                for id in [Listening.favoritesID, Listening.historyID] {
                    guard let list = lists.playlist(id) else { continue }
                    let began = CACurrentMediaTime()
                    var found = 0
                    for _ in 0..<20 { found = lists.tracks(of: list).count; _ = lists.covers(of: list) }
                    print(String(format: "DO time %@: %d entries, %d found, %.2f ms a pass", list.name, list.entries.count, found, (CACurrentMediaTime() - began) * 1000 / 20))
                }
            case "level": print("DO level \(player.current?.title ?? "-"): \(player.debugLevel)")
            case "set":
                // "set:playerEvenVolume=1": a setting, as its switch would write it.
                let pair = value.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 {
                    if let flag = Int(pair[1]) { UserDefaults.standard.set(flag != 0, forKey: pair[0]) } else { UserDefaults.standard.set(pair[1], forKey: pair[0]) }
                    if pair[0] == "playerEvenVolume" { player.evenVolumeChanged() }
                }
            case "eq":
                // "eq:bass", or its name as shown, puts a preset and turns the equaliser on; "eq:off" turns it off.
                let wanted = value.lowercased()
                if wanted == "off" {
                    var equaliser = player.equaliser
                    equaliser.enabled = false
                    player.setEqualiser(equaliser)
                } else if let preset = Equaliser.Preset.allCases.first(where: { $0.rawValue.lowercased() == wanted || $0.title.lowercased() == wanted }) {
                    var equaliser = player.equaliser
                    equaliser.gains = preset.gains
                    equaliser.enabled = true
                    player.setEqualiser(equaliser)
                } else {
                    print("DO unknown preset \(value)")
                }
            case "eq.band":
                // "eq.band:3,4.5": the band by its place, then its gain in dB.
                let fields = value.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                if fields.count == 2, let band = Int(fields[0]), let gain = Double(fields[1]) {
                    var equaliser = player.equaliser
                    equaliser.set(gain, band: band)
                    equaliser.enabled = true
                    player.setEqualiser(equaliser)
                }
            case "eq.preamp":
                // "eq.preamp:-3": the preamp in dB.
                if let gain = Double(value) {
                    var equaliser = player.equaliser
                    equaliser.setPreamp(gain)
                    equaliser.enabled = true
                    player.setEqualiser(equaliser)
                }
            case "eq.save":
                player.saveEqualiserPreset(named: value)
            case "eq.delete":
                if let saved = player.equaliserPresets.saved(named: value) { player.deleteEqualiserPreset(saved.id) }
            case "eq.use":
                if let saved = player.equaliserPresets.saved(named: value) {
                    var equaliser = player.equaliser
                    equaliser.gains = saved.gains
                    player.setEqualiser(equaliser)
                } else {
                    print("DO unknown preset \(value)")
                }
            case "albumsound.keep":
                // "albumsound.keep:1" keeps the setting heard for the album being played; "0" forgets it.
                player.setAlbumSetting(value == "1")
            case "albumsound.preamp":
                // "albumsound.preamp:-12": the preamp of the setting being heard, the album's when it has one.
                if let gain = Double(value) {
                    var equaliser = player.heardEqualiser
                    equaliser.setPreamp(gain)
                    equaliser.enabled = true
                    player.setHeardEqualiser(equaliser)
                }
            case "albumsound.print":
                // The setting heard, the album it belongs to, and the gains of the equaliser.
                let heard = player.heardEqualiser
                let source = player.albumSettingActive ? "album" : "general"
                let key = player.currentAlbumKey ?? "-"
                let gains = heard.gains.map { String(format: "%.1f", $0) }.joined(separator: ",")
                print("DO albumsound \(source) key \(key) enabled \(heard.enabled ? 1 : 0) preamp \(String(format: "%.1f", heard.preamp)) gains [\(gains)]")
            case "shape":
                // "shape:balance=-0.5", "shape:mono=1", "shape:night=light", "shape:headphones=light", "shape:reset".
                if value.lowercased() == "reset" {
                    player.setShaping(SoundShaping())
                } else {
                    let pair = value.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                    var changed = player.shaping
                    var known = pair.count == 2
                    if pair.count == 2 {
                        let field = pair[0].lowercased(), raw = pair[1]
                        switch field {
                        case "balance":
                            if let number = Double(raw) { changed.balance = number } else { known = false }
                        case "mono":
                            if let flag = DebugScript.flag(raw) { changed.mono = flag } else { known = false }
                        case "speed":
                            if let number = Double(raw) { changed.speed = number } else { known = false }
                        case "pitch":
                            if let number = Double(raw) { changed.pitch = number } else { known = false }
                        case "night":
                            if let night = SoundShaping.Night(rawValue: raw.lowercased()) { changed.night = night } else { known = false }
                        case "room":
                            if let room = SoundShaping.Room(rawValue: raw.lowercased()) { changed.room = room } else { known = false }
                        case "headphones":
                            if let headphones = SoundShaping.Headphones(rawValue: raw.lowercased()) { changed.headphones = headphones } else { known = false }
                        case "limiter":
                            if let flag = DebugScript.flag(raw) { changed.limiter = flag } else { known = false }
                        default:
                            known = false
                        }
                    }
                    if known { player.setShaping(changed) } else { print("DO unknown step \(step)") }
                }
            case "solo":
                // "solo:on" hides the window behind the detached player, "solo:off" brings it back,
                // "solo:close" is the cross of the player while the window is hidden, "solo:print" says what is seen.
                if value == "on" { model.enterSolo() } else if value == "off" { model.leaveSolo() } else if value == "close" { model.closePlayerAlone() }
                else {
                    let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
                    print("DO solo \(player.visual.solo) soloByChoice \(player.visual.soloByChoice) launchWindow \(model.launchWindow?.rawValue ?? "-") flyingOnTop \(player.visual.flyingOnTop) playerDetached \(player.visual.playerDetached) detached \(player.visual.playerDetached) reader \(player.visual.flyingPlayer != nil) main visible \(main?.isVisible ?? false) alpha \(main?.alphaValue ?? -1) playing \(player.isPlaying)")
                }
            case "fly":
                // "fly:on" detaches the player, "fly:off" brings it back into the window.
                if value == "on" { player.visual.playerDetached = true }
                else if value == "off" { player.visual.playerDetached = false }
            case "fly.ontop":
                let visual = player.visual
                if let state = flag(value) { visual.flyingOnTop = state }
                if value == "toggle" {
                    let item = visual.onTopItem()
                    NSApp.sendAction(item.action!, to: item.target, from: item)
                }
                if let group = visual.flyingPlayer {
                    let expected: NSWindow.Level = visual.flyingOnTop ? .floating : .normal
                    let windows = [group.reader, group.queue, group.equaliser, group.skinPicker, group.reportPanel].compactMap { $0 }
                    print("DO fly.ontop \(visual.flyingOnTop) count \(windows.count) match \(windows.allSatisfy { $0.level == expected })")
                }
            case "fly.options":
                if let window = player.visual.flyingPlayer?.reader,
                   let event = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 130, y: window.frame.height - 14),
                                                  modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  eventNumber: 1, clickCount: 1, pressure: 1) {
                    window.sendEvent(event)
                }
            case "fly.move":
                if let reader = player.visual.flyingPlayer?.reader, numbers.count == 2 {
                    reader.setFrameOrigin(reader.frame.offsetBy(dx: CGFloat(numbers[0]), dy: CGFloat(numbers[1])).origin)
                }
            case "fly.area":
                // Exercise a smaller visible frame on the same display. "fly.area:auto" restores it.
                if let controller = player.visual.flyingPlayer, let screen = controller.reader.screen {
                    if value == "auto" { controller.debugVisibleFrame = nil }
                    else if numbers.count == 2, numbers.allSatisfy({ $0 > 0 }) {
                        let top = screen.visibleFrame.maxY
                        controller.debugVisibleFrame = CGRect(x: screen.visibleFrame.minX, y: top - CGFloat(numbers[1]),
                                                             width: CGFloat(numbers[0]), height: CGFloat(numbers[1]))
                    }
                }
            case "fly.drag":
                let pair = value.split(separator: "=", maxSplits: 1)
                let points = pair.count == 2 ? pair[1].split(separator: ",").compactMap { Double($0) } : []
                guard let controller = player.visual.flyingPlayer, points.count == 5,
                      points.allSatisfy(\.isFinite), (1...1000).contains(points[4]),
                      pair[0] == "queue" || pair[0] == "equaliser" else {
                    print("DO unknown step \(step)")
                    break
                }
                let queue = pair[0] == "queue"
                let start = NSPoint(x: points[0], y: points[1])
                if queue { controller.queueDragBegan(at: start) } else { controller.equaliserDragBegan(at: start) }
                let steps = Int(points[4])
                for index in 1...steps {
                    let t = Double(index) / Double(steps)
                    let mouse = NSPoint(x: start.x + t * (points[2] - start.x), y: start.y + t * (points[3] - start.y))
                    if queue { controller.queueDragged(to: mouse) } else { controller.equaliserDragged(to: mouse) }
                }
                if queue { controller.queueDragEnded() } else { controller.equaliserDragEnded() }
            case "fly.eq.shade":
                player.visual.classicEqualiserShaded.toggle()
            case "fly.eq", "fly.queue":
                guard let controller = player.visual.flyingPlayer else { break }
                let queue = name == "fly.queue"
                if value.hasPrefix("dock:"), let dock = Dock(text: String(value.dropFirst(5))) {
                    if queue { controller.placeQueue(.dock(dock)) } else { controller.placeEqualiser(.dock(dock)) }
                    break
                }
                switch (queue, value) {
                case (false, "show"): controller.showEqualiser()
                case (false, "hide"): controller.hideEqualiser()
                case (false, "dock"): controller.placeEqualiser(.dock(Dock(to: .reader, side: .below)))
                case (false, "free"): controller.placeEqualiser(.free)
                case (true, "below"):
                    let underEQ = player.visual.chosenDocks[.equaliser] == Dock(to: .reader, side: .below)
                    controller.placeQueue(.dock(Dock(to: underEQ ? .equaliser : .reader, side: .below)))
                case (true, "right"): controller.placeQueue(.dock(Dock(to: .reader, side: .right)))
                case (true, "free"): controller.placeQueue(.free)
                case (true, "hidden"): controller.hideQueue()
                default: print("DO unknown step \(step)")
                }
            case "fly.hide": model.enterSolo()
            case "fly.show": model.leaveSolo()
            case "settings.pane":
                // "settings.pane:visual": the page the settings window shows (car, send, online,
                // collection, visual, sound, general).
                UserDefaults.standard.set(value, forKey: SettingsPane.key)
                print("DO settings.pane \(value)")
            case "settings.window":
                guard let window = SettingsView.window else { break }
                switch value {
                case "mini":
                    // The standard Settings window normally has no minimize button.
                    window.styleMask.insert(.miniaturizable)
                    window.miniaturize(nil)
                    try? await Task.sleep(nanoseconds: 700_000_000)
                case "restore": window.deminiaturize(nil); window.makeKeyAndOrderFront(nil)
                case "close": window.performClose(nil)
                case "cover":
                    if let main = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
                        main.setFrame(window.frame.insetBy(dx: -60, dy: -60), display: true)
                        main.makeKeyAndOrderFront(nil)
                    }
                default:
                    // Keep the settings alongside a full-screen scene on another display.
                    if let index = Int(value), NSScreen.screens.indices.contains(index) {
                        let area = NSScreen.screens[index].visibleFrame
                        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
                    }
                }
                print("DO settings.window \(value) \(window.frame) mini \(window.isMiniaturized)")
            case "settings.size":
                // "settings.size:1200,900": the settings window's size in points, as a drag of its corner gives it.
                let numbers = value.split(separator: ",").compactMap { Double($0) }
                if numbers.count == 2, let window = SettingsView.window {
                    var frame = window.frame
                    let size = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: numbers[0], height: numbers[1])).size
                    frame.origin.y += frame.height - size.height
                    frame.size = size
                    window.setFrame(frame, display: true)
                    print("DO settings.size \(window.contentLayoutRect.size) resizable \(window.styleMask.contains(.resizable)) min \(window.contentMinSize)")
                } else { print("DO settings.size none") }
            case "measure.scenes":
                guard let seconds = Double(value), seconds > 0, seconds <= 3600 else { break }
                Measure.shared.start()
                Measure.shared.reset()
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
                print("MEASURE " + Measure.shared.report())
                print(Measure.shared.previewReport())
            case "settings.search", "settings.hover", "settings.scrollto":
                sceneSettings.send((name, value))
            case "settings.scroll":
                if value == "visualizations" { sceneSettings.send((name, value)); break }
                // "settings.scroll:800": the page scrolled that many points down from its top.
                func scrollViews(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews) }
                if let content = SettingsView.window?.contentView,
                   let scroll = scrollViews(content).max(by: { $0.frame.width < $1.frame.width }), let document = scroll.documentView {
                    let y = Double(value) ?? 0
                    document.scroll(NSPoint(x: 0, y: document.isFlipped ? y : document.bounds.height - scroll.contentView.bounds.height - y))
                    print("DO settings.scroll \(y) of \(document.bounds.height)")
                } else { print("DO settings.scroll none") }
            case "main.close":
                // "main.close": the main window's close button, as the user presses it.
                let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
                print("DO main.close \(main != nil) windows " + NSApp.windows.filter(\.isVisible).map { $0.identifier?.rawValue ?? $0.title }.joined(separator: " | "))
                main?.performClose(nil)
            case "dock.open":
                if let menu = NSApp.delegate?.applicationDockMenu?(NSApp),
                   let item = menu.items.last, let action = item.action {
                    NSApp.sendAction(action, to: item.target, from: item)
                }
            case "dock.reopen":
                // "dock.reopen": a click on the icon in the Dock, as AppKit asks the delegate.
                let shown = NSApp.windows.contains { $0.isVisible }
                let handled = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: shown) ?? true
                print("DO dock.reopen visible \(shown) handled \(handled)")
            case "windows.print":
                print("DO windows " + NSApp.windows.filter(\.isVisible).map { "\($0.identifier?.rawValue ?? $0.title) alpha \($0.alphaValue)" }.joined(separator: " | "))
            case "app.hide":
                // "app.hide:1" hides the application as ⌘H does, "app.hide:0" shows it again: the
                // Classic windows are then hidden, with nothing of them to draw.
                if value == "0" { NSApp.unhide(nil) } else { NSApp.hide(nil) }
                print("DO app.hide \(value == "0" ? 0 : 1)")
            case "fly.reset": player.visual.flyingPlayer?.resetLayout()
            case "fly.print":
                let visual = player.visual
                let controller = visual.flyingPlayer
                let frames = controller.map {
                    "reader \(NSStringFromRect($0.reader.frame)) queue \(NSStringFromRect($0.queue.frame)) equaliser \(NSStringFromRect($0.equaliser.frame))"
                } ?? "reader - queue - equaliser -"
                print("DO fly solo \(visual.solo) soloByChoice \(visual.soloByChoice) flyingQueue \(visual.flyingQueue.rawValue) flyingEqualiser \(visual.flyingEqualiser.rawValue) queueDock \(visual.queueDock.text) equaliserDock \(visual.equaliserDock.text) effectiveQueue \(visual.effectiveDocks[.queue]?.text ?? "-") effectiveEqualiser \(visual.effectiveDocks[.equaliser]?.text ?? "-") \(frames) presets [" + player.equaliserPresets.all.map(\.name).joined(separator: ", ") + "]")
            case "window":
                // What the scenes are given to draw at this instant: the peak of the samples around the playhead.
                let found = player.visual.analyser.window(at: player.analysisPosition, count: 2048)
                print("DO window at \(String(format: "%.2f", player.currentTime)): " + (found.map { "peak \(String(format: "%.4f", $0.left.map(abs).max() ?? 0)) rate \($0.rate)" } ?? "nothing yet"))
            case "engine": player.engineChanged()
            case "next": player.next()
            case "outputs": print("DO outputs " + player.outputs.filter { $0.outputs > 0 }.map { "\($0.name)=\($0.uid)" }.joined(separator: " | ") + " missing \(player.outputMissing)")
            case "output":
                // "output:1": the second card with outputs; "output:" the system's; "output:gone" one that is not there.
                let cards = player.outputs.filter { $0.outputs > 0 }
                let uid = value == "gone" ? "no-such-card" : (Int(value).flatMap { cards.indices.contains($0) ? cards[$0].uid : nil } ?? "")
                UserDefaults.standard.set(uid, forKey: "playerOutput")
                player.outputChanged()
            case "print":
                let queue = player.queue.enumerated().map { ($0.offset == player.index ? "▶" : "") + $0.element.title }.joined(separator: ", ")
                print("DO queue [\(queue)] playing \(player.isPlaying) album \(player.libraryAlbumID ?? "-") “\(player.albumName)”")
                print("DO undo \(model.undo.undoName ?? "-") redo \(model.undo.redoName ?? "-")")
                print("DO playlists " + lists.all.map { "\($0.name)(\($0.entries.map(\.shownTitle).joined(separator: ",")))" }.joined(separator: " | "))
                print("DO favorites " + lists.listening.favorites.map(\.shownTitle).joined(separator: ", "))
                for item in NSApp.mainMenu?.items ?? [] { if let menu = item.submenu { menu.delegate?.menuNeedsUpdate?(menu); menu.update() } }
                let menus = (NSApp.mainMenu?.items ?? []).map { ($0.submenu?.title ?? "?") + "{" + ($0.submenu?.items ?? []).map { $0.isSeparatorItem ? "—" : $0.title + ($0.isEnabled ? "" : "(off)") }.joined(separator: ",") + "}" }
                print("DO menus " + menus.joined(separator: " "))
                print("DO toasts " + model.toasts.map(\.title).joined(separator: " | "))
            default: print("DO unknown step \(step)")
            }
            fflush(stdout)
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }
}
#endif
