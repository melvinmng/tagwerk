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
    var alignment: NSTextAlignment = .natural
    var richText: AttributedString?
    var digitWeight: UIFont.Weight?
    var spokenText: String?

    /// Preserve emphasized phrases, including their translated position, when a paragraph wraps.
    static func paragraph(_ resource: LocalizedStringResource) -> Self {
        let paragraph = AttributedString(localized: resource)
        return Self(text: String(paragraph.characters), richText: paragraph)
    }

    static func footnote(_ text: LocalizedStringResource) -> Self {
        Self(text: String(localized: text), style: .footnote, color: UIColor(Color.secondaryText))
    }

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.adjustsFontForContentSizeCategory = true
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        label.numberOfLines = lineLimit
        label.textAlignment = alignment
        label.lineBreakMode = lineLimit == 0 ? .byWordWrapping : .byTruncatingTail
        label.text = text
        label.textColor = color
        label.accessibilityIdentifier = identifier
        label.accessibilityLabel = spokenText
        // The host can override the system size for just this view, including in an extension.
        let category = UIContentSizeCategory(context.environment.dynamicTypeSize)
        if label.traitCollection.preferredContentSizeCategory != category {
            label.traitOverrides.preferredContentSizeCategory = category
            label.font = font(compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        } else {
            label.font = font(compatibleWith: label.traitCollection)
        }
        guard let descriptor = label.font.fontDescriptor.withSymbolicTraits(.traitBold) else { return }
        let emphasis = UIFont(descriptor: descriptor, size: 0)
        if bold { label.font = emphasis }
        if var paragraph = richText {
            paragraph.uiKit.font = label.font
            for run in paragraph.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
                paragraph[run.range].uiKit.font = emphasis
            }
            label.attributedText = NSAttributedString(paragraph)
        }
    }

    /// Keep the text style's scaling curve when using tabular figures for times and amounts.
    func font(compatibleWith traits: UITraitCollection) -> UIFont {
        guard let digitWeight else { return .preferredFont(forTextStyle: style, compatibleWith: traits) }
        let standard = UITraitCollection(preferredContentSizeCategory: .large)
        let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: standard).pointSize
        let digits = UIFont.monospacedDigitSystemFont(ofSize: size, weight: digitWeight)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: digits, compatibleWith: traits)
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
