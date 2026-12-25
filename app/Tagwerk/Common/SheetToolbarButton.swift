import SwiftUI

/// Standard navigation actions keep their accessible names even when the editor title is long.
/// Actions with consequences such as discarding or restoring data use their own explicit text.
struct SheetToolbarButton: View {
    enum Kind {
        case cancel, close, save, done, add, apply, create

        var title: LocalizedStringResource {
            switch self {
            case .cancel: "Abbrechen"
            case .close: "Schließen"
            case .save: "Sichern"
            case .done: "Fertig"
            case .add: "Hinzufügen"
            case .apply: "Übernehmen"
            case .create: "Anlegen"
            }
        }

        var symbol: String {
            switch self {
            case .cancel, .close: "xmark"
            case .save, .done, .add, .apply, .create: "checkmark"
            }
        }
    }

    let kind: Kind
    let action: () -> Void

    init(_ kind: Kind, action: @escaping () -> Void) {
        self.kind = kind
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label { Text(kind.title) } icon: { Image(systemName: kind.symbol) }
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel(Text(kind.title))
        .accessibilityShowsLargeContentViewer()
    }
}
