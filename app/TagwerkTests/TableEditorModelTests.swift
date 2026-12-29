import Testing
import TagwerkCore
@testable import Tagwerk

/// The state of the table editor: where the cursor goes and what can be done in which cell.
@MainActor
struct TableEditorModelTests {
    private func model(columns: Int = 2, rows: Int = 2) -> TableEditorModel {
        let header = (1...columns).map { "H\($0)" }
        let body = (1...max(rows, 1)).prefix(rows).map { row in (1...columns).map { "r\(row)c\($0)" } }
        return TableEditorModel(table: MarkdownTable(header: header, rows: Array(body)))
    }

    @Test func newTableTracksOnlyOutstandingCellEdits() {
        let model = TableEditorModel(table: .empty)
        model.advance()
        #expect(!model.hasChanges)
        model.editCell("Title", row: 0, column: 1)
        #expect(model.hasChanges)
        model.editCell("Value", row: 1, column: 1)
        model.editCell("", row: 0, column: 1)
        #expect(model.hasChanges)
        model.editCell("", row: 1, column: 1)
        #expect(!model.hasChanges)
    }

    @Test func existingTableTracksStructureAndAlignmentUntilRestored() {
        let model = model()
        model.focus = (1, 0)
        #expect(!model.hasChanges)
        model.moveRowDown()
        #expect(model.hasChanges)
        model.moveRowUp()
        #expect(!model.hasChanges)
        model.setAlignment(.center)
        #expect(model.hasChanges)
        model.setAlignment(.none)
        #expect(!model.hasChanges)
        model.addColumn()
        #expect(model.hasChanges)
        model.deleteColumn()
        #expect(!model.hasChanges)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.deleteRow(undo: undo)
        #expect(model.hasChanges)
        undo.perform()
        #expect(!model.hasChanges)
    }

    @Test func lineBreakAdvancesOnceWithoutChangingTheCell() {
        let model = model()
        model.editCell("H\n1", row: 0, column: 0)
        model.advance(from: 0, column: 0)
        #expect(model.focus == (0, 1))
        #expect(model.text(row: 0, column: 0) == "H1")
        model.editCell("price\nper\r\nunit", row: 0, column: 1)
        #expect(model.text(row: 0, column: 1) == "price per unit")
        #expect(model.focus == (0, 1))
    }

    @Test func advance_movesThroughCellsAndAddsRow() {
        let model = model(columns: 2, rows: 1)
        #expect(model.focus == (0, 0))
        model.advance()
        #expect(model.focus == (0, 1))
        // The end of a row: the first cell of the next one.
        model.advance()
        #expect(model.focus == (1, 0))
        model.advance()
        #expect(model.focus == (1, 1))
        // After the last cell: a new row.
        model.advance()
        #expect(model.focus == (2, 0))
        #expect(model.table.rows.count == 2 && model.table.rows[1] == ["", ""])
    }

    @Test func rowUndoRestoresTheCursorAndPreservesLaterEdits() {
        let model = model()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.focus = (1, 1)
        model.deleteRow(undo: undo)
        #expect(model.table.rows == [["r2c1", "r2c2"]])
        model.setText("Edited", row: 1, column: 0)
        model.addRow()
        undo.perform()
        #expect(model.table.rows == [["r1c1", "r1c2"], ["Edited", "r2c2"], ["", ""]])
        #expect(model.focus == (1, 1))
    }

    @Test func columnUndoRestoresAlignmentAndLeavesAppendedRowsIntact() {
        let model = model()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.focus = (1, 0)
        model.setAlignment(.right)
        model.deleteColumn(undo: undo)
        #expect(model.table.header == ["H2"])
        model.addRow()
        model.setText("New", row: 3, column: 0)
        undo.perform()
        #expect(model.table.header == ["H1", "H2"])
        #expect(model.alignmentOfFocusedColumn == .right)
        #expect(model.table.rows == [["r1c1", "r1c2"], ["r2c1", "r2c2"], ["", "New"]])
        #expect(model.focus == (1, 0))
    }

    @Test func tableUndoIsScopedToTheCurrentStructureAndSheet() {
        let model = model()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.deleteColumn(undo: undo)
        #expect(undo.notice != nil)
        model.addColumn()
        #expect(undo.notice == nil)
        model.deleteColumn(undo: undo)
        model.finishUndo()
        #expect(undo.notice == nil)
        model.focus = (1, 0)
        model.deleteRow(undo: undo)
        undo.showDeletion("Other") {}
        model.finishUndo()
        #expect(undo.notice?.title == "Other")
    }

    @Test func canDeleteRow_falseOnHeader() {
        let model = model()
        #expect(!model.canDeleteRow)
        model.deleteRow()
        #expect(model.table.rows.count == 2)
        model.focus = (1, 0)
        #expect(model.canDeleteRow)
        model.deleteRow()
        #expect(model.table.rows.count == 1)
        #expect(model.focus.row == 1)
    }

