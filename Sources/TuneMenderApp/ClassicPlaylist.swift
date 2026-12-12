import AppKit
import Combine
import Foundation
import TuneMenderCore

// MARK: - The kept size

/// The size of the Classic playlist window as the user left it: whole 25 × 29 steps in the
/// defaults, "w,h". The controller reads it for the panel's frame, the resize corner writes it.
enum ClassicPlaylistDefaults {
    static let sizeKey = "playerClassicPlaylistSize"

    /// The largest steps kept. A 10 000-point window at 1× needs fewer than 400 of them; the cap
    /// keeps a damaged preference from asking for a picture of absurd size.
    private static let maxSteps = 400

    static var size: ClassicPlaylistSize {
        get {
            guard let text = UserDefaults.standard.string(forKey: sizeKey) else {
                return ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
            }
            let parts = text.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count == 2, let width = Int(String(parts[0])),
                  let height = Int(String(parts[1])) else {
                return ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
            }
            return ClassicPlaylistSize(widthSteps: min(max(0, width), maxSteps),
                                       heightSteps: min(max(0, height), maxSteps))
        }
        set {
            let width = min(max(0, newValue.widthSteps), maxSteps)
            let height = min(max(0, newValue.heightSteps), maxSteps)
            UserDefaults.standard.set("\(width),\(height)", forKey: sizeKey)
        }
    }
}

// MARK: - The Classic playlist

/// The queue of the detached player when a Classic skin is chosen: the 275 + 25 × w by
/// 116 + 29 × h playlist frame of the skin, drawn at an integer scale, with the queue's rows in
/// its PLEDIT colours. The frame is composed in Core and set as the view's layer contents; the
/// rows are drawn over it by a sublayer with AppKit text. The mouse, the menus and the keyboard
/// work as the native queue's.
@MainActor
final class ClassicPlaylistView: NSView, ClassicKeyboardFocus {
    private unowned let player: Player
    private unowned let visual: Visual
    private unowned let controller: FlyingPlayerController
    private let skin: ClassicSkin
    private let scale: Int

    /// The rows, drawn over the frame picture. It takes no clicks: they go to the view.
    private let rowsView = ClassicPlaylistRowsView()

    /// What a press drags, from the point where it started.
    private enum Drag {
        case none
        case titleBar
        case scrollBar
        case resize(start: (x: Int, y: Int), size: ClassicPlaylistSize)
        case rows(start: (x: Int, y: Int))
    }

    private var drag = Drag.none
    /// The button held down and redrawn as pressed, and the one the press started on.
    private var pressed: ClassicPlaylistControl?
    private var pressOrigin: ClassicPlaylistControl?
    /// The scroll bar's fraction, 0…1, and the rows it starts the list at.
    private var scroll: Double = 0
    /// The last frame state composed, and the last queue and cursor seen.
    private var lastState: ClassicPlaylistState?
    private var lastIDs: [UUID] = []
    private var lastCursor: UUID?
    /// A row drag in progress, and where its insertion line is.
    private var draggingRows = false
    private var dropRow: Int?
    /// The place of the focused control in `focusableControls(_:)`, when the focus setting is on.
    /// Kept over the redraws, cleared when the form changes (the shade).
    private var focusIndex: Int?
    /// The form shown at the last refresh, to know when the focus has to go.
    private var lastShaded = false
    /// The focus drawn at the last refresh: nil when no outline was drawn.
    private var lastFocus: Int?

    private var windowObservers: [NSObjectProtocol] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var controlItems: [(control: ClassicPlaylistControl, element: ClassicAccessibilityItem)] = []
    private var rowItems: [ClassicAccessibilityItem] = []

