import SwiftUI
import TagwerkCore

/// Einstellungen › Fokus-Timer (plan P3, #161, #162; FO12b): templates, durations, Pomodoro, the start sheet, the
/// collection and the use of measured effort in the planning.
struct FocusSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    /// "Eigene" stays selected while the user edits values that happen to match a template.
    @State private var isCustom: Bool?

    private var presetSelection: Binding<FocusPreset> {
        Binding(get: {
            (isCustom ?? (FocusPreset.matching(environment.settings.focusTimerSettings) == .custom)) ? .custom
                : FocusPreset.matching(environment.settings.focusTimerSettings)
        }, set: { preset in
            isCustom = preset == .custom
            environment.settings.focusTimerSettings = preset.applied(to: environment.settings.focusTimerSettings)
        })
    }

    // Observe only writes from the controls, never restored or synchronized model values.
    private func timerSelection<Value: Equatable>(_ selection: Binding<Value>) -> Binding<Value> {
        Binding(get: { selection.wrappedValue }, set: { value in
            if value != selection.wrappedValue { AppTelemetry.client.record(.focusSettings) }
            selection.wrappedValue = value
        })
    }

    var body: some View {
        @Bindable var settings = environment.settings
        let planned = FocusTimerRules.plannedMinutes(for: settings.focusTimerSettings)
        Form {
            Section {
                AdaptiveSegments(title: "Vorlage", selection: timerSelection(presetSelection), options: FocusPreset.allCases) {
                    switch $0 {
                    case .classic: Text(verbatim: "25 / 5")
                    case .long: Text(verbatim: "50 / 10")
                    case .custom: Text("Eigene")
                    }
                }
                WrappingToggle("Pomodoro (Runden mit Pausen)", isOn: timerSelection($settings.focusUsesPomodoro))
                ValueStepper("Fokus", value: timerSelection($settings.focusWorkMinutes), in: 5...120, step: 5, kind: .durationMinutes,
                             unit: "min", display: ValueStepper.minutesText)
                if settings.focusUsesPomodoro {
                    ValueStepper("Pause", value: timerSelection($settings.focusShortBreakMinutes), in: 1...30, kind: .durationMinutes,
                                 unit: "min", display: ValueStepper.minutesText)
                    ValueStepper("Lange Pause", value: timerSelection($settings.focusLongBreakMinutes), in: 5...60, step: 5, kind: .durationMinutes,
                                 unit: "min", display: ValueStepper.minutesText)
                    ValueStepper("Runden", value: timerSelection($settings.focusRounds), in: 1...8) { "\($0)" }
                }
            } footer: {
                Text("Mit Pomodoro wechseln sich Fokus und Pause ab, nach der letzten Runde folgt die lange Pause. Ohne Pomodoro läuft eine einzelne Fokuszeit. Ein Zeitblock ohne Pomodoro setzt die Fokuszeit auf seine Restlänge.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                durationRow(Text("Fokuszeit"), minutes: planned.focus)
                durationRow(Text("Pausen gesamt"), minutes: planned.breaks)
                durationRow(Text("Gesamtdauer"), minutes: planned.total)
            }

            Section {
                Toggle("Dauer beim Start fragen", isOn: timerSelection($settings.focusAsksDurationAtStart))
                FocusProfilePreferenceLink()
            } footer: {
                Text("In der App kannst du die Dauer vor dem Start ändern. Siri, Kontrollzentrum und Kurzbefehle verwenden das vorgewählte Profil oder die Werte von oben.")
                    .foregroundStyle(.secondaryText)
            }

            if environment.focus.shield.usesProfile {
                Section {
                    Text("Für diese Sitzung gilt nur die App-Auswahl des Fokusprofils.").foregroundStyle(.secondaryText)
                } header: {
                    Text("App-Sperre").foregroundStyle(.secondaryText)
                }
            } else {
                FocusShieldSection(shield: environment.focus.shield)
            }

            Section {
                NavigationLink {
                    FocusCollectionView()
                } label: {
                    LabeledContent("Sammlung ansehen") {
                        Text(verbatim: FocusTimerText.collectionSummary(collectionSummary))
                            .foregroundStyle(.secondaryText)
                    }
                }
            } header: {
                Text("Sammlung")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                Toggle("Erfahrungswerte in der Planung nutzen", isOn: $settings.effortHistoryInPlanning)
            } header: {
                Text("Planung")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Tagwerk misst den Aufwand beim Abhaken aus den Zeitblöcken der Aufgabe. Fokus-Timer-Zeit zählt nur, soweit sie außerhalb dieser Blöcke liegt, ohne Zeitblock zählt sie allein. Die einzelnen Messwerte gehen nicht an ChatGPT. Ist der Schalter an, geht bei der KI-Planung je Aufgabe nur eine erwartete Dauer in Minuten mit, keine Labels und keine Statistik.")
                    .foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Fokus-Timer")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func durationRow(_ title: Text, minutes: Int) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout())
        let duration = Measurement(value: Double(minutes), unit: UnitDuration.minutes)
        return layout {
            title
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Text("\(minutes) min")
                .foregroundStyle(.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(duration, format: .measurement(width: .wide, usage: .asProvided)))
    }

    private var collectionSummary: FocusCollectionSummary {
        FocusReward.summary(of: environment.focusStore.finishedSessions().compactMap(\.piece))
    }
}
