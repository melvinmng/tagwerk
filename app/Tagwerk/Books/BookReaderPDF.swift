import Combine
import PDFKit
import SwiftUI

enum BookSelectionAction: CaseIterable {
    case quote, task, summary

    func title(notesEnabled: Bool) -> String {
        switch self {
        case .quote where !notesEnabled: String(localized: "Zum Zitieren „Notizen“ aktivieren")
        case .quote: String(localized: "In Buchnotiz zitieren")
        case .task: String(localized: "Als Aufgabe anlegen")
        case .summary: String(localized: "Auswahl zusammenfassen")
        }
    }

    var symbol: String {
        switch self {
        case .quote: "text.quote"
        case .task: "plus.circle"
        case .summary: "text.alignleft"
        }
    }
}

/// Keep PDFKit's native text selection and zoom. Install the initial destination once, after
/// layout, so the first-page notification from assigning the document cannot erase a bookmark.
final class BookReaderPDF: PDFView {
    let actions = PassthroughSubject<(BookSelectionAction, BookPassage), Never>()
    let displayedPage = CurrentValueSubject<Int?, Never>(nil)
    var notesEnabled = false
    private var openingPage: PDFPage?
    private var requestedOpeningPage = false

    func open(_ url: URL, page: Int, count: Int) throws {
        let pdf = try BookPDF.document(url)
        guard pdf.pageCount == count, page > 0, page <= count, let target = pdf.page(at: page - 1) else {
            throw BookPDF.Failure.damaged
        }
        openingPage = target
        requestedOpeningPage = false
        displayMode = .singlePage
        autoScales = true
        document = pdf
        NotificationCenter.default.addObserver(self, selector: #selector(readerPageChanged(_:)),
                                               name: .PDFViewPageChanged, object: self)
        for direction: UISwipeGestureRecognizer.Direction in [.left, .right] {
            let gesture = UISwipeGestureRecognizer(target: self, action: #selector(swipe(_:)))
            gesture.direction = direction
            addGestureRecognizer(gesture)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let target = openingPage, !bounds.isEmpty else { return }
        if !requestedOpeningPage {
            requestedOpeningPage = true
            go(to: target)
        }
        // PDFKit may already be on the target and emit no change notification.
        reportPage()
    }

    @objc private func readerPageChanged(_ notification: Notification) {
        reportPage()
    }

    private func reportPage() {
        if let target = openingPage {
            guard requestedOpeningPage, currentPage === target else { return }
            openingPage = nil
        }
        if let pageNumber, displayedPage.value != pageNumber { displayedPage.send(pageNumber) }
    }

    @objc private func swipe(_ gesture: UISwipeGestureRecognizer) {
        guard scaleFactor <= scaleFactorForSizeToFit + 0.01, currentSelection == nil else { return }
        if gesture.direction == .left { goToNextPage(nil) } else { goToPreviousPage(nil) }
    }

    var pageNumber: Int? {
        guard openingPage == nil, let document, let currentPage else { return nil }
        let index = document.index(for: currentPage)
        return (0..<document.pageCount).contains(index) ? index + 1 : nil
    }

    var passage: BookPassage? {
        guard let document, document.allowsCopying, !document.isLocked,
              let selection = currentSelection, let first = selection.pages.first,
              let last = selection.pages.last else { return nil }
        let start = document.index(for: first)
        let end = document.index(for: last)
        guard start >= 0, start <= end, end < document.pageCount, let text = selection.string else { return nil }
        return BookPassage(text: text, pages: (start + 1)...(end + 1))
    }

    /// An accessible alternative to dragging the selection handles, confined to this page.
    func selectPageText() -> Bool {
        guard let page = currentPage, page.numberOfCharacters > 0,
              let selection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else { return false }
        setCurrentSelection(selection, animate: false)
        return passage != nil
    }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .context, let passage else { return }
        let items = BookSelectionAction.allCases.map { action in
            UIAction(title: action.title(notesEnabled: notesEnabled), image: UIImage(systemName: action.symbol),
                     attributes: action == .quote && !notesEnabled ? .disabled : []) { [weak self] _ in
                self?.actions.send((action, passage))
            }
        }
        builder.insertChild(UIMenu(options: .displayInline, children: items), atStartOfMenu: .root)
    }
}

struct BookReaderCanvas: UIViewRepresentable {
    let pdf: BookReaderPDF
    let notesEnabled: Bool

    func makeUIView(context: Context) -> BookReaderPDF { pdf }
    func updateUIView(_ uiView: BookReaderPDF, context: Context) {
        uiView.notesEnabled = notesEnabled
    }
}
