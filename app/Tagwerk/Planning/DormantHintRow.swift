import SwiftUI
import TagwerkCore
import UIKit

/// The line at the end of today's day page: "4 wartende Aufgaben ruhen", with the nearest follow-up day and the button "Anzeigen" that
/// opens the task list at the section "Warte auf". It tells where the resting tasks went; they are not part of the plan.
struct DormantHintRow: View {
    let count: Int
    let nextFollowUp: PlanDay?
    let calendar: Calendar
    let onShow: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
        layout {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: "hourglass").accessibilityHidden(true)
                    WrappingTextLabel(text: DayWaitingText.hintTitle(count: count),
                                      identifier: AccessibilityID.PlanWaiting.waitingHint)
                }
                if let next = DayWaitingText.hintNextFollowUp(nextFollowUp, calendar: calendar) {
                    WrappingTextLabel(text: next, style: .caption1, color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
                }
            }
            WrappingActionButton(title: String(localized: "Anzeigen"), identifier: AccessibilityID.PlanWaiting.hintShow, action: onShow)
                .fixedSize(horizontal: !isLarge, vertical: false)
        }
    }
}
