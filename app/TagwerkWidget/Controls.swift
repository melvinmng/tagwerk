import AppIntents
import Foundation
import SwiftUI
import TagwerkCore
import WidgetKit

// The controls of Tagwerk for Control Center, the lock screen and the Action button (#167). They show generic
// texts only: no habit name, no figures of the day, no task title (see `ControlText`).
// The opening controls run `ControlOpenIntent`: `OpenURLIntent` with the private `tagwerk://` scheme does not open the app
// from a control.

/// "Wasser": a tap adds the configured amount (250 ml by default) without opening the app.
struct WaterControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: ControlKind.water, intent: WaterControlConfiguration.self) { configuration in
            ControlWidgetButton(action: ControlLogWaterIntent(milliliters: configuration.milliliters)) {
                Label(ControlText.waterLabel(milliliters: configuration.milliliters), systemImage: "drop.fill")
            }
        }
        .displayName(ControlText.waterName)
        .description(ControlText.waterDescription)
    }
}

struct WaterControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Wasser"

    @Parameter(title: "Menge (ml)", default: 250, inclusiveRange: (50, 1000))
    var milliliters: Int
}

/// "Gewohnheit": a tap checks the chosen habit off for today. The habit's name is only shown in the configuration
/// dialog, which the system opens when the control is added; the control itself stays generic.
struct HabitControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: ControlKind.habit, intent: HabitControlConfiguration.self) { configuration in
            ControlWidgetButton(action: ControlCheckHabitIntent(habit: configuration.habit)) {
                Label(ControlText.habitName, systemImage: Self.symbol(of: configuration.habit))
            }
        }
        .displayName(ControlText.habitName)
        .description(ControlText.habitDescription)
        .promptsForUserConfiguration()
    }

    /// The habit's symbol, or a check mark while none is chosen or the symbol did not come along.
    private static func symbol(of habit: HabitEntity?) -> String {
        guard let symbol = habit?.symbol, !symbol.isEmpty else { return "checkmark.circle" }
        return symbol
    }
}

struct HabitControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Gewohnheit"

    @Parameter(title: "Gewohnheit")
    var habit: HabitEntity?
}

/// "Notiz diktieren": opens a new note in Brain Dump with the recording running.
struct DictateControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.dictate) {
            ControlWidgetButton(action: ControlOpenIntent(route: .notesDictate)) {
                Label(ControlText.dictateName, systemImage: "mic.fill")
            }
        }
        .displayName(ControlText.dictateName)
        .description(ControlText.dictateDescription)
    }
}

/// "Fokus": starts a free focus session or ends the running one. The value comes from the state the app keeps in the
/// App Group; it never names the task.
struct FocusControl: ControlWidget {
    struct Provider: ControlValueProvider {
        var previewValue: Bool { false }

        func currentValue() async throws -> Bool {
            ControlState.live()?.isFocusOn(at: .now) ?? false
        }
    }

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.focus, provider: Provider()) { isOn in
            ControlWidgetToggle(isOn: isOn, action: ControlSetFocusIntent()) {
                Label(ControlText.focusName, systemImage: "timer")
            } valueLabel: { isOn in
                Text(isOn ? ControlText.focusOn : ControlText.focusOff)
            }
        }
        .displayName(ControlText.focusName)
        .description(ControlText.focusDescription)
    }
}

/// A separate toggle changes only the next start. The profile name stays in the configuration dialog.
struct FocusProfileControl: ControlWidget {
    struct Snapshot: Sendable {
        let id: UUID?
        let selected: Bool
    }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: FocusProfileControlConfiguration) -> Snapshot {
            Snapshot(id: configuration.profile?.id, selected: false)
        }

        func currentValue(configuration: FocusProfileControlConfiguration) async throws -> Snapshot {
            let id = configuration.profile?.id
            return Snapshot(id: id, selected: id != nil && ControlState.live()?.focusProfiles().selectedID == id)
        }
    }

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: ControlKind.focusProfile, provider: Provider()) { value in
            ControlWidgetToggle(isOn: value.selected, action: ControlSetProfileIntent(id: value.id)) {
                Label(ControlText.profileName, systemImage: "person.crop.circle")
            } valueLabel: { selected in
                Text(selected ? ControlText.profileSelected : ControlText.focusOff)
            }
        }
        .displayName(ControlText.profileName)
        .description(ControlText.profileDescription)
        .promptsForUserConfiguration()
    }
}

struct FocusProfileControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Fokusprofil"

    @Parameter(title: "Fokusprofil")
    var profile: FocusProfileEntity?
}

/// "Erfassen": opens the capture tab.
struct CaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.capture) {
            ControlWidgetButton(action: ControlOpenIntent(route: .capture)) {
                Label(ControlText.captureName, systemImage: "plus.circle")
            }
        }
        .displayName(ControlText.captureName)
        .description(ControlText.captureDescription)
    }
}

/// "Tagesroutine": the app decides when it opens: the morning start before noon, the wrap-up otherwise.
struct RoutineControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.routine) {
            ControlWidgetButton(action: ControlOpenIntent(route: .routineNow)) {
                Label(ControlText.routineName, systemImage: "sun.horizon")
            }
        }
        .displayName(ControlText.routineName)
        .description(ControlText.routineDescription)
    }
}

/// "Einkaufsliste": opens the shopping list.
struct ShoppingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.shopping) {
            ControlWidgetButton(action: ControlOpenIntent(route: .shopping)) {
                Label(ControlText.shoppingName, systemImage: "cart")
            }
        }
        .displayName(ControlText.shoppingName)
        .description(ControlText.shoppingDescription)
    }
}
