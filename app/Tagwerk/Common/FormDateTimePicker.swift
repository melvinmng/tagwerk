import SwiftUI

/// The compact picker right-aligns the time below the date at accessibility sizes.
/// Keep both native controls on the same leading edge when they wrap, with one shared value.
struct FormDateTimePicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.labelsVisibility) private var labels
    let title: LocalizedStringResource
    @Binding var selection: Date
    var includesTime = true
    var latest: Date?
    var identifier: String?

    var body: some View {
        if includesTime && typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                if labels != .hidden {
                    Text(title).accessibilityHidden(true)
                }
                WrappingRowLayout(spacing: 6) {
                    picker(.date, label: Text(title))
                        .accessibilityIdentifier("\(identifier ?? "moment").date")
                    picker(.hourAndMinute, label: Text("\(Text(title)) · Uhrzeit"))
                        .accessibilityIdentifier("\(identifier ?? "moment").time")
                }
                .labelsHidden()
                .datePickerStyle(.compact)
            }
        } else {
            let control = picker(includesTime ? [.date, .hourAndMinute] : [.date], label: Text(title))
            if let identifier {
                control.accessibilityIdentifier(identifier)
            } else {
                control
            }
        }
    }

    @ViewBuilder private func picker(_ components: DatePickerComponents, label: Text) -> some View {
        if let latest {
            DatePicker(selection: $selection, in: ...latest, displayedComponents: components) { label }
        } else {
            DatePicker(selection: $selection, displayedComponents: components) { label }
        }
    }
}
