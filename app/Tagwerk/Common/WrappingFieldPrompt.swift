import SwiftUI

extension TextField where Label == Text {
    /// Keep a native placeholder and the same accessible name when the field is empty.
    init(form title: LocalizedStringResource, text: Binding<String>, axis: Axis = .horizontal) {
        self.init(title, text: text, prompt: Text(title).foregroundStyle(.secondaryText), axis: axis)
    }
}

/// A one-line native field truncates long prompts. The full prompt can wrap independently
/// while the field keeps its original keyboard, submission and focus behaviour.
struct WrappingFieldPrompt<Field: View>: View {
    private let title: LocalizedStringResource
    private let isEmpty: Bool
    private let field: Field

    init(_ title: LocalizedStringResource, isEmpty: Bool, @ViewBuilder field: () -> Field) {
        self.title = title
        self.isEmpty = isEmpty
        self.field = field()
    }

    var body: some View {
        ZStack(alignment: .leading) {
            if isEmpty {
                WrappingTextLabel(text: String(localized: title), color: UIColor(Color.secondaryText))
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            field
                .accessibilityLabel(Text(title))
                .frame(minHeight: 44)
        }
    }
}
