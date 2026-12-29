import SwiftUI
import TagwerkCore

/// The goals beyond the basic ones, and the plans that held before (decision ZI5b). Edits create a plan that holds from today, like
/// the basic goals on the page before.
struct GoalPlanView: View {
    let editor: GoalPlanEditor
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale

    private func goal(_ keyPath: WritableKeyPath<GoalPlan, Int?>, orStart start: Int) -> Binding<Int> {
        Binding(get: { editor.plan[keyPath: keyPath] ?? start }, set: { editor.set(keyPath, to: $0) })
    }

    private func isOn(_ keyPath: WritableKeyPath<GoalPlan, Int?>, start: Int) -> Binding<Bool> {
        Binding(get: { editor.plan[keyPath: keyPath] != nil }, set: { editor.set(keyPath, to: $0 ? start : nil) })
    }

    /// The start of a new target: the 7-day mean of the weight or, without one, the last weight.
    private var startWeight: Double { environment.capture.weightOverview.mean ?? environment.capture.weightOverview.latest ?? 75 }

    var body: some View {
        let calendar = environment.capture.calendar
        Form {
            GoalPlanningEntries(offer: .planOnly)
            Section {
                WrappingToggle("Kohlenhydrate-Ziel", isOn: isOn(\.carbsGrams, start: 250))
                if editor.plan.carbsGrams != nil {
                    ValueStepper("Kohlenhydrate", value: goal(\.carbsGrams, orStart: 250), in: GoalRanges.carbsGrams, step: 5, unit: "g") {
                        IntakeFormat.grams(Double($0), estimated: false)
                    }
                    .belowNamedSwitch()
                }
                WrappingToggle("Fett-Ziel", isOn: isOn(\.fatGrams, start: 70))
                if editor.plan.fatGrams != nil {
                    ValueStepper("Fett", value: goal(\.fatGrams, orStart: 70), in: GoalRanges.fatGrams, step: 5, unit: "g") {
                        IntakeFormat.grams(Double($0), estimated: false)
                    }
                    .belowNamedSwitch()
                }
            } header: {
                Text("Kohlenhydrate und Fett")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Diese Ziele gelten für einen Tag ohne angerechnete Aktivität. Mit angerechneter Aktivität wachsen Kohlenhydrate und Fett im Verhältnis ihrer Kalorien; Eiweiß und Ballaststoffe bleiben fest.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                WrappingToggle("Ballaststoff-Ziel", isOn: isOn(\.fiberGrams, start: 30))
                if editor.plan.fiberGrams != nil {
                    ValueStepper("Ballaststoffe", value: goal(\.fiberGrams, orStart: 30), in: GoalRanges.fiberGrams, step: 1, unit: "g") {
                        IntakeFormat.grams(Double($0), estimated: false)
                    }
                    .belowNamedSwitch()
                }
                WrappingToggle("Zucker-Obergrenze", isOn: isOn(\.sugarLimitGrams, start: 50))
                if editor.plan.sugarLimitGrams != nil {
                    ValueStepper("Zucker, höchstens", value: goal(\.sugarLimitGrams, orStart: 50), in: GoalRanges.sugarLimitGrams, step: 5, unit: "g") {
                        IntakeFormat.grams(Double($0), estimated: false)
                    }
                    .belowNamedSwitch()
                }
            } header: {
                Text("Ballaststoffe und Zucker")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Ohne Ziel zeigt die Karte „Nährwerte“ nur den Wert. Zucker hat eine Obergrenze: Darüber wird der Balken orange.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                WrappingToggle("Zielgewicht", isOn: Binding(get: { editor.plan.targetWeightKg != nil },
                                                    set: { editor.set(\.targetWeightKg, to: $0 ? WeightRules.clamped(startWeight) : nil) }))
                    .accessibilityIdentifier("targetWeightEnabled")
                if let target = editor.plan.targetWeightKg {
                    ValueStepper("Zielgewicht", value: Binding(get: { target }, set: { editor.set(\.targetWeightKg, to: WeightRules.clamped($0)) }),
                                 in: GoalRanges.targetWeightKg, step: WeightRules.stepKilograms,
                                 kind: .decimal(fractionDigits: 1), unit: "kg") { WeightFormat.kilograms($0) }
                        .belowNamedSwitch()
                }
            } header: {
                Text("Gewicht")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Das Zielgewicht erscheint als gestrichelte Linie im Gewichtsverlauf, bei „Verlauf und Ziele“. Es ändert dein Tagesbudget nicht.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                LabeledContent("Gilt ab") {
                    Text(DateText.numericDate(editor.plan.validFrom, calendar: calendar, locale: locale))
                        .foregroundStyle(.secondaryText)
                }
                ForEach(editor.earlierPlanRanges) { earlier in
                    NavigationLink {
                        EarlierGoalPlanView(earlier: earlier, calendar: calendar) {
                            editor.reuse(earlier)
                            environment.capture.refreshGoalFigures()
                        }
                    } label: {
                        AdaptiveValueRow {
                            Text("Bis \(DateText.numericDate(earlier.lastDay, calendar: calendar, locale: locale))")
                                .fixedSize(horizontal: false, vertical: true)
                        } value: {
                            Text(IntakeFormat.kcal(Double(earlier.plan.kcal), estimated: false, locale: locale))
                                .monospacedDigit()
                                .foregroundStyle(.secondaryText)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Capture.earlierGoalPlan)
                }
            } header: {
                Text("Zielstände")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Eine Änderung gilt ab heute. Frühere Tage, auch im Wochenrückblick, rechnen mit dem Stand, der damals galt.")
                    .foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Weitere Ziele")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct EarlierGoalPlanView: View {
    let earlier: GoalPlanEditor.EarlierPlan
    let calendar: Calendar
    let onReuse: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var confirmsReuse = false

    var body: some View {
        let plan = earlier.plan
        Form {
            Section {
                goalValue("Gilt ab", DateText.numericDate(plan.validFrom, calendar: calendar, locale: locale))
                goalValue("Gilt bis", DateText.numericDate(earlier.lastDay, calendar: calendar, locale: locale))
            }
            Section {
                goalValue("Kalorien (Grundziel)", kcal(plan.kcal))
                goalValue("Wasser", String(localized: "\(plan.waterMilliliters) ml"))
                goalValue("Eiweiß", grams(plan.proteinGrams))
                goalValue("Kohlenhydrate", grams(plan.carbsGrams))
                goalValue("Fett", grams(plan.fatGrams))
                goalValue("Ballaststoffe", grams(plan.fiberGrams))
                goalValue("Zucker-Obergrenze", grams(plan.sugarLimitGrams))
            } header: {
                Text("Ernährung").foregroundStyle(.secondaryText)
            }
            Section {
                goalValue("Schritte pro Tag", plan.stepsPerDay == 0 ? nil : IntakeFormat.steps(plan.stepsPerDay, locale: locale))
                goalValue("Training pro Woche", plan.workoutMinutesPerWeek == 0 ? nil : IntakeFormat.duration(minutes: plan.workoutMinutesPerWeek))
                goalValue("Aktivitätsenergie pro Tag", plan.activeKcalPerDay == 0 ? nil : kcal(plan.activeKcalPerDay))
            } header: {
                Text("Aktivität").foregroundStyle(.secondaryText)
            }
            Section {
                goalValue("Zielgewicht", plan.targetWeightKg.map { WeightFormat.kilograms($0, locale: locale) })
                goalValue("Gewichtsänderung pro Woche", plan.paceKgPerWeek.map { WeightFormat.changePerWeek($0, locale: locale) })
            } header: {
                Text("Gewicht").foregroundStyle(.secondaryText)
            }
            Section {
                Button("Ab heute übernehmen") { confirmsReuse = true }
            }
        }
        .navigationTitle("Früherer Zielstand")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Zielstand übernehmen?", isPresented: $confirmsReuse) {
            Button("Abbrechen", role: .cancel) {}
            Button("Ab heute übernehmen") {
                onReuse()
                dismiss()
            }
        } message: {
            Text("Die ausgewählten Ziele gelten ab heute. Frühere Tage behalten ihren Zielstand.")
        }
    }

    private func goalValue(_ label: LocalizedStringKey, _ value: String?) -> some View {
        AdaptiveValueRow {
            Text(label).fixedSize(horizontal: false, vertical: true)
        } value: {
            Text(value ?? String(localized: "Aus"))
                .monospacedDigit()
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func kcal(_ value: Int) -> String {
        IntakeFormat.kcal(Double(value), estimated: false, locale: locale)
    }

    private func grams(_ value: Int?) -> String? {
        value.map { IntakeFormat.grams(Double($0), estimated: false) }
    }
}
