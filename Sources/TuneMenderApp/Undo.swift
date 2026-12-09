import AppKit
import SwiftUI
import TuneMenderCore

/// What ⌘Z undoes: the changes of the listening queue, of the playlists and of the two lists.
@MainActor
final class UndoCenter: ObservableObject {
    enum Domain { case queue, playlists, listening }

    struct Step {
        let name: String
        let domain: Domain
        let back: () -> Void
        let again: () -> Void
    }

    @Published private(set) var stack = UndoStack<Step>()
    weak var model: AppModel?
    /// True while an undo runs: what it changes is not a new gesture.
    private(set) var replaying = false

    func did(_ name: String, in domain: Domain, back: @escaping () -> Void, again: @escaping () -> Void) {
        guard !replaying else { return }
        stack.push(Step(name: name, domain: domain, back: back, again: again))
    }

    func forget(_ domain: Domain) {
        stack.forget { $0.domain == domain }
    }

    /// The name of the gesture at the top of the stack.
    var undoName: String? { stack.done.last?.name }
    var redoName: String? { stack.undone.last?.name }

    func undo() { replay(undo: true) }
    func redo() { replay(undo: false) }

    private func replay(undo isUndo: Bool) {
        // In a text field, ⌘Z undoes the typing, as everywhere.
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            if isUndo { text.undoManager?.undo() } else { text.undoManager?.redo() }
            return
        }
        // Nothing is undone under a sheet, nor while a job freezes the app, nor without anything to undo.
        guard let model,
              model.confirmation == nil,
              !(model.isBusy && model.progress?.keepsPlaying != true),
              let step = isUndo ? stack.popUndo() : stack.popRedo() else {
            NSSound.beep()
            return
        }
        replaying = true
        if isUndo { step.back() } else { step.again() }
        replaying = false
        model.toast(isUndo ? L("Undone: %@", step.name) : L("Redone: %@", step.name))
    }
}

/// The two entries of the Edit menu: their titles follow the stack.
struct UndoCommands: View {
    @ObservedObject var undo: UndoCenter

    var body: some View {
        Group {
            Button(undo.undoName.map { L("Undo %@", $0) } ?? L("Undo")) { undo.undo() }
                .keyboardShortcut("z", modifiers: .command)
            Button(undo.redoName.map { L("Redo %@", $0) } ?? L("Redo")) { undo.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
    }
}
