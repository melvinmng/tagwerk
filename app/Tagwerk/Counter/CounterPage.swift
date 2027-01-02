import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct CounterPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var size
    @Query(sort: \CounterRecord.created) private var records: [CounterRecord]
    @AppStorage("counter.selection") private var selection = ""
    @AppStorage("counter.haptics") private var haptics = false
    @State private var panel: Panel?
    @State private var editor: Editor?
    @State private var reset = false
    @State private var deleting = false
    @State private var failed = false
    @State private var year = Calendar(identifier: .gregorian).component(.year, from: .now)
    @State private var export: CounterCSV?
    @State private var exporting = false
    @State private var confirmExport = false

    enum Panel: String, Identifiable {
        case list, history, year
        var id: String { rawValue }
    }

    private var store: CounterStore { CounterStore(context: context) }
    private var counters: [CounterRecord] { records.filter { $0.kind == "counter" } }
    private var current: CounterRecord? { counters.first { $0.id.uuidString == selection } ?? counters.first }
    private func events(_ owner: UUID) -> [CounterRow] {
        records.filter { $0.owner == owner && $0.id != owner }.map(CounterRow.init)
    }

    var body: some View {
        Group {
            if let counter = current {
                surface(counter, steps: CounterRow.active(events(counter.id)))
            } else {
                ContentUnavailableView {
                    Label("Zähler", systemImage: "number.circle")
                } actions: {
                    createButton.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Zähler")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if current != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Gespeicherte Zähler", systemImage: "list.bullet") { panel = .list }
                        Button("Jahresübersicht", systemImage: "chart.bar") { panel = .year }
                        Toggle("Haptisches Feedback", isOn: $haptics)
                    } label: { Label("Menü", systemImage: "ellipsis.circle") }
                }
            }
        }
        .sheet(isPresented: Binding(get: { panel != nil }, set: { if !$0 { panel = nil } })) {
            NavigationStack {
                panelContent
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Fertig") { panel = nil }.accessibilityIdentifier("counter.done")
                        }
                    }
            }
            .sheet(item: $editor) { form($0) }
            .alert("Speichern fehlgeschlagen", isPresented: $failed) { Button("OK") {} }
        }
        .sheet(item: Binding(get: { panel == nil ? editor : nil }, set: { editor = $0 })) { form($0) }
        .alert("Speichern fehlgeschlagen", isPresented: $failed) { Button("OK") {} }
        .onChange(of: current?.id) {
            reset = false
            deleting = false
            if current == nil { panel = nil }
        }
    }

    private var createButton: some View {
        Button("Neuer Zähler", systemImage: "plus") { editor = Editor(.new) }
            .accessibilityIdentifier("counter.new")
    }

    private func surface(_ counter: CounterRecord, steps: [CounterRow]) -> some View {
        let total = CounterRow.sum(steps)
        let step = CounterNumber.grouped(counter.amount)
        return GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 12) {
                    Button { panel = .list } label: {
                        HStack {
                            Text(verbatim: counter.label).font(.title2.bold())
                            Image(systemName: "chevron.down").font(.caption)
                        }.frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("counter.choose")
                    Text("Automatisch gesichert").font(.subheadline).foregroundStyle(.secondaryText)
                        .allowsHitTesting(false)
                    Spacer(minLength: 12)
                    VStack(spacing: 12) {
                        Text(verbatim: CounterNumber.grouped(total))
                            .font(.system(size: 124, weight: .semibold, design: .rounded))
                            .monospacedDigit().minimumScaleFactor(0.2)
                            .fixedSize(horizontal: false, vertical: true)
                            .allowsHitTesting(false).accessibilityHidden(true)
                        Button {
                            editor = Editor(.step, row: CounterRow(counter))
                        } label: {
                            HStack {
                                Text(verbatim: "+" + step)
                                Image(systemName: "chevron.down").font(.caption)
                            }.padding(.horizontal).frame(minHeight: 44)
                        }
                        .background(.background, in: Capsule())
                        .accessibilityLabel("Schrittweite").accessibilityValue(step)
                        .accessibilityIdentifier("counter.step")
                    }
                    .padding(.horizontal, 22)
                    .frame(maxWidth: .infinity, minHeight: min(320, geometry.size.width * 0.86))
                    .background { CounterDial().allowsHitTesting(false) }
                    Spacer(minLength: 12)
                    Text("Zum Zählen tippen").foregroundStyle(.secondaryText).allowsHitTesting(false)
                    actions(counter, total: total, last: steps.first)
                }
                .multilineTextAlignment(.center).padding()
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                .background {
                    Button {
                        if perform({ try store.tap(counter) }) {
                            if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                            UIAccessibility.post(notification: .announcement, argument: CounterNumber.add(total, counter.amount))
                        }
                    } label: {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: counter.label))
                    .accessibilityValue(Text(verbatim: total))
                    .accessibilityHint(Text("Um \(step) erhöhen"))
                    .accessibilityIdentifier("counter.tap")
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func actions(_ counter: CounterRecord, total: String, last: CounterRow?) -> some View {
        ActionGridLayout(gap: 4, maximumColumns: size.isAccessibilitySize ? 1 : 4) {
            Button {
                _ = perform { try store.undo(counter) }
            } label: { tool("Rückgängig", "arrow.uturn.backward") }
            .disabled(last == nil).accessibilityIdentifier("counter.undo")
            Button {
                editor = Editor(.snapshot, row: CounterRow(.snapshot, owner: counter.id, amount: total))
            } label: { tool("Zwischenstand", "bookmark") }
            .accessibilityIdentifier("counter.save")
            Button { panel = .history } label: { tool("Verlauf", "clock.arrow.circlepath") }
                .accessibilityIdentifier("counter.history")
            Button { reset = true } label: { tool("Reset", "arrow.counterclockwise") }
                .accessibilityIdentifier("counter.reset")
                .alert("Auf null setzen?", isPresented: $reset) {
                    Button("Zurücksetzen", role: .destructive) {
                        _ = perform { try store.reset(counter) }
                    }
                    Button("Abbrechen", role: .cancel) {}
                } message: { Text("Verlauf und Zwischenstände bleiben erhalten.") }
        }
        .padding(8).background(.background, in: RoundedRectangle(cornerRadius: 22))
    }

    private func tool(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        VStack {
            Image(systemName: symbol)
            Text(title).font(.caption).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
    }

    @ViewBuilder private var panelContent: some View {
        if let counter = current {
            switch panel {
            case .list:
                List {
                    ForEach(counters, id: \.id) { item in
                        Button {
                            selection = item.id.uuidString
                            panel = nil
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(verbatim: item.label).font(.headline).foregroundStyle(.primary)
                                    Text(verbatim: CounterNumber.grouped(CounterRow.sum(CounterRow.active(events(item.id)))))
                                        .foregroundStyle(.secondaryText)
                                }
                                Spacer()
                                if item.id == counter.id {
                                    Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(item.id == counter.id ? .isSelected : [])
                    }
                    createButton
                    Section {
                        Button("Umbenennen") { editor = Editor(.rename, row: CounterRow(counter)) }
                        Button("Zähler löschen", role: .destructive) { deleting = true }
                            .alert("Zähler löschen?", isPresented: $deleting) {
                                Button("Löschen", role: .destructive) {
                                    if perform({ try store.delete(counter) }) { panel = nil }
                                }
                                Button("Abbrechen", role: .cancel) {}
                            } message: { Text("Alle Einträge und Zwischenstände gehen verloren.") }
                    } header: { Text(verbatim: counter.label) }
                }.navigationTitle("Gespeicherte Zähler")
            case .history:
                List {
                    Button("Jahresübersicht", systemImage: "chart.bar") { panel = .year }
                    let groups = historyGroups(counter.id)
                    if groups.isEmpty { Text("Noch keine Einträge").foregroundStyle(.secondaryText) }
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.rows) { row in
                                if row.kind == .tap {
                                    Button { editor = Editor(.edit, row: row) } label: { entry(row) }
                                } else { entry(row) }
                            }
                        } header: { Text(verbatim: group.title) }
                    }
                }.navigationTitle("Verlauf")
            case .year:
                annual(counter)
            case nil: EmptyView()
            }
        }
    }

    private struct HistoryGroup: Identifiable {
        let id: UUID
        let title: String
        var rows: [CounterRow]
    }

    private func historyGroups(_ owner: UUID) -> [HistoryGroup] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let display = DateFormatter()
        display.timeZone = formatter.timeZone
        display.dateStyle = .long
        var groups: [HistoryGroup] = []
        for row in events(owner).reversed() {
            if groups.last?.rows.last?.day == row.day {
                groups[groups.count - 1].rows.append(row)
            } else {
                let title = formatter.date(from: row.day).map { display.string(from: $0) } ?? row.day
                groups.append(HistoryGroup(id: row.id, title: title, rows: [row]))
            }
        }
        return groups
    }

    private func entry(_ row: CounterRow) -> some View {
        VStack(alignment: .leading) {
            Text(verbatim: row.time).font(.caption).foregroundStyle(.secondaryText)
            if row.kind == .reset { Text("Zurückgesetzt") }
            if row.kind == .snapshot { Text("Zwischenstand: \(row.label)").bold() }
            if row.corrected { Text("Korrigiert").font(.caption) }
            Text(verbatim: (row.kind == .tap ? "+" : "") + CounterNumber.grouped(row.amount))
        }.frame(minHeight: 44).accessibilityElement(children: .combine)
    }

    private func annual(_ counter: CounterRecord) -> some View {
        let report = CounterYear(events: events(counter.id), year: year)
        let months = report.months
        let peak = months.max { ($0.count, $0) < ($1.count, $1) } ?? "0"
        return List {
            Button("Verlauf") { panel = .history }
            Text(verbatim: counter.label).font(.headline)
            Stepper(String(year), value: $year, in: 1...9999)
            LabeledContent("Jahressumme", value: CounterNumber.grouped(report.total))
            ForEach(months.indices, id: \.self) { i in
                VStack(alignment: .leading) {
                    LabeledContent(DateFormatter().monthSymbols[i], value: CounterNumber.grouped(months[i]))
                    ProgressView(value: ratio(months[i], peak)).accessibilityHidden(true)
                }
            }
            Text("Auch Schritte vor einem Reset zählen. Zwischenstände sind ausgenommen.").font(.footnote)
        }
        .navigationTitle("Jahresübersicht")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("CSV exportieren", systemImage: "square.and.arrow.up") { confirmExport = true }
                    .disabled(report.steps.isEmpty)
                    .accessibilityIdentifier("counter.export")
            }
        }
        .alert("CSV exportieren?", isPresented: $confirmExport) {
            Button("CSV exportieren") {
                export = CounterCSV(text: report.csv(name: counter.label))
                exporting = true
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(verbatim: counter.label + " · " + String(year))
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .commaSeparatedText,
                      defaultFilename: "Tagwerk-\(year).csv") { result in
            export = nil
            if case .failure = result { failed = true }
        }
    }

    private func ratio(_ value: String, _ peak: String) -> Double {
        guard peak != "0" else { return 0 }
        let width = min(peak.count, 10)
        let digits = width - (peak.count - value.count)
        guard digits > 0 else { return 0 }
        return (Double(value.prefix(digits)) ?? 0) / (Double(peak.prefix(width)) ?? 1)
    }

    private func remove(_ id: UUID) {
        guard let row = records.first(where: { $0.id == id }) else { return }
        if save({ context.delete(row) }) { editor = nil }
    }

    private func save(_ changes: () -> Void) -> Bool {
        perform { try store.persist(changes) }
    }

    private func perform(_ operation: () throws -> Void) -> Bool {
        do { try operation(); return true }
        catch { failed = true; return false }
    }

    private func form(_ draft: Editor) -> some View {
        CounterEditor(draft: draft, firstCounter: counters.isEmpty, remove: { remove(draft.row.id) }) { row in
            if row.kind == .counter && counters.contains(where: {
                $0.id != row.id && $0.label.localizedCaseInsensitiveCompare(row.label) == .orderedSame
            }) { return String(localized: "Dieser Name ist bereits vergeben.") }
            let stale = String(localized: "Eintrag geändert. Bitte erneut öffnen.")
            let success: Bool
            switch draft.mode {
            case .new, .snapshot:
                guard draft.mode == .new || current?.id == row.owner else { return stale }
                success = save { context.insert(row.makeRecord()) }
                if success && draft.mode == .new { selection = row.id.uuidString }
            case .rename, .step, .edit:
                guard let record = records.first(where: { $0.id == row.id }),
                      CounterRow(record) == draft.row else { return stale }
                success = save {
                    record.label = row.label
                    record.amount = row.amount
                    record.day = row.day
                    record.corrected = row.corrected
                }
            }
            guard success else { failed = false; return String(localized: "Speichern fehlgeschlagen") }
            editor = nil
            if draft.mode == .new { panel = nil }
            return nil
        }
    }
}

