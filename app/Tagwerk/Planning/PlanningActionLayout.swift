import SwiftUI

/// Assign equal widths only when both actions fit at their natural size. Keep each action in the
/// hierarchy once so a layout change never creates an extra sheet or an extra accessibility element.
struct PlanningActionLayout: Layout {
    private let gap: CGFloat = 8

    static func fitsSideBySide(width: CGFloat, gap: CGFloat, idealWidths: [CGFloat]) -> Bool {
        idealWidths.count == 2 && idealWidths.allSatisfy { $0 <= (width - gap) / 2 }
    }

    private func arrangement(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        let natural = (widths.max() ?? 0) * CGFloat(widths.count) + (widths.count > 1 ? gap : 0)
        let available = width.flatMap { $0.isFinite ? $0 : nil } ?? natural
        let paired = Self.fitsSideBySide(width: available, gap: gap, idealWidths: widths)
        let column = paired ? (available - gap) / 2 : available
        var frames: [CGRect] = []
        var bottom: CGFloat = 0
        for view in subviews {
            let height = view.sizeThatFits(ProposedViewSize(width: column, height: nil)).height
            let x = paired && !frames.isEmpty ? column + gap : 0
            let y = paired || frames.isEmpty ? 0 : bottom + gap
            frames.append(CGRect(x: x, y: y, width: column, height: height))
            bottom = max(bottom, y + height)
        }
        return (CGSize(width: available, height: bottom), frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrangement(width: bounds.width, subviews: subviews).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }
}

struct PlanningChoiceStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var assistant = false

    func makeBody(configuration: Configuration) -> some View {
        let ink = assistant ? Color.assistantAccent : Color.primary
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background((assistant ? ink : Color.secondary).opacity(assistant ? 0.12 : 0.13),
                        in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.45)
    }
}
