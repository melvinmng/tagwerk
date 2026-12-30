import SwiftUI
import TagwerkCore

/// What the table editor works on: the table of the note with this number among its tables, or a new one (`index` is `nil`).
struct TableSession: Identifiable {
    let id = UUID()
    let index: Int?
    let table: MarkdownTable
}

/// A table of a note that has more columns than the editor opens; the hint offers the text instead.
struct WideTableHint: Identifiable {
    let id = UUID()
    /// The first line of the table in the note, where "Im Text bearbeiten" puts the cursor.
    let firstLine: Int
}

/// The state of the table editor: the table, the cell with the cursor and what can be done to it there.
@MainActor @Observable
final class TableEditorModel {
    private let originalTable: MarkdownTable
    var table: MarkdownTable
    var hasChanges: Bool { table != originalTable }

    /// The cell with the cursor; row 0 is the header, the body rows follow.
    var focus: (row: Int, column: Int)
    @ObservationIgnored private var dismissUndo: (@MainActor () -> Void)?

    init(table: MarkdownTable) {
        originalTable = table
        self.table = table
        focus = (0, 0)
    }

    var rowCount: Int { table.rows.count + 1 }
    var canDeleteRow: Bool { focus.row > 0 }
    var canDeleteColumn: Bool { table.columnCount > 1 }
    var canAddColumn: Bool { table.columnCount < MarkdownTable.maximumColumns }
    var canInsertRowAbove: Bool { focus.row > 0 }
    var canDuplicateRow: Bool { focus.row > 0 && focus.row <= table.rows.count }
    var canMoveRowUp: Bool { focus.row > 1 }
    var canMoveRowDown: Bool { focus.row > 0 && focus.row < table.rows.count }
    var canMoveColumnLeft: Bool { focus.column > 0 && focus.column < table.columnCount }
    var canMoveColumnRight: Bool { focus.column >= 0 && focus.column < table.columnCount - 1 }

    func text(row: Int, column: Int) -> String {
        guard column >= 0, column < table.columnCount else { return "" }
        if row == 0 { return table.header[column] }
        guard table.rows.indices.contains(row - 1) else { return "" }
        return table.rows[row - 1][column]
    }

    func setText(_ text: String, row: Int, column: Int) {
        guard column >= 0, column < table.columnCount else { return }
        if row == 0 {
            table.header[column] = text
        } else if table.rows.indices.contains(row - 1) {
            table.rows[row - 1][column] = text
        }
    }

    /// Soft wrapping does not add a line break to a Markdown row. Return advances as it
    /// does in a single-line field, while pasted multiline text stays in the same cell.
    func editCell(_ input: String, row: Int, column: Int) {
        guard input.contains(where: \.isNewline) else {
            setText(input, row: row, column: column)
            return
        }
        let previous = text(row: row, column: column)
        if input.count == previous.count + 1, input.filter({ !$0.isNewline }) == previous {
            advance(from: row, column: column)
            return
        }
        let value = String(input.map { $0.isNewline ? " " : $0 })
        setText(value, row: row, column: column)
    }

    func advance(from row: Int, column: Int) {
        guard focus == (row, column) else { return }
        advance()
    }

    /// "Weiter": the next cell, a new row after the last cell.
    func advance() {
        if focus.column < table.columnCount - 1 {
            focus.column += 1
        } else if focus.row < table.rows.count {
            focus = (focus.row + 1, 0)
        } else {
            table.insertRow(at: table.rows.count)
            focus = (table.rows.count, 0)
        }
    }

    /// "＋ Zeile": a row behind the last one.
    func addRow() {
        table.insertRow(at: table.rows.count)
        focus = (table.rows.count, focus.column)
    }

    /// "＋ Spalte": a column behind the last one; nothing at the limit.
    func addColumn() {
        guard canAddColumn else { return }
        finishUndo()
        table.insertColumn(at: table.columnCount)
        focus = (focus.row, table.columnCount - 1)
    }

    func insertRowAbove() {
        guard canInsertRowAbove else { return }
        finishUndo()
        table.insertRow(at: focus.row - 1)
    }

    func duplicateRow() {
        guard canDuplicateRow else { return }
        finishUndo()
        let values = table.rows[focus.row - 1]
        table.rows.insert(values, at: focus.row)
        focus.row += 1
    }

    func insertColumnLeft() {
        guard canAddColumn else { return }
        finishUndo()
        table.insertColumn(at: focus.column)
    }

    func moveRowUp() {
        guard canMoveRowUp else { return }
        finishUndo()
        table.moveRow(from: focus.row - 1, to: focus.row - 2)
        focus.row -= 1
    }

