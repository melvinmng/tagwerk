import SwiftUI
import TagwerkCore

/// The hint row of a waiting mark whose task is gone from the lists (WA9a): completed or deleted outside of Tagwerk, handed over to
/// someone else, or out of every project. It keeps the stored title, says why, and offers "Vermerk entfernen" (and, with a link,
/// "Auf GitHub öffnen"). It is not selectable and has no context menu.
struct DetachedWaitingRow: View {
    let mark: WaitingMarkValue
    let today: PlanDay
    let calendar: Calendar
    let onRemove: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "hourglass").foregroundStyle(.secondaryText).accessibilityHidden(true)
                Text(mark.title.isEmpty ? String(localized: "Aufgabe") : mark.title).font(.body)
            }
            Text(WaitingText.detachedReason(mark)).font(.caption).foregroundStyle(.secondaryText)
            if mark.detachedReason == .handedOver {
                Text("Stand beim Vergeben").font(.caption2).foregroundStyle(.secondaryText)
            }
            Text(WaitingText.detachedBadge(mark, today: today, calendar: calendar)).font(.caption).foregroundStyle(.secondaryText)
            HStack(spacing: 16) {
                Button("Vermerk entfernen", action: onRemove)
                    .accessibilityIdentifier(AccessibilityID.Waiting.removeDetached(mark.title))
                if let url = mark.url {
                    Button("Auf GitHub öffnen") { openURL(url) }
                }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Waiting.detached(mark.title))
    }
}
