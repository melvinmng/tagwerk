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
                WrappingActionButton(title: String(localized: "Vermerk entfernen"),
                                      identifier: AccessibilityID.Waiting.removeDetached(mark.title), action: onRemove)
                if let url = mark.url {
                    WrappingActionButton(title: String(localized: "Auf GitHub öffnen")) { openURL(url) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Waiting.detached(mark.title))
    }
}
