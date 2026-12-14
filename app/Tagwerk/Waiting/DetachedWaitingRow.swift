import SwiftUI
import TagwerkCore
import UIKit

/// The hint row of a waiting mark whose task is gone from the lists (WA9a): completed or deleted outside of Tagwerk, handed over to
/// someone else, or out of every project. It keeps the stored title, says why, and offers "Vermerk entfernen" (and, with a link,
/// "Auf GitHub öffnen"). It is not selectable and has no context menu.
struct DetachedWaitingRow: View {
    let mark: WaitingMarkValue
    let today: PlanDay
    let calendar: Calendar
    let onRemove: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "hourglass").foregroundStyle(.secondaryText).accessibilityHidden(true)
                WrappingTextLabel(text: mark.title.isEmpty ? String(localized: "Aufgabe") : mark.title)
            }
            WrappingTextLabel(text: WaitingText.detachedReason(mark), style: .caption1,
                              color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
            if mark.detachedReason == .handedOver {
                Text("Stand beim Vergeben").font(.caption2).foregroundStyle(.secondaryText)
            }
            WrappingTextLabel(text: WaitingText.detachedBadge(mark, today: today, calendar: calendar), style: .caption1,
                              color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
            let actionsLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 16))
            actionsLayout {
                DetachedWaitingAction(title: String(localized: "Vermerk entfernen"),
                                      identifier: AccessibilityID.Waiting.removeDetached(mark.title), action: onRemove)
                if let url = mark.url {
                    DetachedWaitingAction(title: String(localized: "Auf GitHub öffnen")) { openURL(url) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Waiting.detached(mark.title))
    }
}

/// A separate system button gives each action its own accessibility frame and wraps its title at large text sizes.
private struct DetachedWaitingAction: UIViewRepresentable {
    let title: String
    var identifier: String? = nil
    let action: () -> Void

    private static let tap = UIAction.Identifier("waiting.detached.tap")

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.contentHorizontalAlignment = .leading
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.lineBreakMode = .byWordWrapping
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.setTitle(title, for: .normal)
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