    func moveRowDown() {
        guard canMoveRowDown else { return }
        finishUndo()
        table.moveRow(from: focus.row - 1, to: focus.row)
        focus.row += 1
    }

    func moveColumnLeft(undo: UndoCenter? = nil) {
        guard canMoveColumnLeft else { return }
        moveColumn(to: focus.column - 1, undo: undo)
    }

    func moveColumnRight(undo: UndoCenter? = nil) {
        guard canMoveColumnRight else { return }
        moveColumn(to: focus.column + 1, undo: undo)
    }

    private func moveColumn(to destination: Int, undo: UndoCenter?) {
        finishUndo()
        let position = focus
        table.moveColumn(from: position.column, to: destination)
        focus.column = destination
        guard let undo else { return }
        var notice = UndoCenter.Notice(title: String(localized: "Spalte \(destination + 1)")) { [weak self] in
            guard let self else { return }
            dismissUndo = nil
            table.moveColumn(from: destination, to: position.column)
            focus = position
        }
        notice.caption = "Verschoben"
        notice.symbol = "arrow.left.arrow.right"
        notice.actionHint = "Verschiebt die Spalte zurück"
        undo.show(notice)
        trackUndo(in: undo)
    }

    func setAlignment(_ alignment: MarkdownTable.Alignment) {
        table.setAlignment(alignment, column: focus.column)
    }

    var alignmentOfFocusedColumn: MarkdownTable.Alignment {
        table.alignments.indices.contains(focus.column) ? table.alignments[focus.column] : .none
    }

    func deleteRow(undo: UndoCenter? = nil) {
        guard canDeleteRow, table.rows.indices.contains(focus.row - 1) else { return }
        finishUndo()
        let position = focus
        let values = table.rows[position.row - 1]
        table.removeRow(at: position.row - 1)
        focus.row = min(position.row, table.rows.count)
        offerRemoval(String(localized: "Zeile \(position.row)"), undo: undo) { model in
            model.table.rows.insert(values, at: position.row - 1)
            model.focus = position
        }
    }

    func deleteColumn(undo: UndoCenter? = nil) {
        guard canDeleteColumn, table.header.indices.contains(focus.column) else { return }
        finishUndo()
        let position = focus
        let column = position.column
        let header = table.header[column]
        let alignment = alignmentOfFocusedColumn
        let values = table.rows.map { $0[column] }
        table.removeColumn(at: column)
        focus.column = min(column, table.columnCount - 1)
        offerRemoval(String(localized: "Spalte \(column + 1)"), undo: undo) { model in
            model.table.insertColumn(at: column)
            model.table.header[column] = header
            model.table.setAlignment(alignment, column: column)
            for (row, value) in values.enumerated() {
                model.table.rows[row][column] = value
            }
            model.focus = position
        }
    }

    /// Restore only the removed cells. Typing in other cells or appending a row must survive undo.
    private func offerRemoval(_ title: String, undo: UndoCenter?, restore: @escaping @MainActor (TableEditorModel) -> Void) {
        guard let undo else { return }
        undo.showDeletion(title) { [weak self] in
            guard let self else { return }
            dismissUndo = nil
            restore(self)
        }
        trackUndo(in: undo)
    }

    private func trackUndo(in undo: UndoCenter) {
        guard let id = undo.notice?.id else { return }
        dismissUndo = { [weak undo] in undo?.dismiss(id) }
    }

    /// End this draft's undo when the sheet closes or another command remaps rows or columns.
    func finishUndo() {
        dismissUndo?()
        dismissUndo = nil
    }
}

/// The table of a note as a grid of text fields in a sheet. "Fertig" gives the table back; the note holds it as Markdown text.
/// The columns share the width down to 96 pt each, wider tables scroll sideways.
struct TableEditorSheet: View {
    @Environment(AppEnvironment.self) private var environment
    let onCancel: () -> Void
    let onDone: (MarkdownTable) -> Void

    @State private var model: TableEditorModel
    @State private var confirmingDiscard = false
    @FocusState private var focusedCell: Cell?
    @State private var movedCell: Cell?
    @ScaledMetric(relativeTo: .body) private var scaledColumnWidth: CGFloat = 96

    private struct Cell: Hashable {
        let row: Int
        let column: Int
    }

    /// The narrowest a column gets, in points.
    static let minimumColumnWidth: CGFloat = 96