    init(player: Player, visual: Visual, controller: FlyingPlayerController,
         skin: ClassicSkin, scale: Int) {
        self.player = player
        self.visual = visual
        self.controller = controller
        self.skin = skin
        let scale = min(4, max(1, scale))
        self.scale = scale
        let size = ClassicPlaylistDefaults.size
        let height = visual.classicPlaylistShaded ? ClassicPlaylistWindow.shadeHeight : size.height
        super.init(frame: NSRect(x: 0, y: 0,
                                 width: CGFloat(size.width * scale),
                                 height: CGFloat(height * scale)))
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        layer?.masksToBounds = true
        layerContentsPlacement = .scaleProportionallyToFit
        layerContentsRedrawPolicy = .never
        focusRingType = .none
        rowsView.frame = bounds
        rowsView.autoresizingMask = [.width, .height]
        rowsView.playlist = self
        addSubview(rowsView)
        buildAccessibility()
        observe()
        refresh()
    }

    required init?(coder: NSCoder) { return nil }

    deinit {
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: The view

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        rowsView.frame = bounds
        rowsView.needsDisplay = true
        updateAccessibility(currentState())
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers.removeAll()
        if let window {
            let names: [Notification.Name] = [NSWindow.didBecomeKeyNotification,
                                              NSWindow.didResignKeyNotification,
                                              NSWindow.didBecomeMainNotification,
                                              NSWindow.didResignMainNotification,
                                              NSWindow.didMoveNotification]
            windowObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
            }
            // The layer may have been made again with the window: compose its picture once more.
            lastState = nil
        }
        refresh()
    }

    // MARK: The state

    private var currentSize: ClassicPlaylistSize { ClassicPlaylistDefaults.size }

    private var visibleRows: Int { ClassicPlaylistWindow.visibleRows(currentSize) }

    private var maxScrollRow: Int { max(0, player.queue.count - visibleRows) }

    /// The first queue row drawn: the scroll fraction in whole rows, clamped.
    private var scrollRow: Int {
        let rows = maxScrollRow
        guard rows > 0 else { return 0 }
        let fraction = scroll.isFinite ? min(1, max(0, scroll)) : 0
        return min(rows, max(0, Int((fraction * Double(rows)).rounded())))
    }

    private func currentState() -> ClassicPlaylistState {
        var state = ClassicPlaylistState()
        state.size = currentSize
        state.focused = window?.isKeyWindow == true || window?.isMainWindow == true
        state.shaded = visual.classicPlaylistShaded
        state.scroll = scroll
        state.pressed = pressed
        // The shaded form's strip shows the current track as its row does ("3. Artist - Title"),
        // and its length as "m:ss". With no current track both stay empty, and Core draws
        // nothing. Only the shaded form reads them.
        if let track = player.current {
            state.stripTitle = rowText(index: player.index, track: track)
            let milliseconds = track.lengthMilliseconds
            state.stripTime = milliseconds > 0 ? Player.clock(Double(milliseconds) / 1000) : ""
        }
        return state
    }

    /// Reads the player and the keyboard, composes the frame again only when its state changed,
    /// redraws the rows, and keeps the accessibility tree in step.
    private func refresh() {
        let ids = player.lineup.ids
        if ids != lastIDs {
            controller.keyboard.reconcile(old: lastIDs, ids: ids)
            lastIDs = ids
        }
        let cursor = controller.keyboard.selection.cursor
        if cursor != lastCursor {
            lastCursor = cursor
            scroll(toCursor: cursor)
        }
        clampScroll()
        let state = currentState()
        // The form changed (shade or unshade): the controls are not the same, and the focus goes.
        if state.shaded != lastShaded {
            lastShaded = state.shaded
            focusIndex = nil
        }
        // The outline is drawn only while the setting is on and the panel has the keyboard: a
        // change of either composes again, even when the state did not move.
        let focus = visual.classicFocusRing && ClassicMainView.hasKeys(window) ? focusIndex : nil
        if state != lastState || focus != lastFocus {
            lastState = state
            lastFocus = focus
            var bitmap = ClassicPlaylistWindow.compose(skin, state)
            // The focus ring: the composed picture gets the dotted outline of the control the
            // keyboard is on.
            if let focus, let controls = focusableControls(state), controls.indices.contains(focus),
               let rect = ClassicPlaylistWindow.frame(of: controls[focus], state) {
                bitmap = ClassicFocus.outline(bitmap, rect)
            }
            layer?.contents = ClassicMainView.image(from: bitmap)
        }
        rowsView.frame = bounds
        rowsView.needsDisplay = true
        updateAccessibility(state)
    }

    // MARK: The keyboard focus

    /// The controls the keyboard reaches in the form shown, in the order of the accessibility
    /// list: those with a frame in this form and enabled. Misc and List have no menu and say so,
    /// so they never take the focus; the title bar and the rows are not in the list at all.
    private func focusableControls(_ state: ClassicPlaylistState) -> [ClassicPlaylistControl]? {
        let controls = controlItems.map { $0.control }.filter { control in
            control != .misc && control != .list
                && ClassicPlaylistWindow.frame(of: control, state) != nil
        }
        return controls.isEmpty ? nil : controls
    }

    func handleFocusKey(_ event: NSEvent) -> Bool {
        let state = currentState()
        guard let controls = focusableControls(state) else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 48:                                        // Tab: the next control, wrapping; from
            let current = focusIndex.flatMap { controls.indices.contains($0) ? $0 : nil }
            if let current {                            // nothing, the first (Shift-Tab: the last).
                focusIndex = shift ? (current - 1 + controls.count) % controls.count
                                   : (current + 1) % controls.count
            } else {
                focusIndex = shift ? controls.count - 1 : 0
            }
            refresh()
            return true
        case 53:                                        // Escape: the focus goes.
            guard focusIndex != nil else { return false }
            focusIndex = nil
            refresh()
            return true
        case 36, 76, 49:                                // Return, Enter, Space: press a focused button.
            guard let index = focusIndex, controls.indices.contains(index),
                  controls[index] != .scrollBar else { return false }
            act(controls[index])
            return true
        case 123, 125, 124, 126:                        // the arrows: the scroll bar steps a row.
            guard let index = focusIndex, controls.indices.contains(index),
                  controls[index] == .scrollBar else { return false }
            guard !controller.isBlocked else { return false }
            setScrollRow(scrollRow + (event.keyCode == 123 || event.keyCode == 125 ? -1 : 1))
            refresh()
            return true
        default:
            return false
        }
    }

    /// The panel took another size (its corner, or an edge): compose the frame again.
    func playlistSizeChanged() {
        refresh()
    }

    private func clampScroll() {
        guard scroll.isFinite else { scroll = 0; return }
        scroll = min(1, max(0, scroll))
        if maxScrollRow == 0 { scroll = 0 }
    }

    /// The keyboard moved the selection: the chosen row stays in view, as in the native queue.
    private func scroll(toCursor cursor: UUID?) {
        guard let cursor, let index = player.lineup.ids.firstIndex(of: cursor) else { return }
        let shown = visibleRows
        guard shown > 0 else { return }
        let top = scrollRow
        if index < top {
            setScrollRow(index)
        } else if index >= top + shown {
            setScrollRow(index - shown + 1)
        }
    }

    private func setScrollRow(_ row: Int) {
        let rows = maxScrollRow
        guard rows > 0 else { scroll = 0; return }
        scroll = Double(min(rows, max(0, row))) / Double(rows)
    }

    // MARK: The mouse

    /// The event in skin pixels: the view is flipped, so y grows downwards as the skin's does.
    private func windowPoint(_ event: NSEvent) -> (x: Int, y: Int) {
        ClassicMainView.skinPoint(event, in: self, scale: scale)
    }

    override func mouseDown(with event: NSEvent) {
        guard !controller.isBlocked else { return }
        let state = currentState()
        let point = windowPoint(event)
        guard let control = ClassicPlaylistWindow.control(at: point.x, point.y, state) else { return }
        switch control {
        case .titleBar:
            // The native queue's own path, so that the magnet and the docking keep working.
            controller.queueDragBegan()
            drag = .titleBar
        case .close, .shade:
            pressed = control
            pressOrigin = control
            refresh()
        case .scrollBar:
            pressed = .scrollBar
            drag = .scrollBar
            scroll = ClassicPlaylistWindow.scrollValue(y: point.y, state.size)
            refresh()
        case .resize:
            // Only the full form has a corner; the strip's button does nothing.
            guard !state.shaded else { return }
            drag = .resize(start: point, size: state.size)
        case .rows:
            guard let row = rowIndex(at: point, size: state.size) else { return }
            controller.keyboard.focused = true
            controller.keyboard.selection.choose(player.lineup.ids[row], in: player.lineup.ids,
                                                 modifiers: event.modifierFlags)
            if event.clickCount >= 2 {
                player.jump(to: row)
            } else {
                drag = .rows(start: point)
            }
            refresh()
        case .add, .remove, .select:
            // The menu opens at once, as the skin's own menu buttons do.
            act(control)
        case .previous, .play, .pause, .stop, .next, .eject:
            pressed = control
            pressOrigin = control
            refresh()
        case .misc, .list:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !controller.isBlocked else { return }
        let point = windowPoint(event)
        switch drag {
        case .titleBar:
            controller.queueDragged()
        case .scrollBar:
            scroll = ClassicPlaylistWindow.scrollValue(y: point.y, currentSize)
            refresh()
        case .resize(let start, let startSize):
            // The corner grows the wanted size in skin pixels; the frame keeps only whole steps.
            let size = ClassicPlaylistSize.nearest(width: startSize.width + (point.x - start.x),
                                                   height: startSize.height + (point.y - start.y))
            if size != ClassicPlaylistDefaults.size {
                ClassicPlaylistDefaults.size = size
                controller.playlistResized()
                refresh()
            }
        case .rows(let start):
            let dx = point.x - start.x, dy = point.y - start.y
            if !draggingRows, dx * dx + dy * dy >= 9 { draggingRows = true }
            if draggingRows {
                dropRow = dropTarget(at: point)
                rowsView.needsDisplay = true
            }
        case .none:
            // A pressed button comes back while the pointer is over it, as in the main window.
            if let origin = pressOrigin {
                let over = ClassicPlaylistWindow.control(at: point.x, point.y, currentState())
                let next = over == origin ? origin : nil
                if next != pressed {
                    pressed = next
                    refresh()
                }
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = windowPoint(event)
        let state = currentState()
        let started = drag
        drag = .none
        switch started {
        case .titleBar:
            controller.queueDragEnded()
        case .scrollBar:
            pressed = nil
            refresh()
        case .resize:
            break
        case .rows:
            if draggingRows, let destination = dropRow {
                let selection = controller.keyboard.selection.ids
                let offsets = IndexSet(player.lineup.ids.indices.filter {
                    selection.contains(player.lineup.ids[$0])
                })
                if !offsets.isEmpty { player.move(offsets, to: destination, byHand: true) }
            }
            draggingRows = false
            dropRow = nil
            rowsView.needsDisplay = true
        case .none:
            break
        }
        if let origin = pressOrigin {
            pressOrigin = nil
            pressed = nil
            refresh()
            if let control = ClassicPlaylistWindow.control(at: point.x, point.y, state), control == origin {
                act(origin)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard !controller.isBlocked, !visual.classicPlaylistShaded else { return }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        let line = CGFloat(ClassicPlaylistWindow.rowHeight * scale)
        let lines = max(1, Int((Double(abs(delta)) / Double(line)).rounded(.up)))
        setScrollRow(scrollRow + (delta > 0 ? -lines : lines))
        refresh()
    }

    /// The queue row under a point of the rows area, when there is one.
    private func rowIndex(at point: (x: Int, y: Int), size: ClassicPlaylistSize) -> Int? {
        let area = ClassicPlaylistWindow.rowsArea(size)
        guard point.x >= area.x, point.x < area.x + area.width,
              point.y >= area.y, point.y < area.y + area.height,
              ClassicPlaylistWindow.rowHeight > 0 else { return nil }
        let index = scrollRow + (point.y - area.y) / ClassicPlaylistWindow.rowHeight
        return player.queue.indices.contains(index) ? index : nil
    }

    /// Where a dragged row would be put: before the row under the pointer, or after it once the
    /// pointer is past its middle. The result is a position in the queue as it is now.
    private func dropTarget(at point: (x: Int, y: Int)) -> Int {
        let area = ClassicPlaylistWindow.rowsArea(currentSize)
        guard area.height > 0, ClassicPlaylistWindow.rowHeight > 0 else { return scrollRow }
        let y = min(max(point.y, area.y), area.y + area.height - 1)
        let slot = (y - area.y) / ClassicPlaylistWindow.rowHeight
        let inRow = (y - area.y) % ClassicPlaylistWindow.rowHeight
        let after = inRow >= ClassicPlaylistWindow.rowHeight / 2
        return min(player.queue.count, max(0, scrollRow + slot + (after ? 1 : 0)))
    }

    // MARK: The actions

    private func act(_ control: ClassicPlaylistControl) {
        guard !controller.isBlocked else { return }
        switch control {
        case .previous: player.previous()
        case .next: player.next()
        case .play: if !player.isPlaying, player.current != nil { player.toggle() }
        case .pause: if player.isPlaying { player.toggle() }
        case .stop:
            if player.isPlaying { player.toggle() }
            player.seek(to: 0)
        case .eject:
            ClassicMainView.openFiles(controller: controller, prompt: L("Play"))
        case .close:
            controller.hideQueue()
        case .shade:
            visual.classicPlaylistShaded.toggle()
        case .add:
            showAddMenu()
        case .remove:
            showRemoveMenu()
        case .select:
            showSelectMenu()
        case .misc, .list, .scrollBar, .resize, .rows, .titleBar:
            break
        }
    }

    // MARK: The menus

    private func showAddMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let add = NSMenuItem(title: L("Add files…"), action: #selector(menuAddFiles), keyEquivalent: "")
        add.target = self
        menu.addItem(add)
        popUp(menu, at: .add)
    }

    private func showRemoveMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let remove = NSMenuItem(title: L("Remove selected"), action: #selector(menuRemoveSelected),
                                keyEquivalent: "")
        remove.target = self
        remove.isEnabled = !controller.keyboard.selection.ids.isEmpty
        menu.addItem(remove)
        let crop = NSMenuItem(title: L("Crop"), action: #selector(menuCrop), keyEquivalent: "")
        crop.target = self
        menu.addItem(crop)
        let clear = NSMenuItem(title: L("Clear the rest of the queue"),
                               action: #selector(menuClearRest), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        popUp(menu, at: .remove)
    }

    private func showSelectMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let all = NSMenuItem(title: L("Select all"), action: #selector(menuSelectAll), keyEquivalent: "")
        all.target = self
        menu.addItem(all)
        let none = NSMenuItem(title: L("Select none"), action: #selector(menuSelectNone), keyEquivalent: "")
        none.target = self
        menu.addItem(none)
        let invert = NSMenuItem(title: L("Invert selection"), action: #selector(menuInvert),
                                keyEquivalent: "")
        invert.target = self
        menu.addItem(invert)
        popUp(menu, at: .select)
    }

    /// The menu under the button: its screen point from the frame of the control it belongs to.
    private func popUp(_ menu: NSMenu, at control: ClassicPlaylistControl) {
        let state = currentState()
        guard let rect = ClassicPlaylistWindow.frame(of: control, state) else { return }
        let side = CGFloat(scale)
        let inView = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                            width: CGFloat(rect.width) * side, height: CGFloat(rect.height) * side)
        let inWindow = convert(inView, to: nil)
        let point = window?.convertToScreen(inWindow).origin ?? inWindow.origin
        _ = menu.popUp(positioning: nil, at: point, in: nil)
    }

    @objc private func menuAddFiles() {
        ClassicMainView.openFiles(controller: controller, prompt: L("Add"))
    }

    @objc private func menuRemoveSelected() {
        let selection = controller.keyboard.selection.ids
        let offsets = IndexSet(player.lineup.ids.indices.filter {
            selection.contains(player.lineup.ids[$0])
        })
        guard !offsets.isEmpty else { return }
        player.remove(offsets, byHand: true)
    }

    @objc private func menuCrop() {
        let selection = controller.keyboard.selection.ids
        let offsets = IndexSet(player.lineup.ids.indices.filter {
            !selection.contains(player.lineup.ids[$0])
        })
        guard !offsets.isEmpty else { return }
        player.remove(offsets, byHand: true)
    }

    @objc private func menuClearRest() {
        player.clearRest()
    }

    @objc private func menuSelectAll() {
        controller.keyboard.focused = true
        controller.keyboard.selection.selectAll(player.lineup.ids, cursor: player.lineup.currentID)
        refresh()
    }

    @objc private func menuSelectNone() {
        controller.keyboard.selection = PlayerSelection<UUID>()
        refresh()
    }

    @objc private func menuInvert() {
        var inverted = PlayerSelection<UUID>()
        let current = controller.keyboard.selection.cursor
        inverted.ids = Set(player.lineup.ids).subtracting(controller.keyboard.selection.ids)
        inverted.cursor = current.flatMap { inverted.ids.contains($0) ? $0 : nil }
            ?? player.lineup.ids.first(where: { inverted.ids.contains($0) })
        controller.keyboard.selection = inverted
        refresh()
    }

    // MARK: The rows

    /// "3. Artist - Title", the title from the file name when the tag has none; a track without
    /// an artist keeps its number and its title.
    private func rowText(index: Int, track: Track) -> String {
        let title = track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
        if track.artist.isEmpty { return "\(index + 1). \(title)" }
        return "\(index + 1). \(track.artist) - \(title)"
    }

    private func color(_ value: ClassicColor) -> NSColor {
        NSColor(srgbRed: CGFloat(value.red) / 255, green: CGFloat(value.green) / 255,
                blue: CGFloat(value.blue) / 255, alpha: 1)
    }

    private func font(for style: ClassicPlaylistStyle) -> NSFont {
        let size = CGFloat(9 * scale)
        if let font = NSFont(name: style.font ?? "Arial", size: size) { return font }
        return NSFont.systemFont(ofSize: 8.5 * CGFloat(scale))
    }

    private func lineHeight(_ font: NSFont) -> CGFloat {
        max(font.ascender - font.descender + font.leading, font.pointSize)
    }

    private func attributes(font: NSFont, color: NSColor,
                            truncating: Bool) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if truncating {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            paragraph.alignment = .left
            attributes[.paragraphStyle] = paragraph
        }
        return attributes
    }

    /// Draws the rows area over the frame picture: its background, the selected rows, then each
    /// row's number, artist and title clipped in the middle before the duration on the right.
    fileprivate func drawRows() {
        guard !visual.classicPlaylistShaded else { return }
        let size = currentSize
        let area = ClassicPlaylistWindow.rowsArea(size)
        let side = CGFloat(scale)
        let areaRect = NSRect(x: CGFloat(area.x) * side, y: CGFloat(area.y) * side,
                              width: CGFloat(area.width) * side, height: CGFloat(area.height) * side)
        guard areaRect.width > 0, areaRect.height > 0 else { return }
        let style = skin.playlist
        // The background takes the whole middle of the frame, the 3-pixel margin above and below
        // the rows included, as in the reference.
        color(style.normalBackground).setFill()
        NSBezierPath(rect: areaRect.insetBy(dx: 0, dy: -3 * side)).fill()

        let shown = ClassicPlaylistWindow.visibleRows(size)
        guard shown > 0, ClassicPlaylistWindow.rowHeight > 0 else { return }
        let rowHeight = CGFloat(ClassicPlaylistWindow.rowHeight) * side
        let top = scrollRow
        let selection = controller.keyboard.selection.ids
        let current = player.lineup.currentID
        let rowFont = font(for: style)
        let height = lineHeight(rowFont)
        let inset = CGFloat(2) * side
        let gap = CGFloat(3) * side

        for slot in 0 ..< shown {
            let index = top + slot
            guard player.queue.indices.contains(index), player.lineup.ids.indices.contains(index) else { break }
            let track = player.queue[index]
            // An occurrence of the queue, not the file: the same file may sit there twice.
            let occurrence = player.lineup.ids[index]
            let rowRect = NSRect(x: areaRect.minX, y: areaRect.minY + CGFloat(slot) * rowHeight,
                                 width: areaRect.width, height: rowHeight)
            if selection.contains(occurrence) {
                color(style.selectedBackground).setFill()
                NSBezierPath(rect: rowRect).fill()
            }
            let ink = color(occurrence == current ? style.current : style.normal)
            let y = rowRect.minY + max(0, (rowHeight - height) / 2)

            // The duration is read first: the text never draws over it. A length not known yet
            // shows nothing rather than a false 0:00.
            let duration = track.lengthMilliseconds > 0
                ? Player.clock(Double(track.lengthMilliseconds) / 1000) : ""
            let durationAttributes = attributes(font: rowFont, color: ink, truncating: false)
            let durationSize = (duration as NSString).size(withAttributes: durationAttributes)
            let durationRect = NSRect(x: rowRect.maxX - inset - durationSize.width, y: y,
                                      width: durationSize.width, height: height)
            (duration as NSString).draw(in: durationRect, withAttributes: durationAttributes)

            let leftWidth = max(0, durationRect.minX - gap - (rowRect.minX + inset))
            guard leftWidth > 0 else { continue }
            let text = rowText(index: index, track: track)
            let textAttributes = attributes(font: rowFont, color: ink, truncating: true)
            (text as NSString).draw(with: NSRect(x: rowRect.minX + inset, y: y,
                                                 width: leftWidth, height: height),
                                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                    attributes: textAttributes, context: nil)
        }

        // Where the dragged rows would land.
        if draggingRows, let dropRow {
            let line = areaRect.minY + CGFloat(dropRow - top) * rowHeight
            let y = min(max(line, areaRect.minY), areaRect.maxY)
            color(style.current).setFill()
            NSBezierPath(rect: NSRect(x: areaRect.minX, y: y - 1,
                                      width: areaRect.width, height: 2)).fill()
        }
    }

    // MARK: The clock of the view

    private func observe() {
        let soon: () -> Void = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        player.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
        visual.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
        controller.keyboard.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
    }

    // MARK: Accessibility

    /// The view is a list: one element per visible row, and the frame's buttons as in the main
    /// window. Misc and List have no menu, and say so.
    private func buildAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(L("Listening queue"))
        let controls: [ClassicPlaylistControl] = [.close, .shade, .scrollBar, .resize,
                                                  .add, .remove, .select, .misc, .list,
                                                  .previous, .play, .pause, .stop, .next, .eject]
        var items: [(control: ClassicPlaylistControl, element: ClassicAccessibilityItem)] = []
        for control in controls {
            let element = ClassicAccessibilityItem()
            element.setAccessibilityRole(control == .scrollBar ? NSAccessibility.Role.slider
                                                               : NSAccessibility.Role.button)
            element.setAccessibilityLabel(Self.label(for: control))
            element.setAccessibilityParent(self)
            if control == .misc || control == .list {
                element.setAccessibilityValue(L("Not available"))
                element.setAccessibilityEnabled(false)
            }
            if Self.pressable(control) {
                element.press = { [weak self] in
                    MainActor.assumeIsolated { self?.act(control) }
                }
            }
            items.append((control, element))
        }
        controlItems = items
        setAccessibilityChildren(items.map { $0.element })
    }

    private func updateAccessibility(_ state: ClassicPlaylistState) {
        let side = CGFloat(scale)
        for (control, element) in controlItems {
            guard let rect = ClassicPlaylistWindow.frame(of: control, state) else {
                element.setAccessibilityFrame(.zero)
                element.setAccessibilityEnabled(false)
                continue
            }
            let inView = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                                width: CGFloat(rect.width) * side, height: CGFloat(rect.height) * side)
            element.setAccessibilityFrame(screenFrame(inView))
            if control == .scrollBar {
                element.setAccessibilityValue("\(Int((min(1, max(0, scroll)) * 100).rounded()))%")
            }
            element.setAccessibilityEnabled(control != .misc && control != .list)
        }
        updateRowAccessibility(state)
    }

    private func updateRowAccessibility(_ state: ClassicPlaylistState) {
        guard !state.shaded else {
            rowItems = []
            setAccessibilityChildren(controlItems.map { $0.element })
            return
        }
        let size = state.size
        let shown = ClassicPlaylistWindow.visibleRows(size)
        let area = ClassicPlaylistWindow.rowsArea(size)
        let side = CGFloat(scale)
        let rowHeight = CGFloat(ClassicPlaylistWindow.rowHeight) * side
        let top = scrollRow
        var items: [ClassicAccessibilityItem] = []
        var children: [NSAccessibilityElement] = controlItems.map { $0.element }
        for slot in 0 ..< max(0, shown) {
            let index = top + slot
            guard player.queue.indices.contains(index), player.lineup.ids.indices.contains(index) else {
                break
            }
            let track = player.queue[index]
            let occurrence = player.lineup.ids[index]
            let element = ClassicAccessibilityItem()
            element.setAccessibilityRole(NSAccessibility.Role.row)
            element.setAccessibilityLabel(rowText(index: index, track: track))
            if occurrence == player.lineup.currentID { element.setAccessibilityValue(L("Current")) }
            element.setAccessibilityParent(self)
            let inView = NSRect(x: CGFloat(area.x) * side,
                                y: CGFloat(area.y) * side + CGFloat(slot) * rowHeight,
                                width: CGFloat(area.width) * side, height: rowHeight)
            element.setAccessibilityFrame(screenFrame(inView))
            element.press = { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let index = self.player.lineup.ids.firstIndex(of: occurrence) else {
                        return
                    }
                    self.player.jump(to: index)
                }
            }
            items.append(element)
            children.append(element)
        }
        rowItems = items
        setAccessibilityChildren(children)
    }

    private func screenFrame(_ rect: NSRect) -> NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(rect, to: nil))
    }

    private static func label(for control: ClassicPlaylistControl) -> String {
        switch control {
        case .close: return L("Close")
        case .shade: return L("Window shade")
        case .scrollBar: return L("Scroll bar")
        case .resize: return L("Resize")
        case .add: return L("Add files…")
        case .remove: return L("Remove")
        case .select: return L("Select")
        case .misc: return L("Misc")
        case .list: return L("List")
        case .previous: return L("Previous")
        case .play: return L("Play")
        case .pause: return L("Pause")
        case .stop: return L("Stop")
        case .next: return L("Next")
        case .eject: return L("Open files")
        case .titleBar, .rows: return L("Listening queue")
        }
    }

    private static func pressable(_ control: ClassicPlaylistControl) -> Bool {
        switch control {
        case .close, .shade, .add, .remove, .select,
             .previous, .play, .pause, .stop, .next, .eject:
            return true
        case .scrollBar, .resize, .misc, .list, .rows, .titleBar:
            return false
        }
    }
}

/// The rows over the frame picture. It draws with AppKit text and lets every click through to
/// the playlist view, which owns the mouse.
@MainActor
private final class ClassicPlaylistRowsView: NSView {
    weak var playlist: ClassicPlaylistView?

    override var isFlipped: Bool { true }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        playlist?.drawRows()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