    @Test func editingDecember_preservesMonthlyValuesAndAlignments() throws {
        let text = """
        | Title | Jan | Feb | Mar | Apr | May | Jun | Jul | Aug | Sep | Oct | Nov | Dec |
        | :---- | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: | :-: |
        | Sales | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 |
        """
        let table = try #require(MarkdownTable.blocks(in: text).first?.table)
        let model = TableEditorModel(table: table)
        model.editCell("24", row: 1, column: 12)
        let updated = MarkdownTable.replacing(blockAt: 0, with: model.table, in: text)
        let saved = try #require(MarkdownTable.blocks(in: updated).first?.table)
        #expect(saved.header == ["Title", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
        #expect(saved.rows == [["Sales", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "24"]])
        let expectedAlignments: [MarkdownTable.Alignment] = [.left] + Array(repeating: .right, count: 11) + [.center]
        #expect(saved.alignments == expectedAlignments)
    }

    @Test func canAddColumn_falseAtSixteen() {
        let model = model(columns: 13)
        for count in 14...16 {
            #expect(model.canAddColumn)
            model.addColumn()
            #expect(model.table.columnCount == count && model.focus == (0, count - 1))
        }
        #expect(!model.canAddColumn)
        model.editCell("Last", row: 0, column: 15)
        let fullTable = model.table
        model.addColumn()
        model.insertColumnLeft()
        #expect(model.table == fullTable)
        #expect(model.text(row: 0, column: 15) == "Last")
    }

    @Test func canDeleteColumn_falseWithOneColumnLeft() {
        let model = model(columns: 2)
        #expect(model.canDeleteColumn)
        model.focus = (0, 1)
        model.deleteColumn()
        #expect(model.table.columnCount == 1 && model.focus == (0, 0))
        #expect(!model.canDeleteColumn)
        model.deleteColumn()
        #expect(model.table.columnCount == 1)
    }

    @Test func rowActions_followTheRowOfTheCursor() {
        let model = model(columns: 1, rows: 3)
        // The header can be neither moved nor have a row inserted above it.
        #expect(!model.canInsertRowAbove && !model.canMoveRowUp && !model.canMoveRowDown)
        model.focus = (1, 0)
        #expect(model.canInsertRowAbove && !model.canMoveRowUp && model.canMoveRowDown)
        model.moveRowDown()
        #expect(model.table.rows == [["r2c1"], ["r1c1"], ["r3c1"]] && model.focus.row == 2)
        model.moveRowUp()
        #expect(model.table.rows == [["r1c1"], ["r2c1"], ["r3c1"]] && model.focus.row == 1)
        model.focus = (3, 0)
        #expect(!model.canMoveRowDown)
        model.insertRowAbove()
        #expect(model.table.rows == [["r1c1"], ["r2c1"], [""], ["r3c1"]])
    }

    @Test func columnMovesKeepTheFocusedCellAndStopAtBothEdges() {
        let model = model(columns: 3)
        let original = model.table
        #expect(!model.canMoveColumnLeft && model.canMoveColumnRight)
        model.moveColumnLeft()
        #expect(model.table == original && model.focus == (0, 0))
        model.moveColumnRight()
        #expect(model.focus == (0, 1) && model.text(row: 0, column: 1) == "H1")

        model.focus = (2, 1)
        #expect(model.canMoveColumnLeft && model.canMoveColumnRight)
        model.moveColumnRight()
        #expect(model.focus == (2, 2) && model.text(row: 2, column: 2) == "r2c1")
        #expect(model.canMoveColumnLeft && !model.canMoveColumnRight)
        model.moveColumnRight()
        #expect(model.focus == (2, 2) && model.table.header == ["H2", "H3", "H1"])
        model.moveColumnLeft()
        model.moveColumnLeft()
        #expect(model.focus == (2, 0) && model.table == original)
    }

    @Test func columnMovesAreDisabledWithOnlyOneColumn() {
        let model = model(columns: 1)
        let original = model.table
        #expect(!model.canMoveColumnLeft && !model.canMoveColumnRight)
        model.moveColumnLeft()
        model.moveColumnRight()
        #expect(model.table == original && model.focus == (0, 0))
    }

    @Test func columnMoveUndoReordersLaterEditsAndRestoresFocus() {
        let model = model()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.focus = (1, 0)
        model.setAlignment(.right)
        model.moveColumnRight(undo: undo)
        #expect(model.focus == (1, 1) && model.alignmentOfFocusedColumn == .right)
        #expect(undo.notice != nil)
        model.setAlignment(.center)
        model.setText("Edited", row: 1, column: 1)
        model.addRow()
        model.setText("New", row: 3, column: 1)
        undo.perform()
        #expect(model.table.header == ["H1", "H2"])
        #expect(model.table.alignments == [.center, .none])
        #expect(model.table.rows == [["Edited", "r1c2"], ["r2c1", "r2c2"], ["New", ""]])
        #expect(model.focus == (1, 0))
    }

