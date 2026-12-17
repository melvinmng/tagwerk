import SwiftUI
import UIKit

/// A separate system button gives each action its own accessibility frame and wraps its title at large text sizes.
struct WrappingActionButton: UIViewRepresentable {
    let title: String
    var identifier: String? = nil
    var titleColor: UIColor? = nil
    let action: () -> Void

    private static let tap = UIAction.Identifier("wrappingAction.tap")

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.contentHorizontalAlignment = .leading
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.lineBreakMode = .byWordWrapping
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.isEnabled = context.environment.isEnabled
        button.setTitle(title, for: .normal)
        button.setTitleColor(titleColor, for: .normal)
        button.accessibilityIdentifier = identifier
        if let size = UITestMode.dynamicTypeSize {
            let category = UIContentSizeCategory(size)
            button.traitOverrides.preferredContentSizeCategory = category
            button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline,
                                                     compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        } else {
            button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: button.traitCollection)
        }
        button.removeAction(identifiedBy: Self.tap, for: .primaryActionTriggered)
        button.addAction(UIAction(identifier: Self.tap) { _ in action() }, for: .primaryActionTriggered)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        let width = proposal.width ?? max(44, uiView.intrinsicContentSize.width)
        guard width.isFinite, let label = uiView.titleLabel else { return nil }
        let fitting = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: min(width, max(44, ceil(fitting.width))), height: max(44, ceil(fitting.height)))
    }
}
