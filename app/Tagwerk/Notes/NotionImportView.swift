import SwiftUI
import TagwerkCore

/// The Notion import as a sheet in three steps (TB4b): 1 pick the unpacked export folder (with the instructions), 2 preview,
/// 3 result. Opened from Settings → Notizen (with the choice of journal or Bible Study) or from an empty journal or
/// Bible Study folder (the target is then fixed). The import does not send the text to ChatGPT.
struct NotionImportView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var model: NotionImportModel?
    @State private var isPicking = false
    let fixedTarget: NotionImportTarget?
    /// Called after the sheet closed with "Zum Tagebuch" / "Zu Bible Study"; the presenter shows the folder.
    let onShowFolder: (NotionImportTarget) -> Void

    init(fixedTarget: NotionImportTarget? = nil, onShowFolder: @escaping (NotionImportTarget) -> Void = { _ in }) {
        self.fixedTarget = fixedTarget
        self.onShowFolder = onShowFolder
    }

    #if DEBUG && targetEnvironment(simulator)
    init(layoutModel: NotionImportModel) {
        self.init(fixedTarget: layoutModel.fixedTarget)
        _model = State(initialValue: layoutModel)
    }
    #endif

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    content(model)
                } else {
                    Color.clear
                }
            }
            .navigationTitle("Aus Notion importieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.close) { dismiss() }
                }
            }
        }
        .modifier(UITestAppearance())
        .onAppear {
            if model == nil {
                model = NotionImportModel(store: environment.notes, calendar: environment.planning.calendar, fixedTarget: fixedTarget)
            }
        }
    }

    private func content(_ model: NotionImportModel) -> some View {
        List {
            stepHeader(model.step)
            switch model.phase {
            case .idle:
                instructions(model)
            case .reading:
                Section { HStack { ProgressView(); Text("Export wird gelesen …").padding(.leading, 8) } }
            case .preview(let preview):
                previewSections(preview, model: model)
            case .done(let summary):
                doneSection(summary, model: model)
            case .failed(let message):
                Section { Text(message).foregroundStyle(.redText) }
                instructions(model)
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { Task { await model.load(folder: url) } }
        }
    }

    // MARK: Step header

    /// Three dots and the title of the step ("1 · Export wählen").
    private func stepHeader(_ step: NotionImportModel.Step) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(1...3, id: \.self) { number in
                        Capsule().fill(number <= step.rawValue ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.systemFill)))
                            .frame(width: 28, height: 6)
                    }
                }
                .accessibilityHidden(true)
                Text(Self.stepTitle(step)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 6, trailing: 16))
        }
    }

    // MARK: Step 1

    private func instructions(_ model: NotionImportModel) -> some View {
        Group {
            if model.showsTargetChoice {
                Section {
                    @Bindable var model = model
                    AdaptiveSegments(title: "Importieren", selection: $model.target, options: [.journal, .bibleStudy]) {
                        $0 == .journal ? Text("Tagebuch mit Gott") : Text("Bible Study")
                    }
                }
            }
            Section {
                instructionRow(1, Text("Exportiere in Notion mit „Markdown & CSV“."))
                instructionRow(2, Text("Entpacke die ZIP-Datei in der Dateien-App (Tipp auf die Datei). Tagwerk liest keine ZIP-Datei selbst."))
                instructionRow(3, Text("Wähle hier den entpackten Ordner."))
            } footer: {
                Text(model.target == .journal
                     ? "Importiert werden die Seiten, die in Notion zu „Tagebuch mit Gott“ gehören. Der Text wird nicht an ChatGPT gesendet."
                     : "Importiert werden die Seiten, die in Notion zu „Bible Studies“ gehören, je Bibelbuch eine Notiz. Sitzungen lassen sich daraus nicht ableiten. Der Text wird nicht an ChatGPT gesendet.")
                    .foregroundStyle(.secondaryText)
            }
            Section {
                Button { isPicking = true } label: { Label("Ordner wählen", systemImage: "folder") }
            }
        }
    }

    private func instructionRow(_ number: Int, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: "\(number)").font(.body.weight(.semibold).monospacedDigit()).foregroundStyle(.tint)
            text
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Step 2

    @ViewBuilder
    private func previewSections(_ preview: NotionImportModel.Preview, model: NotionImportModel) -> some View {
        let counts = preview.counts
        Section {
            countRow(preview.isBibleStudy ? "Seiten im Export" : "Einträge im Export", count: preview.foundCount)
            if let first = preview.firstDay, let last = preview.lastDay {
                AdaptiveValueRow {
                    Text("Zeitraum")
                } value: {
                    WrappingTextLabel(text: Self.period(first, last, calendar: environment.planning.calendar),
                                      color: UIColor(Color.secondaryText), compact: true)
                }
            }
        }
        Section {
            let changes = preview.importCount == 1
                ? String(localized: "1 Änderung")
                : String(localized: "\(preview.importCount) Änderungen")
            WrappingTextLabel(text: changes, style: .title3, bold: true)
                .accessibilityAddTraits(.isHeader)
            countRow("Neu anlegen", count: counts.newCount)
            if counts.conflictCount > 0 {
                if preview.conflicts.isEmpty {
                    countRow("Text an Buchnotizen anhängen", count: counts.conflictCount)
                } else {
                    NavigationLink {
                        conflictList(preview.conflicts)
                    } label: {
                        countRow("Text an bestehende Einträge anhängen", count: counts.conflictCount)
                    }
                }
            }
            if counts.alreadyImportedCount > 0 {
                countRow("Schon importiert", count: counts.alreadyImportedCount)
            }
            if !preview.leftOutTitles.isEmpty {
                NavigationLink {
                    leftOutList(preview)
                } label: {
                    countRow(preview.isBibleStudy ? "Kein Bibelbuch" : "Ohne erkennbares Datum", count: preview.leftOutTitles.count)
                }
            }
        } footer: {
            WrappingTextLabel.footnote("Gibt es dafür schon einen Text, wird der importierte Text darunter angehängt, hinter einer Trennlinie. Nichts wird überschrieben.")
        }
        fileWarning(preview.fileIssues)
        Section {
            Button(preview.importButtonTitle) { model.runImport() }
                .font(.body.weight(.semibold))
                .disabled(preview.importCount == 0)
            Button("Anderen Ordner wählen") { isPicking = true }
        }
    }

    @ViewBuilder
    private func fileWarning(_ issues: NotionExportReader.FileIssues) -> some View {
        if let warning = issues.warning {
            Section { WrappingTextLabel(text: warning) }
        }
    }

    private func countRow(_ title: LocalizedStringResource, count: Int) -> some View {
        HStack(spacing: 10) {
            WrappingTextLabel(text: String(localized: title))
            Text(verbatim: "\(count)")
                .monospacedDigit()
                .fontWeight(.medium)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(String(count))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    /// TB5a: the days whose entry gets the imported text appended, newest first.
    private func conflictList(_ conflicts: [NotionImportModel.Preview.Conflict]) -> some View {
        let calendar = environment.planning.calendar
        return List {
            Section {
                ForEach(conflicts) { conflict in
                    let day = Self.dayTitle(conflict.day, calendar: calendar)
                    VStack(alignment: .leading, spacing: 10) {
                        WrappingTextLabel(text: day, style: .headline)
                        excerpt("In Tagwerk", text: conflict.existingExcerpt, symbol: "doc.text")
                        excerpt("Wird aus Notion angehängt", text: conflict.importedExcerpt, symbol: "text.append")
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(day)
                    .accessibilityValue(Self.excerptLine(conflict))
                }
            } header: {
                WrappingTextLabel.footnote("An diesen Tagen wird der Text aus Notion unter deinem Eintrag angehängt.")
            }
        }
        .navigationTitle(Self.conflictTitle(conflicts.count))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func excerpt(_ source: LocalizedStringResource, text: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.footnote).foregroundStyle(.secondaryText).accessibilityHidden(true)
                WrappingTextLabel(text: String(localized: source), style: .footnote, color: UIColor(Color.secondaryText), bold: true)
            }
            WrappingTextLabel(text: text.isEmpty ? String(localized: "kein Text") : text, style: .subheadline)
        }
    }

    /// The pages without a usable date or without a book: listed by their title, not imported.
    private func leftOutList(_ preview: NotionImportModel.Preview) -> some View {
        List {
            Section {
                ForEach(Array(preview.leftOutTitles.enumerated()), id: \.offset) { _, title in WrappingTextLabel(text: title) }
            } header: {
                WrappingTextLabel.footnote(preview.isBibleStudy ? "Kein Bibelbuch, nicht importiert" : "Ohne erkennbares Datum, nicht importiert")
            }
        }
        .navigationTitle(preview.isBibleStudy ? String(localized: "Kein Bibelbuch") : String(localized: "Ohne erkennbares Datum"))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Step 3

    private func doneSection(_ summary: NotionImportModel.Summary, model: NotionImportModel) -> some View {
        Group {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.greenText)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: Self.summary(summary), color: UIColor(Color.greenText), bold: true)
                }
            }
            fileWarning(summary.fileIssues)
            Section {
                Button(model.target == .journal ? "Zum Tagebuch" : "Zu Bible Study") {
                    let target = model.target
                    dismiss()
                    onShowFolder(target)
                }
                .font(.body.weight(.semibold))
                Button("Weiteren Export importieren") { model.reset() }
            }
        }
    }

    // MARK: Texts

    static func stepTitle(_ step: NotionImportModel.Step) -> String {
        switch step {
        case .instructions: String(localized: "1 · Export wählen")
        case .preview: String(localized: "2 · Vorschau")
        case .result: String(localized: "3 · Ergebnis")
        }
    }

    static func conflictTitle(_ count: Int) -> String {
        count == 1 ? String(localized: "1 Tag mit Eintrag") : String(localized: "\(count) Tage mit Eintrag")
    }

    /// "Tagwerk: „Müde, aber ruhig …“ · Notion: „Heute im Hauskreis …“"; an excerpt without text shows "kein Text".
    static func excerptLine(_ conflict: NotionImportModel.Preview.Conflict) -> String {
        let existing = conflict.existingExcerpt.isEmpty ? String(localized: "kein Text") : conflict.existingExcerpt
        let imported = conflict.importedExcerpt.isEmpty ? String(localized: "kein Text") : conflict.importedExcerpt
        return String(localized: "Tagwerk: „\(existing)“ · Notion: „\(imported)“")
    }

    static func dayTitle(_ day: PlanDay, calendar: Calendar) -> String {
        day.startDate(in: calendar).formatted(Date.FormatStyle(locale: .current, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.wide).day().month(.wide).year())
    }

    static func period(_ first: PlanDay, _ last: PlanDay, calendar: Calendar) -> String {
        let style = Date.FormatStyle(locale: .current, calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated).year()
        let from = first.startDate(in: calendar).formatted(style)
        let to = last.startDate(in: calendar).formatted(style)
        return first == last ? from : "\(from) – \(to)"
    }

    static func summary(_ result: NotionImportModel.Summary) -> String {
        var parts = [String(localized: "\(result.created) neu")]
        if result.appended > 0 { parts.append(String(localized: "\(result.appended) angehängt")) }
        if result.skipped > 0 { parts.append(String(localized: "\(result.skipped) übersprungen")) }
        return String(localized: "Import abgeschlossen:") + " " + parts.joined(separator: ", ")
    }
}
