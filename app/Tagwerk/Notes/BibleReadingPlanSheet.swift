import SwiftUI
import TagwerkCore

/// "Leseplan" (#239, mockup LP-A): creating a plan and, with `editing`, changing the pace of the plan that exists. The sheet only
/// asks for the choice; the numbers come from `BibleReadingPlanSetupModel`, the writing goes through `NoteStore`.
struct BibleReadingPlanSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let store: NoteStore
    var editing: BibleReadingPlanRecord?
    /// Called with the id of the plan after it was saved.
    let onSaved: (UUID) -> Void

    @State private var model: BibleReadingPlanSetupModel?
    @State private var saveFailed = false
    @State private var isPickingBook = false

    var body: some View {
        NavigationStack {
            Group {
                if let model { form(model) } else { Color.clear }
            }
            .navigationTitle("Leseplan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(editing == nil ? .create : .save) { save() }
                        .disabled(!(model?.canSave ?? false))
                        .accessibilityIdentifier("readingPlan.setup.save")
                }
            }
            .onAppear { if model == nil { model = makeModel() } }
        }
        .alert("Speichern fehlgeschlagen. Bitte erneut versuchen.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        }
        .formSheetPresentation(requiresFullHeight: true)
    }

    private var calendar: Calendar { environment.planning.calendar }
    private var today: PlanDay { environment.routines.eveningDay }

    private func makeModel() -> BibleReadingPlanSetupModel {
        if let editing {
            return BibleReadingPlanSetupModel(editing: editing, store: store, today: today, calendar: calendar, locale: locale)
        }
        return BibleReadingPlanSetupModel(store: store, today: today, calendar: calendar, locale: locale)
    }

    private func save() {
        guard let model, model.canSave else { return }
        guard let id = model.save() else {
            saveFailed = true
            return
        }
        dismiss()
        onSaved(id)
    }

    // MARK: Form

    private func form(_ model: BibleReadingPlanSetupModel) -> some View {
        Form {
            if model.isEditing {
                Section { Text(model.scopeText).frame(minHeight: 44, alignment: .leading) } header: { Text("Buch").foregroundStyle(.secondaryText) }
            } else {
                bookSection(model)
            }
            paceSection(model)
        }
    }

    private func bookSection(_ model: BibleReadingPlanSetupModel) -> some View {
        Section {
            Button { isPickingBook = true } label: {
                AdaptiveValueRow {
                    WrappingTextLabel(text: String(localized: "Buch"))
                } value: {
                    HStack(spacing: 8) {
                        WrappingTextLabel(text: model.book.name(locale: locale), color: UIColor(Color.accentColor), compact: true)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondaryText)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Buch")
            .accessibilityValue(model.book.name(locale: locale))
            .accessibilityIdentifier("readingPlan.setup.book")
            .navigationDestination(isPresented: $isPickingBook) {
                BibleBookPicker(selected: model.book) {
                    model.select($0)
                    isPickingBook = false
                }
            }
            scopePicker(model)
            if !model.usesWholeBook {
                FormChoiceRow(title: "Von Kapitel",
                              selection: Binding(get: { model.fromChapter }, set: { model.setFromChapter($0) }),
                              options: Array(1...max(model.chapterCount, 1))) { String($0) }
                    .accessibilityIdentifier("readingPlan.setup.fromChapter")
                FormChoiceRow(title: "Bis Kapitel",
                              selection: Binding(get: { model.toChapter }, set: { model.setToChapter($0) }),
                              options: Array(model.fromChapter...max(model.chapterCount, model.fromChapter))) { String($0) }
                    .accessibilityIdentifier("readingPlan.setup.toChapter")
            }
            DatePicker(selection: startDateBinding(model), in: today.startDate(in: calendar)..., displayedComponents: .date) {
                WrappingTextLabel(text: String(localized: "Beginn"), compact: true)
            }
            .accessibilityLabel("Beginn")
            .frame(minHeight: 44)
            .accessibilityIdentifier("readingPlan.setup.start")
        }
    }

    @ViewBuilder private func scopePicker(_ model: BibleReadingPlanSetupModel) -> some View {
        let binding = Binding(get: { model.usesWholeBook }, set: { model.usesWholeBook = $0 })
        AdaptiveSegments(title: "Umfang", selection: binding, options: [true, false]) {
            $0 ? Text("Ganzes Buch") : Text("Kapitel von–bis")
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("readingPlan.setup.scope")
    }

    private func paceSection(_ model: BibleReadingPlanSetupModel) -> some View {
        @Bindable var setup = model
        return Section {
            unitPicker(model)
            Group {
                if model.unit == .chapters {
                    ValueStepper("Kapitel", value: $setup.chapterAmount, in: BibleReadingPlanBuilder.chapterAmounts) { String($0) }
                } else {
                    ValueStepper("Verse", value: $setup.verseAmount, in: 5...60, onStep: model.stepAmount(by:)) { String($0) }
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("readingPlan.setup.amount")
            weekdayPresets(model)
            weekdayButtons(model)
            resultRow(model)
        } header: {
            Text("Pensum").foregroundStyle(.secondaryText)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if model.weekdays.isEmpty {
                    WrappingTextLabel(text: String(localized: "Wähle mindestens einen Lesetag."), style: .footnote,
                                      color: UIColor(Color.redText), identifier: "readingPlan.setup.noWeekday")
                } else {
                    WrappingTextLabel.footnote("Lesetage: An den anderen Tagen steht kein Abschnitt an.")
                }
                if model.unit == .verses {
                    WrappingTextLabel.footnote("Jedes Kapitel wird in gleich große Teile geteilt; ein Abschnitt reicht nie über ein Kapitelende.")
                }
                WrappingTextLabel.footnote("Wird bei aktiviertem iCloud-Abgleich synchronisiert. Geht nie an ChatGPT.")
            }
        }
    }

    @ViewBuilder private func unitPicker(_ model: BibleReadingPlanSetupModel) -> some View {
        let binding = Binding(get: { model.unit }, set: { model.unit = $0 })
        AdaptiveSegments(title: "Einteilung", selection: binding, options: [.chapters, .verses]) {
            $0 == .chapters ? Text("Kapitel") : Text("Verse")
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("readingPlan.setup.unit")
    }

    private func weekdayPresets(_ model: BibleReadingPlanSetupModel) -> some View {
        ActionGridLayout(gap: 6) {
            weekdayPreset(.workweek, title: Text("Mo–Fr"), spokenTitle: Text("Montag bis Freitag"), model: model)
            weekdayPreset(.weekend, title: Text("Wochenende"), model: model)
            weekdayPreset(.daily, title: Text("Täglich"), model: model)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lesetage")
    }

    private func weekdayPreset(_ preset: BibleReadingPlanSetupModel.WeekdayPreset, title: Text,
                               spokenTitle: Text? = nil, model: BibleReadingPlanSetupModel) -> some View {
        let selected = model.weekdayPreset == preset
        let shape = RoundedRectangle(cornerRadius: 12)
        return Button {
            model.apply(preset)
        } label: {
            title
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? Color.accentColor.opacity(0.17) : Color.primary.opacity(0.055), in: shape)
                .overlay {
                    if selected { shape.strokeBorder(Color.accentColor, lineWidth: 1.5) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenTitle ?? title)
        .accessibilityInputLabels(spokenTitle.map { [$0, title] } ?? [title])
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("readingPlan.setup.preset.\(preset.rawValue)")
    }

    /// Seven buttons Monday to Sunday, laid out like the reminder times of Bible Study.
    private func weekdayButtons(_ model: BibleReadingPlanSetupModel) -> some View {
        WeekdayStrip(calendar: WeekdayStrip.mondayFirst, selected: model.weekdays, identifierPrefix: "readingPlan.setup.weekday") {
            model.toggle(weekday: $0)
        }
    }

    private func resultRow(_ model: BibleReadingPlanSetupModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WrappingTextLabel(text: String(localized: "Ergebnis"), style: .subheadline, color: UIColor(Color.secondaryText))
                .accessibilityAddTraits(.isHeader)
            WrappingTextLabel(text: model.summary, style: .title3, identifier: "readingPlan.setup.summary", bold: true)
            if let detail = model.detail {
                WrappingTextLabel(text: detail, style: .subheadline, color: UIColor(Color.secondaryText),
                                  identifier: "readingPlan.setup.detail")
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.accentColor.opacity(0.08))
    }

    private func startDateBinding(_ model: BibleReadingPlanSetupModel) -> Binding<Date> {
        Binding(get: { model.startDay.startDate(in: calendar) },
                set: { model.startDay = max(PlanDay(date: $0, calendar: calendar), today) })
    }
}