    @Test func validColumnMovesReplaceStaleUndoAndEdgeActionsKeepIt() {
        let model = model(columns: 3)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.deleteColumn(undo: undo)
        let deletion = undo.notice?.id
        model.moveColumnLeft(undo: undo)
        #expect(deletion != nil && undo.notice?.id == deletion)
        model.moveColumnRight(undo: undo)
        let move = undo.notice?.id
        #expect(move != nil && move != deletion)
        model.moveColumnRight(undo: undo)
        #expect(undo.notice?.id == move)
        model.insertColumnLeft()
        #expect(undo.notice == nil)
    }

    @Test(arguments: [1, 2]) func duplicateRowInsertsAnIndependentCopyAndKeepsTheColumn(_ row: Int) {
        let model = model()
        model.focus = (row, 1)
        model.setAlignment(.right)
        model.setText("", row: row, column: 0)
        model.setText("A | B", row: row, column: 1)
        let original = model.table
        var expectedRows = original.rows
        expectedRows.insert(["", "A | B"], at: row)

        #expect(model.canDuplicateRow)
        model.duplicateRow()

        #expect(model.table.rows == expectedRows)
        #expect(model.table.header == original.header)
        #expect(model.table.alignments == original.alignments)
        #expect(model.focus == (row + 1, 1))
        model.setText("Edited copy", row: model.focus.row, column: model.focus.column)
        #expect(model.table.rows[row - 1] == original.rows[row - 1])
    }

    @Test(arguments: [0, 3]) func duplicateRowRequiresAnExistingBodyRow(_ row: Int) {
        let model = model()
        let original = model.table
        model.focus = (row, 1)

        #expect(!model.canDuplicateRow)
        model.duplicateRow()

        #expect(model.table == original)
        #expect(model.focus == (row, 1))
    }

    @Test func duplicateRowAfterColumnMoveKeepsTheNewOrderAndClearsUndo() {
        let model = model()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.focus = (1, 0)
        model.moveColumnRight(undo: undo)
        #expect(undo.notice != nil)

        model.duplicateRow()
        #expect(undo.notice == nil)
        undo.perform()
        #expect(model.table.header == ["H2", "H1"])
        #expect(model.table.rows == [["r1c2", "r1c1"], ["r1c2", "r1c1"], ["r2c2", "r2c1"]])
        #expect(model.focus == (2, 1))
    }

    @Test func duplicateRowDismissesPendingTableDeletionUndo() {
        let model = model()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.focus = (1, 1)
        model.deleteColumn(undo: undo)
        #expect(undo.notice != nil)

        model.duplicateRow()

        #expect(undo.notice == nil)
        undo.perform()
        #expect(model.table.rows == [["r1c1"], ["r1c1"], ["r2c1"]])
        #expect(model.focus == (2, 0))
    }

    @Test func cellText_readsAndWritesHeaderAndBody() {
        let model = model()
        #expect(model.text(row: 0, column: 1) == "H2" && model.text(row: 2, column: 0) == "r2c1")
        model.setText("Neu", row: 0, column: 0)
        model.setText("Wert", row: 1, column: 1)
        #expect(model.table.header[0] == "Neu" && model.table.rows[0][1] == "Wert")
        // A cell that does not exist reads as empty and ignores writes.
        #expect(model.text(row: 9, column: 0) == "" && model.text(row: 0, column: 9) == "")
        model.setText("x", row: 9, column: 0)
        #expect(model.table == model.table)
    }

    @Test func alignment_isThatOfTheColumnOfTheCursor() {
        let model = model()
        model.focus = (1, 1)
        #expect(model.alignmentOfFocusedColumn == .none)
        model.setAlignment(.right)
        #expect(model.alignmentOfFocusedColumn == .right && model.table.alignments == [.none, .right])
    }

    @Test func columnWidth_sharesTheWidthDownToTheMinimum() {
        #expect(TableEditorSheet.columnWidth(columns: 3, available: 392) == 120)
        #expect(TableEditorSheet.columnWidth(columns: 8, available: 392) == TableEditorSheet.minimumColumnWidth)
        #expect(TableEditorSheet.columnWidth(columns: 1, available: 0) == TableEditorSheet.minimumColumnWidth)
    }

    @Test func largeTextColumnWidth_growsUpToOneCompleteColumn() {
        #expect(TableEditorSheet.columnWidth(columns: 3, available: 392, scaledMinimum: 180) == 180)
        #expect(TableEditorSheet.columnWidth(columns: 8, available: 320, scaledMinimum: 400) == 288)
        #expect(TableEditorSheet.columnWidth(columns: 8, available: 320, scaledMinimum: 72) == 96)
    }
}
