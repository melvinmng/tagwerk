import SwiftUI
import TagwerkCore

/// "Leseplan" (#239, mockup LP-A): creating a plan and, with `editing`, changing the pace of the plan that exists. The sheet only
/// asks for the choice; the numbers come from `BibleReadingPlanSetupModel`, the writing goes through `NoteStore`.
struct BibleReadingPlanSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let store: NoteStore
    var editing: BibleReadingPlanRecord?
    /// Called with the id of the plan after it was saved.
    let onSaved: (UUID) -> Void

    @State private var model: BibleReadingPlanSetupModel?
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
        guard let id = model?.save() else { return }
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
            if !model.isEditing {
                Section {
                    AdaptiveValueRow {
                        WrappingTextLabel(text: String(localized: "Beginn"))
                            .accessibilityHidden(true)
                    } value: {
                        DatePicker("Beginn", selection: startDateBinding(model), in: today.startDate(in: calendar)..., displayedComponents: .date)
                            .labelsHidden()
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("readingPlan.setup.start")
                    }
                }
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
                Picker("Von Kapitel", selection: Binding(get: { model.fromChapter }, set: { model.setFromChapter($0) })) {
                    ForEach(1...max(model.chapterCount, 1), id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("readingPlan.setup.fromChapter")
                Picker("Bis Kapitel", selection: Binding(get: { model.toChapter }, set: { model.setToChapter($0) })) {
                    ForEach(model.fromChapter...max(model.chapterCount, model.fromChapter), id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("readingPlan.setup.toChapter")
            }
        }
    }

    /// A segmented control with long texts is cut off at the accessibility sizes (an audit finding), so it becomes a menu there.
    @ViewBuilder private func scopePicker(_ model: BibleReadingPlanSetupModel) -> some View {
        let binding = Binding(get: { model.usesWholeBook }, set: { model.usesWholeBook = $0 })
        if dynamicTypeSize.isAccessibilitySize {
            Picker("Umfang", selection: binding) {
                Text("Ganzes Buch").tag(true)
                Text("Kapitel von–bis").tag(false)
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44)
            .accessibilityIdentifier("readingPlan.setup.scope")
        } else {
            Picker("Umfang", selection: binding) {
                Text("Ganzes Buch").tag(true)
                Text("Kapitel von–bis").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            .accessibilityIdentifier("readingPlan.setup.scope")
        }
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
                WrappingTextLabel.footnote("Bleibt auf deinem iPhone und geht nie an ChatGPT.")
            }
        }
    }

    @ViewBuilder private func unitPicker(_ model: BibleReadingPlanSetupModel) -> some View {
        let binding = Binding(get: { model.unit }, set: { model.unit = $0 })
        Picker("Einteilung", selection: binding) {
            Text("Kapitel").tag(BibleReadingUnit.chapters)
            Text("Verse").tag(BibleReadingUnit.verses)
        }
        .pickerStyle(.segmented)
        .frame(minHeight: 44)
        .accessibilityIdentifier("readingPlan.setup.unit")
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
