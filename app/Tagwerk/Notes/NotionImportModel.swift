import Foundation
import Observation
import TagwerkCore

/// What an import reads from the unpacked Notion export: the journal "Tagebuch mit Gott" or the Bible Study notes.
enum NotionImportTarget: Hashable, CaseIterable, Identifiable {
    case journal
    case bibleStudy

    var id: Self { self }
}

/// Reads the folder of an unpacked Notion export, shows what an import would do and then stores it. Only a folder is read
/// (there is no ZIP reader); the import does not send the text to ChatGPT.
@MainActor
@Observable
final class NotionImportModel {
    /// What was found, ready to be stored.
    enum Payload: Equatable {
        case journal(NotionJournalPlan)
        case bibleStudy([NotionBibleNote])
    }

    struct Preview: Equatable {
        var payload: Payload
        var counts: NotionImportPreview
        var foundCount: Int
        var firstDay: PlanDay?
        var lastDay: PlanDay?
        /// Journal: pages without a usable date. Bible Study: pages whose title is not a book.
        var leftOutTitles: [String]
        /// The journal days that already have an entry, newest first; empty for Bible Study.
        var conflicts: [Conflict] = []
        var fileIssues = NotionExportReader.FileIssues()

        typealias Conflict = NotionImportConflict

        var isBibleStudy: Bool {
            if case .bibleStudy = payload { return true }
            return false
        }

        /// What the import stores: the new entries plus the ones whose text is appended to an existing entry.
        var importCount: Int { counts.newCount + counts.conflictCount }

        /// "207 Einträge importieren" (Bible Study: "Seiten").
        var importButtonTitle: String {
            let count = importCount
            if isBibleStudy {
                return count == 1 ? String(localized: "1 Seite importieren") : String(localized: "\(count) Seiten importieren")
            }
            return count == 1 ? String(localized: "1 Eintrag importieren") : String(localized: "\(count) Einträge importieren")
        }
    }

    /// The three screens of the import: instructions with the folder choice, preview, result.
    enum Step: Int {
        case instructions = 1
        case preview
        case result
    }

    struct Summary: Equatable {
        var created = 0
        var appended = 0
        var skipped = 0
        var leftOutTitles: [String] = []
        var fileIssues = NotionExportReader.FileIssues()
    }

    enum Phase: Equatable {
        case idle
        case reading
        case preview(Preview)
        case done(Summary)
        case failed(String)
    }

    var target: NotionImportTarget
    private(set) var phase: Phase = .idle

    @ObservationIgnored private let store: NoteStore
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored let fixedTarget: NotionImportTarget?

