import SwiftUI
import UIKit

/// A multiline label with its own accessibility frame and the matching system font at every Dynamic Type size.
struct WrappingTextLabel: UIViewRepresentable {
    let text: String
    var style: UIFont.TextStyle = .body
    var color: UIColor = .label
    var identifier: String? = nil
    /// Compact labels share a row with other controls. Wrap at the proposed width without filling unused space.
    var compact = false
    var bold = false
    var lineLimit = 0

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.adjustsFontForContentSizeCategory = true
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        label.numberOfLines = lineLimit
        label.lineBreakMode = lineLimit == 0 ? .byWordWrapping : .byTruncatingTail
        label.text = text
        label.textColor = color
        label.accessibilityIdentifier = identifier
        // The UI test override lives in SwiftUI's environment. UIKit normally inherits the system size.
        if let size = UITestMode.dynamicTypeSize {
            let category = UIContentSizeCategory(size)
            label.traitOverrides.preferredContentSizeCategory = category
            label.font = .preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        } else {
            label.font = .preferredFont(forTextStyle: style, compatibleWith: label.traitCollection)
        }
        if bold, let descriptor = label.font.fontDescriptor.withSymbolicTraits(.traitBold) {
            label.font = UIFont(descriptor: descriptor, size: 0)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: compact ? min(width, ceil(fitted.width)) : width, height: ceil(fitted.height))
    }
}

/// Keep the entire label legible next to the switch and expose one native toggle to VoiceOver.
struct WrappingToggle: View {
    private let title: LocalizedStringResource
    @Binding private var isOn: Bool

    init(_ title: LocalizedStringResource, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            WrappingTextLabel(text: String(localized: title))
        }
        .accessibilityLabel(Text(title))
    }
}
