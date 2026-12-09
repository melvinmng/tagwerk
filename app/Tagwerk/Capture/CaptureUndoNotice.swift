import Foundation

extension CaptureModel.UndoNotice {
    /// Whether the notice confirms a deletion (the capsule says "Gelöscht") and not a new entry ("Erfasst").
    var isDeletion: Bool {
        if case .restore = action { true } else { false }
    }

    /// The notice of the central capsule for an entry of "Erfassen": the same captions, symbols and time as the capsule it replaces.
    /// The button undoes the entry of this notice, and only while it is still the notice of the model.
    @MainActor
    func centerNotice(for model: CaptureModel) -> UndoCenter.Notice {
        let notice = self
        var shown = UndoCenter.Notice(id: id, title: text, action: { Task { await model.undoLast(notice) } })
        shown.caption = isDeletion ? "Gelöscht" : "Erfasst"
        shown.symbol = isDeletion ? "trash.circle.fill" : "checkmark.circle.fill"
        shown.actionHint = isDeletion ? "Stellt den Eintrag wieder her" : "Entfernt den Eintrag wieder"
        shown.duration = HealthMirror.undoWindow
        shown.onExpire = { model.clearUndo(notice) }
        return shown
    }
}
