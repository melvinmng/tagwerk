import SwiftUI
import TagwerkCore

/// The order of the chips, read once when the wrap-up opens. A tap moves the person to another level of the lamp, which must not move
/// the chip under the finger. A class that is not observed: filling it while the view is built changes no view.
@MainActor
private final class FriendEveningOrder {
    var ids: [UUID]?
}

/// "Wen hast du heute gesehen?" (design §7.5, KA8b): up to eight chips in the order of urgency. A tap writes a meeting for the day of the
/// wrap-up and marks the chip, a second tap takes the entry away. A long press offers "Telefoniert" and "Geschrieben" (also as
/// actions for VoiceOver). "Andere …" opens the page "Freunde" once the sheet is closed. Shown only with people and with the switch
/// on, and never for a day that lies ahead.
struct FriendEveningSection: View {
    let model: FriendEveningModel
    let day: PlanDay
    /// Whether the sheet is the wrap-up of the routine day ("heute"); an earlier day names its date instead.
    let isRoutineDay: Bool
    let calendar: Calendar
    let onOther: () -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var order = FriendEveningOrder()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if model.isVisible(for: day) {
            let ids = resolvedOrder()
            let chips = model.chips(order: ids, day: day)
            Section {
                layout {
                    ForEach(chips) { chip in chipButton(chip) }
                    otherButton
                }
            } header: {
                Text(header).foregroundStyle(.secondaryText)
            } footer: {
                Text(footer).foregroundStyle(.secondaryText)
            }
        }
    }

    private func resolvedOrder() -> [UUID] {
        if let ids = order.ids { return ids }
        let ids = model.chipOrder()
        order.ids = ids
        return ids
    }

    /// The chips wrap onto several lines; at accessibility text sizes they stand one below the other.
    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                            : AnyLayout(WrappingRowLayout(spacing: 8))
    }

    private var header: String {
        if isRoutineDay { return String(localized: "Wen hast du heute gesehen?") }
        let dayText = FriendText.entryDayText(day, today: day, calendar: calendar, locale: .current)
        return String(localized: "Wen hast du am \(dayText) gesehen?")
    }

    private var footer: String {
        isRoutineDay
            ? String(localized: "Tippen trägt ein Treffen von heute ein. Lange drücken: telefoniert oder geschrieben.")
            : String(localized: "Tippen trägt ein Treffen für diesen Tag ein. Lange drücken: telefoniert oder geschrieben.")
    }

    // MARK: Chips

    private func chipButton(_ chip: FriendEveningChip) -> some View {
        // A `Menu` with a primary action: a tap marks the chip, a long press opens the menu of this chip. A `contextMenu` on a button
        // inside one row of a form belongs to the whole row (run 49000004102: the menu of the first chip opened for another chip).
        Menu {
            Button("Telefoniert", systemImage: "phone") { model.log(.called, for: chip.id, on: day, undo: environment.undo) }
            Button("Geschrieben", systemImage: "message") { model.log(.wrote, for: chip.id, on: day, undo: environment.undo) }
        } label: {
            HStack(spacing: 6) {
                if chip.isMarked { Image(systemName: "checkmark").font(.caption.weight(.bold)).accessibilityHidden(true) }
                Text(verbatim: chip.title).fontWeight(chip.isMarked ? .semibold : .regular)
            }
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(chipBackground(isMarked: chip.isMarked))
            .contentShape(Capsule())
        } primaryAction: {
            model.toggle(chip.id, on: day, undo: environment.undo)
        }
        // Several controls in one row of a form: each one takes its own tap.
        .menuStyle(.borderlessButton)
        // The label of a menu takes the tint of the app, not the foreground style of its content: with the blue accent the names on the
        // chips failed the contrast audit in dark mode (run 49047373886). The tint of the menu itself is the primary colour.
        .tint(.primary)
        .accessibilityLabel(chip.title)
        .accessibilityValue(chip.isMarked ? String(localized: "eingetragen") : String(localized: "nicht eingetragen"))
        .accessibilityHint(chip.isMarked ? String(localized: "Entfernt alle Einträge ohne Notiz für diesen Tag") : String(localized: "Trägt ein Treffen ein"))
        .accessibilityAddTraits(chip.isMarked ? .isSelected : [])
        .accessibilityAction(named: Text("Telefoniert")) { model.log(.called, for: chip.id, on: day, undo: environment.undo) }
        .accessibilityAction(named: Text("Geschrieben")) { model.log(.wrote, for: chip.id, on: day, undo: environment.undo) }
        .accessibilityIdentifier(AccessibilityID.FriendsEvening.chip(chip.title))
    }

    /// The marked chip has a fill, a frame and a tick, so the state is not only a colour.
    private func chipBackground(isMarked: Bool) -> some View {
        Capsule()
            .fill(isMarked ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemFill))
            .overlay { if isMarked { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
    }

    private var otherButton: some View {
        Button(action: onOther) {
            Text("Andere …")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Capsule().strokeBorder(Color.secondaryText, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(AccessibilityID.FriendsEvening.other)
    }
}
