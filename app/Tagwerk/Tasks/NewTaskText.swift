import Foundation
import TagwerkCore

/// Keep the original text with the editable fields for the lifetime of one sheet.
struct NewTaskText {
    private let initialTitle: String
    private let initialNotes: String
    var title: String
    var notes: String

    init(title: String?, notes: String?, url: URL?) {
        initialTitle = title ?? ""
        initialNotes = NewTaskPrefill.notes(text: notes, url: url) ?? ""
        self.title = initialTitle
        self.notes = initialNotes
    }

    var hasPrefilledTitle: Bool { !initialTitle.isEmpty }

    enum Dismissal {
        case blocked, confirm, immediate
    }

    func dismissal(isSaving: Bool, alreadyCreated: Bool) -> Dismissal {
        if isSaving { return .blocked }
        if alreadyCreated { return .immediate }
        return title != initialTitle || notes != initialNotes ? .confirm : .immediate
    }
}