    /// The target is fixed when the import was opened from a folder; the choice between journal and Bible Study is then not shown.
    init(store: NoteStore, calendar: Calendar, fixedTarget: NotionImportTarget? = nil) {
        self.store = store
        self.calendar = calendar
        self.fixedTarget = fixedTarget
        self.target = fixedTarget ?? .journal
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Show a review or result with invented content without opening a file picker.
    convenience init(store: NoteStore, calendar: Calendar, target: NotionImportTarget, layoutPhase: Phase) {
        self.init(store: store, calendar: calendar, fixedTarget: target)
        phase = layoutPhase
    }
    #endif

    var showsTargetChoice: Bool { fixedTarget == nil }

    /// Reading and failures belong to the first screen: they show the instructions again.
    var step: Step {
        switch phase {
        case .idle, .reading, .failed: .instructions
        case .preview: .preview
        case .done: .result
        }
    }

    /// Reads the chosen folder and builds the preview. `url` comes from the file importer; its security scope is opened here.
    func load(folder url: URL) async {
        phase = .reading
        let calendar = self.calendar
        let target = self.target
        typealias ReadResult = Result<(Payload, NotionExportReader.FileIssues), NotionExportReader.ReadError>
        let outcome = await Task.detached(priority: .userInitiated) { () -> ReadResult in
            do {
                let export = try NotionExportReader.readFiles(in: url)
                let payload: Payload
                switch target {
                case .journal:
                    payload = .journal(NotionExportParser.journalPlan(in: export.files, calendar: calendar))
                case .bibleStudy:
                    let sections = BibleStudyTemplate.importSections(locale: Locale(identifier: "de_DE"))
                    payload = .bibleStudy(NotionExportParser.bibleStudyNotes(in: export.files, sections: sections))
                }
                return .success((payload, export.issues))
            } catch let error as NotionExportReader.ReadError {
                return .failure(error)
            } catch {
                return .failure(.unreadable)
            }
        }.value
        switch outcome {
        case .failure(let error):
            phase = .failed(Self.message(for: error))
        case .success(let (payload, issues)):
            phase = makePreview(payload, issues: issues)
        }
    }

    private func makePreview(_ payload: Payload, issues: NotionExportReader.FileIssues) -> Phase {
        func noMatches(_ message: String) -> Phase {
            guard let warning = issues.warning else { return .failed(message) }
            return .failed(warning + "\n\n" + message)
        }

        let imported = store.importedSourceIDs
        switch payload {
        case .journal(let plan):
            guard plan.foundCount > 0 else {
                return noMatches(String(localized: "Im gewählten Ordner wurden keine Einträge von „Tagebuch mit Gott“ gefunden. Wähle den entpackten Export (den Ordner mit den .md- und .csv-Dateien)."))
            }
            // An entry that only holds the unfilled template is replaced by the import, so its day is no conflict.
            let existingTexts = journalTextsWithContent()
            let counts = NotionImportPlanner.preview(entries: plan.entries, existingDayKeys: Set(existingTexts.keys), importedIDs: imported)
            let conflicts = NotionImportPlanner.conflicts(entries: plan.entries, existingTexts: existingTexts, importedIDs: imported)
            return .preview(Preview(payload: payload, counts: counts, foundCount: plan.foundCount, firstDay: plan.firstDay,
                                    lastDay: plan.lastDay, leftOutTitles: plan.skipped.map(\.title), conflicts: conflicts,
                                    fileIssues: issues))
        case .bibleStudy(let pages):
            guard !pages.isEmpty else {
                return noMatches(String(localized: "Im gewählten Ordner wurden keine Seiten von „Bible Studies“ gefunden. Wähle den entpackten Export (den Ordner mit den .md- und .csv-Dateien)."))
            }
            let existing = Set(store.notes(.all).filter { $0.kind == .bibleStudy }.compactMap(\.bookKey))
            let result = NotionImportPlanner.biblePreview(pages: pages, existingBookKeys: existing, importedIDs: imported)
            return .preview(Preview(payload: payload, counts: result.preview, foundCount: pages.count, firstDay: nil, lastDay: nil,
                                    leftOutTitles: result.unmatched, fileIssues: issues))
        }
    }

    /// The text of every day whose live journal entry holds more than the unfilled template.
    private func journalTextsWithContent() -> [String: String] {
        var texts: [String: String] = [:]
        for note in store.notes(.all) where note.kind == .journal && !JournalTemplate.isOnlyTemplate(note.text) {
            if let key = note.dayKey { texts[key] = note.text }
        }
        return texts
    }

    func runImport() {
        guard case .preview(let preview) = phase else { return }
        switch preview.payload {
        case .journal(let plan):
            let result = store.importJournal(plan.entries)
            phase = .done(Summary(created: result.created, appended: result.appended, skipped: result.skipped,
                                  leftOutTitles: plan.skipped.map(\.title), fileIssues: preview.fileIssues))
        case .bibleStudy(let pages):
            let result = store.importBibleNotes(pages)
            phase = .done(Summary(created: result.created, appended: result.appended, skipped: result.skipped,
                                  leftOutTitles: result.unmatched, fileIssues: preview.fileIssues))
        }
    }

    func reset() { phase = .idle }

    static func message(for error: NotionExportReader.ReadError) -> String {
        switch error {
        case .noReadableFiles(let issues):
            [String(localized: "Keine Markdown- oder CSV-Datei konnte gelesen werden. Prüfe die Dateien und wähle den Ordner erneut."),
             issues.warning].compactMap { $0 }.joined(separator: "\n\n")
        case .unreadable: String(localized: "Der Ordner lässt sich nicht lesen.")
        case .tooManyFiles: String(localized: "Der Ordner enthält zu viele Dateien für einen Import.")
        case .zipSelected: String(localized: "Das ist eine ZIP-Datei. Entpacke den Export zuerst in der Dateien-App und wähle den entpackten Ordner.")
        }
    }
}

/// Reads the `.md` and `.csv` files of an export folder, including its subfolders.
enum NotionExportReader {
    enum ReadError: Error {
        case unreadable, tooManyFiles, zipSelected
        case noReadableFiles(FileIssues)
    }

    static let maximumFiles = 20_000
    static let maximumFileBytes = 2_000_000

    struct FileIssues: Equatable, Sendable {
        var tooLarge = 0
        var unreadable = 0
        var invalidEncoding = 0

        var warning: String? {
            var reasons: [String] = []
            if tooLarge > 0 { reasons.append(String(localized: "Zu groß (über 2 MB): \(tooLarge)")) }
            if unreadable > 0 { reasons.append(String(localized: "Nicht lesbar: \(unreadable)")) }
            if invalidEncoding > 0 { reasons.append(String(localized: "Ungültige UTF-8-Kodierung: \(invalidEncoding)")) }
            guard !reasons.isEmpty else { return nil }
            return ([String(localized: "Übersprungene Markdown- und CSV-Dateien")] + reasons).joined(separator: "\n")
        }
    }

    struct Export: Sendable {
        var files: [NotionExportFile] = []
        var issues = FileIssues()
    }

    nonisolated static func readFiles(in folder: URL, readData: (URL) throws -> Data = { try Data(contentsOf: $0) }) throws -> Export {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        if folder.pathExtension.lowercased() == "zip" { throw ReadError.zipSelected }
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                              options: [.skipsHiddenFiles]) else { throw ReadError.unreadable }
        var export = Export()
        var visited = 0
        for case let url as URL in enumerator {
            visited += 1
            if visited > maximumFiles { throw ReadError.tooManyFiles }
            let ext = url.pathExtension.lowercased()
            guard ext == "md" || ext == "csv" else { continue }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  let regular = values.isRegularFile else {
                export.issues.unreadable += 1
                continue
            }
            guard regular else { continue }
            guard (values.fileSize ?? 0) <= maximumFileBytes else {
                export.issues.tooLarge += 1
                continue
            }
            guard let data = try? readData(url) else {
                export.issues.unreadable += 1
                continue
            }
            // The provider may omit the size or return stale metadata.
            guard data.count <= maximumFileBytes else {
                export.issues.tooLarge += 1
                continue
            }
            guard let text = String(data: data, encoding: .utf8) else {
                export.issues.invalidEncoding += 1
                continue
            }
            export.files.append(NotionExportFile(name: url.lastPathComponent, content: text))
        }
        if export.files.isEmpty, export.issues != FileIssues() {
            throw ReadError.noReadableFiles(export.issues)
        }
        return export
    }
}
