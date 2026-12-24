import SwiftUI

struct PlanningChoiceStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    enum Tone { case standard, assistant, prominent }

    var tone: Tone = .standard

    private var ink: Color {
        switch tone {
        case .standard: .primary
        case .assistant: .assistantAccent
        case .prominent: Color(.systemBackground)
        }
    }

    private var surface: Color {
        switch tone {
        case .standard: Color.secondary.opacity(0.13)
        case .assistant: Color.assistantAccent.opacity(0.12)
        case .prominent: .primary
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(surface, in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.45)
    }
}

/// The label reports its natural width to the paired layout and wraps without clipping in a column.
struct PlanningChoiceLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let symbol: String
    var ink: Color = .primary

    var body: some View {
        if typeSize.isAccessibilitySize {
            // A self-sizing List cell may measure a bridged multiline label before
            // it has a width. Let SwiftUI report the full height of the stacked choice.
            Text(verbatim: title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: 8) {
                Image(systemName: symbol).accessibilityHidden(true)
                WrappingTextLabel(text: title, style: .subheadline, color: UIColor(ink),
                                  compact: true, bold: true, alignment: .center)
            }
        }
    }
}
