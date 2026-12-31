import TagwerkCore

/// A shared list retains only failed source lines after submission.
struct ShareShoppingDraft {
    enum SaveMode { case checkpoint, forLater }

    var text: String {
        didSet { entries = ShoppingInputParser.entries(text) }
    }
    private(set) var entries: [(source: String, item: ParsedItem)]
    private(set) var processed = 0
    private(set) var errorText: String?
    private(set) var failedSave: SaveMode?
    private(set) var isClosing = false
    private var inFlight: [(source: String, item: ParsedItem)]?

    init(text: String) {
        self.text = text
        entries = ShoppingInputParser.entries(text)
    }

    var isAdding: Bool { inFlight != nil }
    var isBusy: Bool { isAdding || isClosing }
    var canDismiss: Bool { !isBusy && failedSave == nil }

    mutating func beginDismissal(discarding: Bool = false) -> Bool {
        guard !isBusy, discarding || failedSave == nil else { return false }
        isClosing = true
        return true
    }

    /// Keep the editor's spelling and punctuation, including decimal separators. The parser only checks for usable input.
    mutating func save(_ mode: SaveMode, using write: ([String]) throws -> Void) -> Bool {
        guard !isBusy else { return false }
        let lines = entries.isEmpty ? [] :
            text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        guard !lines.isEmpty else { return false }
        do {
            try write(lines)
            failedSave = nil
            isClosing = mode == .forLater
            return true
        } catch {
            failedSave = mode
            return false
        }
    }

    /// Reserve the exact input before starting the asynchronous write.
    mutating func beginAdding(hasList: Bool) -> [ParsedItem]? {
        guard !isBusy, hasList else { return nil }
        guard !entries.isEmpty else { return nil }
        inFlight = entries
        return entries.map(\.item)
    }

    /// Only a fully imported list can be removed from the inbox.
    mutating func completeAddition(failedIndices: [Int], errorMessage: String?, using write: ([String]) throws -> Void) -> Bool {
        guard let entries = inFlight else { return false }
        inFlight = nil
        let pending = failedIndices.map { entries[$0].source }
        processed += entries.count - pending.count
        if pending.isEmpty {
            isClosing = true
            return true
        }
        text = pending.joined(separator: "\n")
        errorText = errorMessage
        _ = save(.checkpoint, using: write)
        return false
    }
}