private struct Editor: Identifiable {
    enum Mode { case new, rename, step, edit, snapshot }
    let id = UUID()
    let mode: Mode
    let row: CounterRow
    init(_ mode: Mode, row: CounterRow = CounterRow(.counter)) {
        self.mode = mode
        self.row = row
    }
    var title: LocalizedStringKey {
        switch mode {
        case .new: "Neuer Zähler"
        case .rename: "Umbenennen"
        case .step: "Schrittweite"
        case .edit: "Eintrag korrigieren"
        case .snapshot: "Zwischenstand sichern"
        }
    }
    var numeric: Bool { mode == .step || mode == .edit }
}

private struct CounterEditor: View {
    @Environment(\.dismiss) private var dismiss
    let draft: Editor
    let firstCounter: Bool
    let remove: () -> Void
    let commit: (CounterRow) -> String?
    @State private var input = ""
    @State private var date = Date.now
    @State private var error: String?
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            Form {
                if firstCounter && draft.mode == .new {
                    WrappingTextLabel.footnote("Aktualisiere Tagwerk auf allen Geräten, bevor du den ersten Zähler anlegst. Wenn du iCloud verwendest, können ältere Versionen danach auch andere Tagwerk-Daten nicht mehr abgleichen.")
                        .accessibilityIdentifier("counter.cloudUpdate")
                }
                if draft.mode == .snapshot {
                    Text(verbatim: CounterNumber.grouped(draft.row.amount)).font(.title)
                }
                if draft.numeric {
                    TextField("Schrittweite", text: $input).keyboardType(.numberPad)
                        .accessibilityIdentifier("counter.field")
                } else {
                    TextField("Bezeichnung", text: $input).accessibilityIdentifier("counter.field")
                }
                if let error { Text(verbatim: error).foregroundStyle(.redText) }
                if draft.mode == .edit {
                    DatePicker("Datum", selection: $date, in: ...Date.now, displayedComponents: .date)
                    Button("Eintrag entfernen", role: .destructive) { confirm = true }
                        .alert("Eintrag entfernen?", isPresented: $confirm) {
                            Button("Entfernen", role: .destructive) { remove() }
                            Button("Abbrechen", role: .cancel) {}
                        }
                }
            }
            .navigationTitle(draft.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) { submit() }.accessibilityIdentifier("counter.commit")
                }
            }
            .onAppear {
                input = draft.numeric ? draft.row.amount : draft.row.label
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                date = formatter.date(from: draft.row.day) ?? .now
            }
        }
    }

    private func submit() {
        var row = draft.row
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.numeric {
            guard let amount = CounterNumber.positive(text) else {
                error = String(localized: "Gib eine positive ganze Zahl ein.")
                return
            }
            row.amount = amount
            if draft.mode == .edit {
                row.day = CounterRow.format(date)
                row.corrected = true
            }
        } else {
            guard !text.isEmpty else { error = String(localized: "Bezeichnung fehlt."); return }
            row.label = text
        }
        error = commit(row)
    }
}

private struct CounterDial: View {
    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let bounds = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: bounds), with: .color(.accentColor.opacity(0.08)))
            context.fill(Path(ellipseIn: bounds.insetBy(dx: 22, dy: 22)), with: .color(Color(uiColor: .secondarySystemGroupedBackground)))
            for index in 0..<72 {
                let major = index.isMultiple(of: 6)
                var path = Path()
                path.move(to: CGPoint(x: 0, y: 6 - radius))
                path.addLine(to: CGPoint(x: 0, y: (major ? 18 : 12) - radius))
                context.stroke(path, with: .color(.accentColor.opacity(major ? 0.9 : 0.4)), lineWidth: major ? 2 : 1)
                context.rotate(by: .degrees(5))
            }
        }.accessibilityHidden(true)
    }
}

private struct CounterCSV: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
