import SwiftUI
import TagwerkCore

/// Month calendar to jump to a day or week (mockup A1, PK2, EK1), shared by "Planen", "Erfassen" and the review.
/// `latest` limits the choice (only back in time in "Erfassen"); picking closes the popover.
struct DateJumpPopover: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    let selected: PlanDay
    let today: PlanDay
    var latest: PlanDay?
    let calendar: Calendar
    let todayTitle: LocalizedStringKey
    var secondaryTitle: LocalizedStringKey?
    var onSecondary: (() -> Void)?
    var onToday: (() -> Void)?
    let onPick: (PlanDay) -> Void

    var body: some View {
        Group {
            if verticalSize == .compact || typeSize.isAccessibilitySize {
                ScrollView { calendarContent }.frame(idealHeight: 450)
            } else {
                calendarContent
            }
        }
        .frame(minWidth: 296, idealWidth: 336)
        .presentationCompactAdaptation(.popover)
    }

    private var calendarContent: some View {
        VStack(spacing: 8) {
            picker
                .datePickerStyle(.graphical)
                .environment(\.calendar, calendar)
            let actions = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 12))
            actions {
                Button {
                    if let onToday { onToday() } else { onPick(today) }
                } label: { Text(todayTitle).touchTargetLabel() }
                if let secondaryTitle, let onSecondary {
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Button(action: onSecondary) { Text(secondaryTitle).touchTargetLabel() }
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
    }

    @ViewBuilder
    private var picker: some View {
        if let latest {
            DatePicker("Datum", selection: date, in: ...latest.startDate(in: calendar), displayedComponents: .date)
        } else {
            DatePicker("Datum", selection: date, displayedComponents: .date)
        }
    }

    private var date: Binding<Date> {
        Binding(get: { selected.startDate(in: calendar) },
                set: { onPick(PlanDay(date: $0, calendar: calendar)) })
    }
}
