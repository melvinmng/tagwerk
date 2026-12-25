import SwiftUI

/// The mark under a task title: an hourglass and the text. The warning tone of a due follow-up never stands alone; the symbol and
/// the words ("Nachfassen heute", "Nachfassen seit Fr.") carry the meaning too.
struct WaitingBadgeLabel: View {
    let badge: WaitingBadge

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "hourglass")
                .imageScale(.small)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
            WrappingTextLabel(text: badge.text, style: .caption1,
                              color: UIColor(badge.isDue ? Color.orangeText : Color.secondaryText), compact: true)
        }
        .foregroundStyle(badge.isDue ? Color.orangeText : Color.secondaryText)
    }
}
