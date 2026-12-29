import TagwerkCore

/// The editable part of a shared list and the untouched lines waiting behind a failed batch.
struct ShareShoppingDraft {
    enum SaveMode { case checkpoint, forLater }

    var text: String
    private(set) var queued: [String] = []
    private(set) var processed = 0
    private(set) var errorText: String?
    private(set) var failedSave: SaveMode?
    private(set) var isClosing = false
    private var inFlight: [(source: String, item: ParsedItem)]?

    init(text: String) {
        self.text = text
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
        let edited = ShoppingInputParser.entries(text).isEmpty ? [] :
            text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let lines = edited + queued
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

    /// Keep "Continue" separate from adding, even if the same action fires twice.
    mutating func revealQueuedLines() {
        guard !isBusy, !queued.isEmpty, ShoppingInputParser.entries(text).isEmpty else { return }
        text = queued.joined(separator: "\n")
        queued = []
        errorText = nil
    }

    /// Reserve the exact input before starting the asynchronous write.
    mutating func beginAdding(hasList: Bool) -> [ParsedItem]? {
        guard !isBusy, hasList else { return nil }
        let entries = ShoppingInputParser.entries(text)
        guard !entries.isEmpty else { return nil }
        inFlight = entries
        return entries.prefix(ShoppingInputParser.maxItems).map(\.item)
    }

    /// Only a fully imported list can be removed from the inbox.
    mutating func completeAddition(failedIndices: [Int], errorMessage: String?, using write: ([String]) throws -> Void) -> Bool {
        guard let entries = inFlight else { return false }
        inFlight = nil
        let batch = entries.prefix(ShoppingInputParser.maxItems)
        let failed = failedIndices.map { batch[$0].source }
        processed += batch.count - failed.count
        let remaining = entries.dropFirst(batch.count).map(\.source) + queued
        queued = failed.isEmpty ? [] : remaining
        let pending = failed.isEmpty ? remaining : failed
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
