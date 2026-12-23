import SwiftUI
import TagwerkCore

/// "Bible Study starten" (BS2b, BV1b): the books read last as chips, the start and end of the passage on wheels, and the
/// button that repeats the passage. The note of the book opens with a new dated section below "Notizen".
struct BibleStudyStartSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let store: NoteStore
    let onStarted: (UUID) -> Void

    @State private var model: BibleStudyStartModel?

    @State private var customModel: BibleStudyStartModel?
    @State private var usesPlan = true

    private enum Wheel { case from, to }
    @State private var openWheel: Wheel?
    @State private var isPickingBook = false

    init(store: NoteStore, onStarted: @escaping (UUID) -> Void) {
        self.store = store
        self.onStarted = onStarted
    }

    var body: some View {
        NavigationStack {
            Group {
                if let model { form(model) } else { Color.clear }
            }
            .navigationTitle("Bible Study starten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                }
            }
            .onAppear {
                if model == nil { model = BibleStudyStartModel(store: store, calendar: environment.planning.calendar, locale: locale,
                                                 today: environment.routines.eveningDay) }
                if model?.planOffer != nil, customModel == nil {
                    customModel = BibleStudyStartModel(store: store, calendar: environment.planning.calendar, locale: locale,
                                                       today: environment.routines.eveningDay, offersPlan: false)
                }
            }
        }
        .formSheetPresentation(requiresFullHeight: true)
    }

    private func form(_ model: BibleStudyStartModel) -> some View {
        let selected = usesPlan ? model : (customModel ?? model)
        return Form {
            if model.planOffer != nil {
                Picker("Quelle", selection: $usesPlan) {
                    Text("Leseplan").tag(true)
                    Text("Eigene Stelle").tag(false)
                }
                .pickerStyle(.segmented)
                .onChange(of: usesPlan) { _, _ in openWheel = nil }
            }
            if usesPlan && model.planOffer != nil {
                planSection(model)
            } else {
                manualSections(customModel ?? model)
            }
        }
        .navigationDestination(isPresented: $isPickingBook) {
            let manual = customModel ?? model
            BibleBookPicker(selected: manual.book) {
                select($0, in: manual)
                isPickingBook = false
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                Button { start(selected) } label: {
                    BibleSessionStartLabel(place: selected.startPlace)
                }
                .primaryFormAction()
                .accessibilityLabel(selected.startTitle)
                .accessibilityIdentifier("bibleStudy.start")
                // Skip today's reminder only on explicit request. Closing the sheet leaves it intact.
                Button {
                    Task { await environment.skipBibleStudyToday() }
                    dismiss()
                } label: {
                    Text("Heute nicht").frame(minHeight: 44)
                }
                .accessibilityIdentifier("bibleStudy.skipToday")
            }
            .padding(.horizontal, 16).padding(.top, 8)
            .background(Color(.systemGroupedBackground))
        }
    }

    @ViewBuilder
    private func manualSections(_ model: BibleStudyStartModel) -> some View {
        Section {
            chips(model)
            if let notice = model.finishedNotice { Text(notice).font(.footnote).foregroundStyle(.secondaryText) }
        } header: {
            Text("Buch").foregroundStyle(.secondaryText)
        }
        Section {
            if model.usesFreeText {
                TextField("Stelle, z. B. 3,21–31", text: Bindable(model).freeText)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
            } else {
                fromRow(model)
                toRow(model)
            }
            Button(model.usesFreeText ? "Räder zeigen" : "Stelle frei eingeben") { model.usesFreeText.toggle() }
                .frame(minHeight: 44, alignment: .leading)
        } header: {
            Text("Stelle").foregroundStyle(.secondaryText)
        } footer: {
            Text("Geht nie an ChatGPT.").foregroundStyle(.secondaryText)
        }
    }

    // MARK: Reading plan

    /// The selected reading plan is independent of the manual passage.
    private func planSection(_ model: BibleStudyStartModel) -> some View {
        Section {
            Button {
                model.selectPlan()
                openWheel = nil
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let title = model.planTitle { Text(title).font(.subheadline).foregroundStyle(.secondaryText) }
                        if let passage = model.planPassage { Text(passage).font(.title3.weight(.semibold)) }
                        if let status = model.planStatusLine { Text(status).font(.footnote).foregroundStyle(.secondaryText) }
                    }
                    Spacer()
                    if model.isPlanSelected {
                        Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true)
                    } else {
                        Text("Übernehmen").foregroundStyle(.tint)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .tint(.primary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(planCardLabel(model))
            .accessibilityValue(model.planStatusLine ?? "")
            .accessibilityHint(model.isPlanSelected ? "" : String(localized: "Übernehmen"))
            .accessibilityAddTraits(model.isPlanSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("readingPlan.start.card")
        } header: {
            Text("Leseplan").foregroundStyle(.secondaryText)
        }
    }

    /// "Leseplan, Römer · Abschnitt 9 von 16, 9,1–33".
    private func planCardLabel(_ model: BibleStudyStartModel) -> String {
        let title = model.planTitle ?? ""
        let passage = model.planPassage ?? ""
        return String(localized: "Leseplan, \(title), \(passage)")
    }

    // MARK: Book

    private func chips(_ model: BibleStudyStartModel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.chipBooks) { book in
                            chip(book.name(locale: locale), isSelected: book == model.book) { select(book, in: model) }
                                .id(book.id)
                        }
                    }
                }
                .onChange(of: model.book, initial: true) { _, book in reader.scrollTo(book.id, anchor: .center) }
            }
            Button { isPickingBook = true } label: {
                Label("Anderes …", systemImage: "books.vertical").frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    @ViewBuilder
    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isSelected { Image(systemName: "checkmark").accessibilityHidden(true) }
                Text(title)
            }.frame(minHeight: 44).padding(.horizontal, 12)
        }
        .buttonStyle(.plain)
        .background(isSelected ? Color.accentColor.opacity(0.25) : Color.clear, in: Capsule())
        .background(.quaternary, in: Capsule())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ book: BibleBook, in model: BibleStudyStartModel) {
        model.select(book)
        openWheel = nil
    }

    // MARK: Passage

    private func fromRow(_ model: BibleStudyStartModel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { openWheel = openWheel == .from ? nil : .from } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Von")
                        if let hint = model.hint { Text(hint).font(.caption).foregroundStyle(.secondaryText) }
                    }
                    Spacer()
                    Text(model.from.text).foregroundStyle(.tint)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .tint(.primary)
            .accessibilityIdentifier("bibleStudy.from")
            if openWheel == .from {
                BibleReferenceWheels(chapter: model.from.chapter, verse: model.from.verse,
                                     chapters: 1...max(model.chapterCount, 1),
                                     verses: { 1...max(model.verseCount(chapter: $0), 1) }) { model.setFrom(chapter: $0, verse: $1) }
            }
        }
    }

    private func toRow(_ model: BibleStudyStartModel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { openWheel = openWheel == .to ? nil : .to } label: {
                HStack {
                    Text("Bis")
                    Spacer()
                    Text(model.to?.text ?? String(localized: "offen")).foregroundStyle(.tint)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(openWheel == .to ? .degrees(90) : .zero)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .tint(.primary)
            .accessibilityIdentifier("bibleStudy.to")
            if openWheel == .to {
                let selection = model.to ?? model.from
                BibleReferenceWheels(chapter: selection.chapter, verse: selection.verse,
                                     chapters: model.from.chapter...max(model.chapterCount, model.from.chapter),
                                     verses: { chapter in
                                         (chapter == model.from.chapter ? model.from.verse : 1)...max(model.verseCount(chapter: chapter), 1)
                                     }) {
                    model.setTo(chapter: $0, verse: $1)
                }
                Button("Offen lassen") { model.openEnd(); openWheel = nil }
                    .frame(minHeight: 44)
            }
        }
    }

    // MARK: Start

    private func start(_ model: BibleStudyStartModel) {
        let day = RoutineSchedule.routineDay(at: .now, calendar: environment.planning.calendar)
        let noteID = model.start(day: day)
        dismiss()
        onStarted(noteID)
    }

    /// "19.11.2026", fixed so the section titles of a note read alike whatever the language was when they were written.
    static func dateText(_ day: PlanDay) -> String {
        BibleStudyTemplate.dateText(day)
    }
}

/// Keep the action and the passage together without letting long free-form passages fill the sheet.
struct BibleSessionStartLabel: View {
    let place: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text("Sitzung starten · \(place)").fixedSize()
            VStack(spacing: 3) {
                Text("Sitzung starten")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(place)
                    .font(.subheadline)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sitzung starten · \(place)")
    }
}
