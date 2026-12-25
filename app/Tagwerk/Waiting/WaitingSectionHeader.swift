import SwiftUI

/// The head of the section "Nachfassen" at the top of the task list: a title and the number of rows.
struct FollowUpSectionHeader: View {
    let count: Int

    var body: some View {
        WaitingSectionTitle(title: "Nachfassen", count: count)
            .foregroundStyle(.secondaryText)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(AccessibilityID.Waiting.followUpHeader)
    }
}

/// The head of the section "Warte auf" at the end of the task list. It is a button that opens and closes the section; the state
/// is `AppSettings.waitingSectionExpanded`, so it survives a restart. A screen reader hears "Warte auf, 4 Aufgaben" and the value
/// "eingeklappt" or "aufgeklappt".
struct WaitingSectionHeader: View {
    let count: Int
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack {
                WaitingSectionTitle(title: "Warte auf", count: count)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.secondaryText)
            // The whole width counts as the button, and at least 44 pt high.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(WaitingText.headerLabel(count: count))
        .accessibilityValue(WaitingText.headerValue(expanded: isExpanded))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(AccessibilityID.Waiting.header)
    }
}

/// Keep the count on the trailing edge so the two sections line up when tasks move between them.
private struct WaitingSectionTitle: View {
    let title: LocalizedStringResource
    let count: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 8) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: "hourglass")
                    .accessibilityHidden(true)
            }
            WrappingTextLabel(text: String(localized: title), style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
            WrappingTextLabel(text: String(count), style: .caption1, color: UIColor(Color.secondaryText),
                              compact: true, digitWeight: .semibold)
                .layoutPriority(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
        }
    }
}