    init(table: MarkdownTable, onCancel: @escaping () -> Void, onDone: @escaping (MarkdownTable) -> Void) {
        self.onCancel = onCancel
        self.onDone = onDone
        _model = State(initialValue: TableEditorModel(table: table))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let columnWidth = Self.columnWidth(columns: model.table.columnCount, available: proxy.size.width,
                                                   scaledMinimum: scaledColumnWidth)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 12) {
                        ScrollViewReader { reader in
                            ScrollView(.horizontal) { grid(columnWidth: columnWidth) }
                                .onChange(of: focusedCell) { _, cell in
                                    if let cell { reader.scrollTo(cell) }
                                }
                        }
                        WrappingTextLabel.footnote("Die erste Zeile ist die Kopfzeile. In der Notiz steht die Tabelle als Markdown-Text.")
                            .padding(.horizontal, 16)
                    }
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .interactiveDismissDisabled(model.hasChanges)
            .alert("Tabellenänderungen verwerfen?", isPresented: $confirmingDiscard) {
                Button("Verwerfen", role: .destructive, action: onCancel)
                Button("Weiter bearbeiten", role: .cancel) {}
            }
            .navigationTitle("Tabelle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if model.hasChanges {
                            confirmingDiscard = true
                        } else {
                            onCancel()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done) { onDone(model.table) }.accessibilityIdentifier(AccessibilityID.NoteEditor.tableDone)
                }
            }
            // Reserve both rows on the same scroll surface so the table tools remain above the keyboard.
            .undoCapsuleHost(.sheet)
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .onAppear { focusedCell = Cell(row: model.focus.row, column: model.focus.column) }
            // The model moves the cursor (Weiter, a new row); a tap on a cell moves it the other way.
            .onChange(of: Cell(row: model.focus.row, column: model.focus.column)) { _, cell in
                if movedCell != cell, focusedCell != cell { focusedCell = cell }
            }
            .onChange(of: focusedCell) { _, cell in
                if let cell { model.focus = (cell.row, cell.column) }
            }
            // The menu can resign the first responder after its action. Reapply the
            // destination after that transition unless the user has selected another cell.
            .task(id: movedCell) {
                guard let target = movedCell else { return }
                await Task.yield()
                guard !Task.isCancelled, target == movedCell else { return }
                movedCell = nil
                guard model.focus == (target.row, target.column) else { return }
                focusedCell = target
            }
        }
        .onDisappear { model.finishUndo() }
    }

    /// Keep a full column in view even if the preferred text size would make it wider than the sheet.
    static func columnWidth(columns: Int, available: CGFloat, scaledMinimum: CGFloat = 0) -> CGFloat {
        let viewport = max(minimumColumnWidth, available - 32)
        return max(minimumColumnWidth, min(viewport, scaledMinimum), viewport / CGFloat(max(columns, 1)))
    }

    private func grid(columnWidth: CGFloat) -> some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<model.rowCount, id: \.self) { row in
                GridRow {
                    ForEach(0..<model.table.columnCount, id: \.self) { column in
                        cell(row: row, column: column)
                            .frame(width: columnWidth)
                            .id(Cell(row: row, column: column))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func cell(row: Int, column: Int) -> some View {
        let binding = Binding(get: { model.text(row: row, column: column) }, set: { model.editCell($0, row: row, column: column) })
        return TextField("", text: binding, axis: .vertical)
            .lineLimit(1...8)
            .font(row == 0 ? .body.weight(.semibold) : .body)
            .multilineTextAlignment(Self.textAlignment(model.table.alignments.indices.contains(column) ? model.table.alignments[column] : .none))
            .focused($focusedCell, equals: Cell(row: row, column: column))
            .submitLabel(.next)
            .onSubmit { model.advance(from: row, column: column) }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minHeight: 44, maxHeight: .infinity)
            .background(row == 0 ? Color(.secondarySystemFill) : Color.clear)
            .overlay(Rectangle().stroke(Color(.separator), lineWidth: 0.5))
            .accessibilityIdentifier(AccessibilityID.NoteEditor.tableCell(row: row, column: column))
            .accessibilityLabel(row == 0 ? String(localized: "Kopfzeile, Spalte \(column + 1)") : String(localized: "Zeile \(row), Spalte \(column + 1)"))
    }

    static func textAlignment(_ alignment: MarkdownTable.Alignment) -> TextAlignment {
        switch alignment {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
    }

    // MARK: Bar above the keyboard

    /// Use one fixed slot per action so a horizontal table scroll cannot hide a tool.
    private var bar: some View {
        HStack(spacing: 0) {
            editingTools
            Divider().frame(height: 28)
            Button { model.advance() } label: {
                Label("Weiter", systemImage: "arrow.right.to.line")
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(minWidth: 48, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier(AccessibilityID.NoteEditor.tableNext)
        }
        .keepsKeyboardOnTap()
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private enum AxisTool {
        case row, column

        var symbol: String { self == .row ? "rectangle.split.1x2" : "rectangle.split.2x1" }
        var name: LocalizedStringResource { self == .row ? "Zeile" : "Spalte" }
        var addTitle: LocalizedStringResource { self == .row ? "Zeile hinzufügen" : "Spalte hinzufügen" }
    }

    private func menuTitle(_ axis: AxisTool, title: String, index: Int) -> some View {
        HStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                Text(title).fixedSize()
                HStack(spacing: 3) {
                    Image(systemName: axis.symbol)
                    if index > 0 { Text(String(index)).font(.caption.monospacedDigit()) }
                }
                .dynamicTypeSize(...DynamicTypeSize.large)
                .fixedSize()
                Image(systemName: axis.symbol).font(.system(size: 18))
            }
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityLabel(Text(title))
        .accessibilityShowsLargeContentViewer { Text(title) }
    }

    private func addTool(_ axis: AxisTool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    Image(systemName: "plus")
                    Text(axis.name)
                }
                .fixedSize()
                Image(systemName: axis.symbol)
                    .font(.system(size: 21, weight: .medium))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .background(Color(.secondarySystemBackground), in: Circle())
                            .offset(x: 5, y: 4)
                    }
            }
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(axis.addTitle))
        .accessibilityShowsLargeContentViewer { Text(axis.addTitle) }
    }

    private var editingTools: some View {
        HStack(spacing: 0) {
            Menu {
                Button { model.insertRowAbove() } label: { Label("Zeile darüber einfügen", systemImage: "arrow.up.to.line") }
                    .disabled(!model.canInsertRowAbove)
                Button { model.duplicateRow() } label: { Label("Zeile duplizieren", systemImage: "plus.square.on.square") }
                    .disabled(!model.canDuplicateRow)
                Button { model.moveRowUp() } label: { Label("Zeile nach oben", systemImage: "arrow.up") }.disabled(!model.canMoveRowUp)
                Button { model.moveRowDown() } label: { Label("Zeile nach unten", systemImage: "arrow.down") }.disabled(!model.canMoveRowDown)
                Button(role: .destructive) { model.deleteRow(undo: environment.undo) } label: { Label("Zeile löschen", systemImage: "trash") }.disabled(!model.canDeleteRow)
            } label: {
                menuTitle(.row, title: model.focus.row == 0 ? String(localized: "Kopfzeile") : String(localized: "Zeile \(model.focus.row)"),
                          index: model.focus.row)
            }
            .accessibilityIdentifier("table.rowOptions")
            Menu {
                Button { model.insertColumnLeft() } label: { Label("Spalte links einfügen", systemImage: "arrow.left.to.line") }
                    .disabled(!model.canAddColumn)
                Button {
                    model.moveColumnLeft(undo: environment.undo)
                    movedCell = Cell(row: model.focus.row, column: model.focus.column)
                } label: {
                    Label("Spalte nach links verschieben", systemImage: "arrow.left")
                }
                .disabled(!model.canMoveColumnLeft)
                Button {
                    model.moveColumnRight(undo: environment.undo)
                    movedCell = Cell(row: model.focus.row, column: model.focus.column)
                } label: {
                    Label("Spalte nach rechts verschieben", systemImage: "arrow.right")
                }
                .disabled(!model.canMoveColumnRight)
                Menu("Ausrichtung") {
                    Picker("Ausrichtung", selection: Binding(get: { model.alignmentOfFocusedColumn }, set: { model.setAlignment($0) })) {
                        Text("Links").tag(MarkdownTable.Alignment.left)
                        Text("Zentriert").tag(MarkdownTable.Alignment.center)
                        Text("Rechts").tag(MarkdownTable.Alignment.right)
                        Text("Keine").tag(MarkdownTable.Alignment.none)
                    }
                }
                Button(role: .destructive) { model.deleteColumn(undo: environment.undo) } label: { Label("Spalte löschen", systemImage: "trash") }.disabled(!model.canDeleteColumn)
            } label: {
                menuTitle(.column, title: String(localized: "Spalte \(model.focus.column + 1)"), index: model.focus.column + 1)
            }
            .accessibilityIdentifier("table.columnOptions")
            .accessibilityValue(model.text(row: 0, column: model.focus.column))
            Divider().frame(height: 28)
            addTool(.row) { model.addRow() }
            addTool(.column) { model.addColumn() }
                .disabled(!model.canAddColumn)
        }
        .font(.subheadline)
        .padding(.horizontal, 8)
    }
}
