import SwiftUI
import TagwerkCore

/// The sections at the end of the weekly review (mockup GW1, design §7.9): the habits of the week, a short
/// reflection and the planning of the next week. They stay in a week without any entry. Nothing here leaves the device.
struct WeekReflectionSections: View {
    @Bindable var model: WeekReviewModel
    @Binding var experimentDestination: ExperimentDestination?
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Section {
            if model.habitSummaries.isEmpty {
                Text("In dieser Woche war keine Gewohnheit aktiv.").foregroundStyle(.secondaryText)
            }
            ForEach(model.habitSummaries) { summary in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(summary.habit.name, systemImage: summary.habit.symbol)
                        Spacer()
                        Text(Self.countText(summary)).monospacedDigit().foregroundStyle(.secondaryText)
                    }
                    ProgressView(value: summary.total > 0 ? min(1, Double(summary.done) / Double(summary.total)) : 0)
                        .tint(.green)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Gewohnheiten").foregroundStyle(.secondaryText)
        }

        if environment.modules.isEnabled(.experiments) {
            ExperimentReviewSection(planning: environment.planning, route: $experimentDestination)
        }

        WeekReflectionFields(reflection: $model.reflection)
            .disabled(!model.canEditReflection)

        Section {
            Button {
                // What was typed here is saved first: the sheet works on the same stored reflection.
                guard model.saveReflection() else { return }
                environment.routines.openWeek()
            } label: {
                HStack {
                    Text("Wochenplanung starten")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .tint(.primary)
            // The planning sheet may have changed the reflection of this week: read it again when the sheet closes.
            .onChange(of: environment.routines.sheet) { _, sheet in
                if sheet == nil { Task { await model.reload() } }
            }
            WeekPlanningChecklist(reflection: $model.reflection)
                .disabled(!model.canEditReflection)
            Button { model.planNextWeek() } label: {
                HStack {
                    Text("Woche planen")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .tint(.primary)
        } header: {
            Text("Neue Woche planen").foregroundStyle(.secondaryText)
        }
    }

    /// "3 von 4", in the running week "3 von 4 bisher".
    static func countText(_ summary: HabitWeekSummary) -> String {
        summary.isRunning ? String(localized: "\(summary.done) von \(summary.total) bisher")
                          : String(localized: "\(summary.done) von \(summary.total)")
    }
}

/// The "Reflexion" section: the three questions of the original weekly template. Also used by the guided weekly planning.
struct WeekReflectionFields: View {
    @Binding var reflection: WeekReflection
    var inPlanning = false

    var body: some View {
        Section {
            question("Was lief gut?", text: $reflection.wentWell).id("week.reflection")
            question("Belastet mich etwas?", text: $reflection.burdens)
            question("Wie laufen meine Ziele, Projekte und Tasks?", text: $reflection.goalsProgress)
        } header: {
            if !inPlanning { Text("Reflexion").foregroundStyle(.secondaryText) }
        } footer: {
            if inPlanning {
                WrappingTextLabel.footnote("Deine Antworten sind freiwillig. Tagwerk speichert sie beim Verlassen und synchronisiert sie, wenn der iCloud-Abgleich aktiv ist.")
            } else {
                WrappingTextLabel.footnote("Alle Felder sind freiwillig. Wenn der iCloud-Abgleich aktiv ist, wird auch deine Reflexion synchronisiert.")
            }
        }
    }
}

extension WeekReflectionFields {
    /// One question: the question stays visible above its field, also once it holds an answer (RO8b). The field is named after
    /// the question for VoiceOver.
    private func question(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField(form: "Antwort", text: text, axis: .vertical).lineLimit(2...8).keyboardDoneButton()
                .accessibilityLabel(title)
        }
    }
}

/// The three checks for the next week, in the wording of the original template. These are rows for a `Section` of the
/// caller, so the guided weekly planning can show them next to its own rows.
struct WeekPlanningChecklist: View {
    @Binding var reflection: WeekReflection

    var body: some View {
        Toggle("Termine und Gewohnheiten in den Kalender eingetragen?", isOn: $reflection.calendarPlanned)
        Toggle("Projekte und Tasks der Woche eingetragen?", isOn: $reflection.tasksPlanned)
        Toggle("Kurzen Moment für Dankbarkeit genommen?", isOn: $reflection.gratitudeTaken)
    }
}

/// Outside the scrolling content so that failed navigation always leaves recovery actions visible.
struct ReflectionFailureBar: View {
    let model: WeekReviewModel
    @State private var confirmingDiscard = false

    var body: some View {
        if model.reflectionLoadFailed || model.reflectionSaveFailed {
            VStack(spacing: 8) {
                if model.reflectionLoadFailed {
                    Text("Reflexion konnte nicht geladen werden.")
                } else {
                    Text("Reflexion konnte nicht gespeichert werden. Dein Entwurf ist noch hier.")
                }
                ActionGridLayout {
                    Button("Erneut versuchen") { model.retryReflection() }
                    if model.reflectionSaveFailed {
                        Button("Entwurf verwerfen", role: .destructive) { confirmingDiscard = true }
                            .confirmationDialog("Änderungen verwerfen", isPresented: $confirmingDiscard) {
                                Button("Verwerfen", role: .destructive) { model.discardReflection() }
                                Button("Abbrechen", role: .cancel) {}
                            }
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }
}
