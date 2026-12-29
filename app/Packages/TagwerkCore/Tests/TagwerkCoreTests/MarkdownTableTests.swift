import Foundation
import Testing
@testable import TagwerkCore

struct MarkdownTableTests {
    private static let one = "| A | B |\n|---|---|\n| 1 | 2 |"

    // MARK: Finding blocks

    @Test func toolbarMatchesTheRendererForHeadersRowsAndNonTableLines() {
        let fixtures = [
            "Text davor\n\(Self.one)\n\n🧭 Text danach\n",
            "Ein | Satz\n\nA | B\n:--- | ---:\nx \\| y | z\nText ohne Trennzeichen",
            "> | A |\n> |---|\n> | 1 |\n\n- | B |\n  |---|\n  | 2 |",
            "~~~\n\n\(Self.one)\n\n~~~\n\n\(Self.one)",
            "Text\r\n\r\n| A |\r\n|---|\r\n| 3 |\r\n",
            "| A |\n|---|\n\u{00A0}\n| B |",
            "| A |\n:---:\n| B |",
            "Title\n---\n\nText",
            "Kein | Block\n\n| Text |.\n\n\(Self.one)\n\n\(Self.one)"
        ]
        for text in fixtures { checkToolbar(in: text) }
    }

    private func checkToolbar(in text: String) {
        let blocks = MarkdownTable.blocks(in: text)
        let lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }
        for (index, line) in lines.enumerated() {
            let expected = blocks.contains { $0.lines.contains(index + 1) }
            for cursor in [line.startIndex, line.endIndex] {
                #expect(MarkdownTable.isTableLine(at: cursor, in: text) == expected, "Line \(index + 1) in \(text)")
            }
        }
    }

    @Test func toolbarRetainsListContextAcrossBlankLines() {
        let indented = "  | A | B |\n  | --- | --- |\n  | 1 | 2 |"
        let nested = "- Eintrag\n\n" + indented
        let options = NoteHTMLRenderer.RenderOptions(tableLinks: true)
        // The same paragraph in isolation really is a top-level table. Losing the
        // preceding list marker would offer an edit action with no corresponding link.
        #expect(MarkdownTable.blocks(in: indented).map(\.lines) == [1...3])
        #expect(MarkdownTable.blocks(in: nested).isEmpty)
        #expect(!NoteHTMLRenderer.html(markdown: nested, options: options).contains("href=\"tagwerk-table:"))
        let mixed = nested + "\n\n| C |\n|---|\n| 3 |"
        let html = NoteHTMLRenderer.html(markdown: mixed, options: options)
        #expect(MarkdownTable.blocks(in: mixed).map(\.lines) == [7...9])
        #expect(html.contains("href=\"tagwerk-table:0\">C</a>"))
        #expect(!html.contains("href=\"tagwerk-table:1\""))
        for text in [indented, nested, mixed, "Absatz\n\n" + indented,
                     "1. Eintrag\r\n\r\n   | A |\r\n   |---|\r\n   | 1 |",
                     "- Liste\n\n  - Unterpunkt\n\n    | A |\n    |---|\n    | 1 |"] {
            checkToolbar(in: text)
        }
    }

    @Test func toolbarSkipsTablesInsideHTMLAndKeepsTheNextTableEditable() {
        let options = NoteHTMLRenderer.RenderOptions(tableLinks: true)
        let containers = [
            ("<!--", "-->"), ("<pre>", "</pre>"), ("<script>", "</script>"),
            ("<style>", "</style>"), ("<textarea>", "</textarea>"),
            ("<?example", "?>"), ("<!DOCTYPE", ">"), ("<![CDATA[", "]]>")
        ]
        // The isolated paragraph is a table, but it has no editor link inside an HTML block.
        #expect(MarkdownTable.blocks(in: Self.one).map(\.lines) == [1...3])
        for (opening, closing) in containers {
            let hidden = "\(opening)\n\n\(Self.one)\n\n\(closing)"
            #expect(MarkdownTable.blocks(in: hidden).isEmpty)
            #expect(!NoteHTMLRenderer.html(markdown: hidden, options: options).contains("href=\"tagwerk-table:"))
            checkToolbar(in: hidden)

            let mixed = hidden + "\n\n| C |\n|---|\n| 3 |"
            let html = NoteHTMLRenderer.html(markdown: mixed, options: options)
            #expect(MarkdownTable.blocks(in: mixed).map(\.lines) == [9...11])
            #expect(html.contains("href=\"tagwerk-table:0\">C</a>"))
            #expect(!html.contains("href=\"tagwerk-table:1\""))
            checkToolbar(in: mixed)
        }
    }

    @Test func toolbarAndEditActionCountMarkdownLinesAfterPastedUnicode() throws {
        let text = "<!-- One\u{2028}Two -->\n\n| A\u{2029}B |\n|---|\n| 3 |"
        let cell = try #require(text.range(of: "3"))
        let line = NoteEditTarget.line(atOffset: text.distance(from: text.startIndex, to: cell.lowerBound), in: text)
        #expect(line == 5)
        #expect(MarkdownTable.blocks(in: text).map(\.lines) == [3...5])
        #expect(MarkdownTable.tableContext(at: cell.lowerBound, in: text)?.line == line)
        #expect(MarkdownTable.blockIndex(containingLine: line, in: text) == 0)
        checkToolbar(in: text)
    }

    @Test func toolbarAgreesWithIndentedCodeFencesAndAdjacentParagraphs() {
        let fixtures = [
            "  ~~~markdown\n\n\(Self.one)\n\n  ~~~\n\n\(Self.one)",
            "   ```markdown\n\n\(Self.one)\n\n   ```\n\n\(Self.one)",
            "    ~~~\n\n\(Self.one)\n\nDanach",
            "    ```\n\n\(Self.one)\n\nDanach",
            "- Eintrag\n\n  ~~~\n\n  | X |\n  |---|\n\n  ~~~\n\n\(Self.one)",
            "~~~~\n~~~\n\n\(Self.one)\n\n~~~~\n\n\(Self.one)",
            "Einleitung\nNoch keine Tabelle\n\(Self.one)\n# Überschrift\nText danach",
            "\(Self.one)\n> Zitat\n\n- Kein Tabelleninhalt\n\n\(Self.one)\n\nSchluss"
        ]
        for text in fixtures { checkToolbar(in: text) }
    }

    @Test func toolbarSkipsOrdinaryParagraphsAndLimitsTableParsingToTheCurrentBlock() throws {
        let other = String(repeating: Self.one + "\n\n", count: 100)
        let text = other + "Nur ein | Satz\n\n| X |\n|---|\n| 🧭 |\n\n" + other
        let plain = try #require(text.range(of: "Satz"))
        #expect(MarkdownTable.tableContext(at: plain.lowerBound, in: text) == nil)
        let row = try #require(text.range(of: "🧭"))
        let context = try #require(MarkdownTable.tableContext(at: row.lowerBound, in: text))
        #expect(context.source == "| X |\n|---|\n| 🧭 |")
        #expect(context.line == 3)
        let nested = "- Eintrag\n\n  | X |\n  |---|\n  | 1 |\n\n" + other
        let header = try #require(nested.range(of: "X"))
        let expanded = try #require(MarkdownTable.tableContext(at: header.lowerBound, in: nested))
        #expect(expanded.source == "- Eintrag\n\n  | X |\n  |---|")
        #expect(expanded.line == 3)
        let comment = "<!--\n\nNur ein | Satz\n\n\(Self.one)\n\n-->\n\n" + other
        let sentence = try #require(comment.range(of: "Satz"))
        #expect(MarkdownTable.tableContext(at: sentence.lowerBound, in: comment) == nil)
        let cell = try #require(comment.range(of: "A"))
        let candidate = try #require(MarkdownTable.tableContext(at: cell.lowerBound, in: comment))
        #expect(candidate.source == "<!--\n\nNur ein | Satz\n\n| A | B |\n|---|---|")
        #expect(candidate.line == 5)
    }

    @Test func blocks_findsTwoTablesWithLineRanges() {
        let text = "Intro\n\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n\nZwischen\n\n| X |\n|---|\n| y |\n"
        let blocks = MarkdownTable.blocks(in: text)
        #expect(blocks.count == 2)
        #expect(blocks[0].lines == 3...6)
        #expect(blocks[0].table.header == ["A", "B"])
        #expect(blocks[0].table.rows == [["1", "2"], ["3", "4"]])
        #expect(blocks[1].lines == 10...12)
        #expect(blocks[1].table.header == ["X"])
        #expect(blocks[1].table.rows == [["y"]])
    }

    @Test func blocks_skipsTableInCodeFence() {
        let text = "```\n| A | B |\n|---|---|\n| 1 | 2 |\n```\n\n| C |\n|---|\n| 3 |"
        let blocks = MarkdownTable.blocks(in: text)
        #expect(blocks.count == 1)
        #expect(blocks[0].table.header == ["C"])
        #expect(blocks[0].lines == 7...9)
    }

    @Test func blocks_needsSeparatorLine() {
        #expect(MarkdownTable.blocks(in: "| A | B |\n| 1 | 2 |").isEmpty)
        #expect(MarkdownTable.blocks(in: "Nur | ein | Text").isEmpty)
    }

    @Test func blocks_skipsTablesInsideQuotesAndLists() {
        let text = "> | A |\n> |---|\n> | 1 |\n\n- | B |\n  |---|\n  | 2 |\n\n| C |\n|---|\n| 3 |"
        let blocks = MarkdownTable.blocks(in: text)
        #expect(blocks.count == 1)
        #expect(blocks[0].table.header == ["C"])
    }

    @Test func blocks_tableDirectlyBehindParagraphLine() {
        // The parser reports the range of such a table from the first line of the paragraph; the block starts at its header.
        let blocks = MarkdownTable.blocks(in: "Text davor\n| A | B |\n|---|---|\n| 1 | 2 |")
        #expect(blocks.count == 1)
        #expect(blocks[0].lines == 2...4)
        #expect(blocks[0].table.header == ["A", "B"])
        let longer = MarkdownTable.blocks(in: "Eins\nZwei\nDrei\n| A | B |\n|---|---|")
        #expect(longer.first?.lines == 4...5)
        #expect(longer.first?.table.rows.isEmpty == true)
    }

    @Test func blocks_handlesCRLF() {
        let blocks = MarkdownTable.blocks(in: "Text\r\n\r\n| A | B |\r\n|---|---|\r\n| 1 | 2 |\r\n")
        #expect(blocks.count == 1)
        #expect(blocks[0].lines == 3...5)
        #expect(blocks[0].table.rows == [["1", "2"]])
    }

    // MARK: Parsing

    @Test func parse_alignments() {
        let blocks = MarkdownTable.blocks(in: "| A | B | C | D |\n|:--|:-:|--:|---|\n| 1 | 2 | 3 | 4 |")
        #expect(blocks.first?.table.alignments == [.left, .center, .right, .none])
    }

    @Test func parse_escapedPipeInCell() {
        let table = MarkdownTable.blocks(in: "| A | B |\n|---|---|\n| a \\| b | c |")[0].table
        #expect(table.rows == [["a | b", "c"]])
    }

    @Test func parse_keepsInlineMarkdownOfCells() {
        let table = MarkdownTable.blocks(in: "| **Titel** | [Link](https://example.com) |\n|---|---|\n| `code` | _kursiv_ |")[0].table
        #expect(table.header == ["**Titel**", "[Link](https://example.com)"])
        #expect(table.rows == [["`code`", "_kursiv_"]])
    }

    @Test func parse_tablesWithoutOuterPipesAndShortRows() {
        let table = MarkdownTable.blocks(in: "A | B | C\n--|--|--\n1 | 2\n4 | 5 | 6")[0].table
        #expect(table.header == ["A", "B", "C"])
        #expect(table.rows == [["1", "2", ""], ["4", "5", "6"]])
    }

    // MARK: Writing

    @Test func markdown_padsColumns() {
        var table = MarkdownTable(header: ["Name", "Menge"], alignments: [.none, .right], rows: [["Äpfel", "3"], ["Birnen", "12"]])
        #expect(table.markdown() == "| Name   | Menge |\n| ------ | ----: |\n| Äpfel  |     3 |\n| Birnen |    12 |")
        table.setAlignment(.center, column: 0)
        #expect(table.markdown().components(separatedBy: "\n")[1] == "| :----: | ----: |")
    }

    @Test func markdown_escapesPipeAndFlattensLineBreak() {
        let table = MarkdownTable(header: ["A", "B"], alignments: [.none, .none], rows: [["x|y", "eins\nzwei"]])
        let markdown = table.markdown()
        #expect(markdown.contains("x\\|y"))
        #expect(markdown.contains("eins zwei"))
        #expect(!markdown.contains("eins\nzwei"))
        #expect(markdown.components(separatedBy: "\n").count == 3)
    }

    @Test func roundTrip_parseMarkdownParse_isEqual() {
        let original = MarkdownTable(header: ["Spalte|eins", "**zwei**", ""], alignments: [.left, .center, .right],
                                     rows: [["a | b", "c", "ä"], ["", "", ""], ["`x`", "[l](https://e.com)", "9"]])
        let parsed = MarkdownTable.blocks(in: original.markdown())
        #expect(parsed.count == 1)
        #expect(parsed[0].table == original)
        #expect(MarkdownTable.blocks(in: parsed[0].table.markdown())[0].table == original)
    }

    @Test func empty_isThreeColumnsHeaderAndTwoRows() {
        let table = MarkdownTable.empty
        #expect(table.header.count == 3 && table.rows.count == 2)
        #expect(table.rows.allSatisfy { $0.count == 3 })
        #expect(MarkdownTable.blocks(in: table.markdown()).first?.table == table)
    }

    // MARK: Replacing

    @Test func replacing_touchesOnlyTheBlock() {
        let before = "Titel  \n\n  Absatz mit Leerzeichen \t\n\n"
        let after = "\n\n- [ ] Aufgabe\n```\n| code |\n```\nEnde ohne Umbruch"
        let text = before + Self.one + after
        var table = MarkdownTable.blocks(in: text)[0].table
        table.insertRow(at: 1)
        table.rows[1] = ["neu", "Zeile"]
        let result = MarkdownTable.replacing(blockAt: 0, with: table, in: text)
        #expect(result == before + table.markdown() + after)
        #expect(result.hasPrefix(before) && result.hasSuffix(after))
    }

    @Test func replacing_keepsCRLF() {
        let text = "Text\r\n\r\n| A | B |\r\n|---|---|\r\n| 1 | 2 |\r\n\r\nEnde"
        var table = MarkdownTable.blocks(in: text)[0].table
        table.insertRow(at: 1)
        let result = MarkdownTable.replacing(blockAt: 0, with: table, in: text)
        #expect(result.hasPrefix("Text\r\n\r\n| A "))
        #expect(!result.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        #expect(result.hasSuffix("\r\n\r\nEnde"))
    }

    @Test func replacing_secondTableLeavesFirstAlone() {
        let text = "| A |\n|---|\n| 1 |\n\n| B |\n|---|\n| 2 |\n"
        var table = MarkdownTable.blocks(in: text)[1].table
        table.header = ["Neu"]
        let result = MarkdownTable.replacing(blockAt: 1, with: table, in: text)
        #expect(result.hasPrefix("| A |\n|---|\n| 1 |\n\n"))
        #expect(MarkdownTable.blocks(in: result).map(\.table.header) == [["A"], ["Neu"]])
        #expect(result.hasSuffix("| 2 |\n") || result.hasSuffix("| 2   |\n") || result.hasSuffix("\n"))
    }

    @Test func replacing_unknownIndexChangesNothing() {
        #expect(MarkdownTable.replacing(blockAt: 3, with: .empty, in: Self.one) == Self.one)
        #expect(MarkdownTable.replacing(blockAt: -1, with: .empty, in: Self.one) == Self.one)
    }

    // MARK: Editing

    @Test func insertColumn_stopsAtEight() {
        var table = MarkdownTable.empty
        for _ in 0..<10 { table.insertColumn(at: 0) }
        #expect(table.header.count == MarkdownTable.maximumColumns)
        #expect(table.alignments.count == MarkdownTable.maximumColumns)
        #expect(table.rows.allSatisfy { $0.count == MarkdownTable.maximumColumns })
    }

    @Test func insertColumn_atIndexKeepsOtherCells() {
        var table = MarkdownTable(header: ["A", "B"], alignments: [.left, .right], rows: [["1", "2"]])
        table.insertColumn(at: 1)
        #expect(table.header == ["A", "", "B"])
        #expect(table.alignments == [.left, .none, .right])
        #expect(table.rows == [["1", "", "2"]])
    }

    @Test func removeColumn_keepsLast() {
        var table = MarkdownTable(header: ["A", "B"], alignments: [.left, .right], rows: [["1", "2"]])
        table.removeColumn(at: 0)
        #expect(table.header == ["B"] && table.alignments == [.right] && table.rows == [["2"]])
        table.removeColumn(at: 0)
        #expect(table.header == ["B"])
    }

    @Test func removeRow_neverRemovesHeader() {
        var table = MarkdownTable(header: ["A"], alignments: [.none], rows: [["1"], ["2"]])
        table.removeRow(at: 0)
        #expect(table.rows == [["2"]])
        table.removeRow(at: 0)
        table.removeRow(at: 0)
        #expect(table.rows.isEmpty)
        #expect(table.header == ["A"])
    }

    @Test func insertRow_addsEmptyRowOfSameWidth() {
        var table = MarkdownTable(header: ["A", "B"], alignments: [.none, .none], rows: [["1", "2"]])
        table.insertRow(at: 0)
        table.insertRow(at: 99)
        #expect(table.rows == [["", ""], ["1", "2"], ["", ""]])
    }

    @Test func moveRow() {
        var table = MarkdownTable(header: ["A"], alignments: [.none], rows: [["1"], ["2"], ["3"]])
        table.moveRow(from: 0, to: 2)
        #expect(table.rows == [["2"], ["3"], ["1"]])
        table.moveRow(from: 2, to: 0)
        #expect(table.rows == [["1"], ["2"], ["3"]])
        table.moveRow(from: 5, to: 0)
        #expect(table.rows == [["1"], ["2"], ["3"]])
    }

    @Test func moveColumn_keepsHeadersAlignmentsAndCellsTogether() {
        let original = MarkdownTable(
            header: ["A", "**B**", "C"],
            alignments: [.left, .center, .right],
            rows: [["1|2", "3", "4"], ["5", "6"]]
        )
        var table = original
        table.moveColumn(from: 0, to: 2)
        #expect(table.header == ["**B**", "C", "A"])
        #expect(table.alignments == [.center, .right, .left])
        #expect(table.rows == [["3", "4", "1|2"], ["6", "", "5"]])
        #expect(MarkdownTable.blocks(in: table.markdown()).first?.table == table)
        table.moveColumn(from: 2, to: 0)
        #expect(table == original)
    }

    @Test func moveColumn_ignoresSameOrInvalidIndices() {
        let original = MarkdownTable(header: ["A", "B"], alignments: [.left, .right], rows: [["1", "2"]])
        var table = original
        for (source, destination) in [(0, 0), (-1, 0), (2, 0), (0, -1), (0, 2)] {
            table.moveColumn(from: source, to: destination)
            #expect(table == original)
        }
    }

    // MARK: Cursor

    @Test func blockIndex_forCursorLine() {
        let text = "Text\n\n| A |\n|---|\n| 1 |\n\nMitte\n\n| B |\n|---|\n| 2 |"
        #expect(MarkdownTable.blockIndex(containingLine: 1, in: text) == nil)
        #expect(MarkdownTable.blockIndex(containingLine: 3, in: text) == 0)
        #expect(MarkdownTable.blockIndex(containingLine: 5, in: text) == 0)
        #expect(MarkdownTable.blockIndex(containingLine: 6, in: text) == nil)
        #expect(MarkdownTable.blockIndex(containingLine: 11, in: text) == 1)
        #expect(MarkdownTable.blockIndex(containingLine: 99, in: text) == nil)
    }

    @Test func index_inLink() {
        #expect(MarkdownTable.index(inLink: "tagwerk-table:0") == 0)
        #expect(MarkdownTable.index(inLink: "TAGWERK-TABLE:12") == 12)
        for url in ["tagwerk-table:", "tagwerk-table:-1", "tagwerk-table:1x", "tagwerk-table:١", "tagwerk-edit:1", "https://example.com", "tagwerk-table:1234567"] {
            #expect(MarkdownTable.index(inLink: url) == nil, "\(url)")
        }
    }

    // MARK: Inserting

    @Test func inserting_putsABlankLineOnBothSides() {
        let table = MarkdownTable(header: ["A", "B"], rows: [["1", "2"]])
        let text = "Eins\nZwei\nDrei"
        let result = MarkdownTable.inserting(table, into: text, atOffset: "Eins\nZwei".count)
        #expect(result.text == "Eins\nZwei\n\n" + table.markdown() + "\n\nDrei")
        // The line behind the table is no row of it.
        let blocks = MarkdownTable.blocks(in: result.text)
        #expect(blocks.count == 1 && blocks[0].table == table)
        #expect(blocks[0].table.rows == [["1", "2"]])
        // The writing goes on in the blank line behind the table.
        #expect(String(result.text.dropFirst(result.cursorOffset)) == "\nDrei")
    }

    @Test func inserting_atTheEndsAndWithExistingBlankLines() {
        let table = MarkdownTable(header: ["A"], rows: [["1"]])
        let block = table.markdown()
        #expect(MarkdownTable.inserting(table, into: "", atOffset: 0).text == block + "\n")
        #expect(MarkdownTable.inserting(table, into: "Text", atOffset: 4).text == "Text\n\n" + block + "\n")
        #expect(MarkdownTable.inserting(table, into: "Text\n", atOffset: 5).text == "Text\n\n" + block + "\n")
        #expect(MarkdownTable.inserting(table, into: "Text\n\nNach", atOffset: 6).text == "Text\n\n" + block + "\n\nNach")
        // Beyond the text: at the end.
        #expect(MarkdownTable.inserting(table, into: "Text", atOffset: 99).text == "Text\n\n" + block + "\n")
    }

    @Test func inserting_cursorStandsBehindTheBlock() {
        let table = MarkdownTable(header: ["A"], rows: [["1"]])
        let result = MarkdownTable.inserting(table, into: "Vor\nNach", atOffset: 3)
        let index = result.text.index(result.text.startIndex, offsetBy: result.cursorOffset)
        #expect(result.text[..<index].hasSuffix(table.markdown() + "\n"))
        // The cursor line is not a line of the table.
        let line = NoteEditTarget.line(atOffset: result.cursorOffset, in: result.text)
        #expect(MarkdownTable.blockIndex(containingLine: line, in: result.text) == nil)
    }

    @Test func blockIndex_forCursorOffset() {
        let text = "Text\n\n| A |\n|---|\n| 1 |\n\nEnde"
        let tableStart = "Text\n\n".count
        let tableEnd = "Text\n\n| A |\n|---|\n| 1 |".count
        func index(at offset: Int) -> Int? { MarkdownTable.blockIndex(containingLine: NoteEditTarget.line(atOffset: offset, in: text), in: text) }
        #expect(index(at: 2) == nil)
        #expect(index(at: tableStart) == 0)
        #expect(index(at: tableEnd) == 0)
        #expect(index(at: tableEnd + 1) == nil)
        #expect(index(at: text.count) == nil)
    }
}
