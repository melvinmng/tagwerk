import Foundation
import SwiftData
import TagwerkCore

@Model
final class StudyGoalRecord {
    var id: UUID = UUID()
    var payload: Data = Data()

    init(id: UUID, payload: Data) {
        self.id = id
        self.payload = payload
    }
}

extension StudyGoalBackup: BackupEntity {
    init(_ record: StudyGoalRecord) {
        self.init(id: record.id, payload: record.payload)
    }

    func makeRecord() -> StudyGoalRecord { StudyGoalRecord(id: id, payload: payload) }

    @MainActor
    static func collect(in context: ModelContext) throws -> [Self] {
        let values = try context.fetch(FetchDescriptor<StudyGoalRecord>()).map(Self.init)
        try validate(values)
        return values.sorted { $0.id < $1.id }
    }

    /// The caller owns the save and rollback. Keep the identity of unchanged rows.
    @MainActor
    static func replace(_ values: [Self], in context: ModelContext) throws {
        try validate(values)
        var incoming = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) })
        let records = try context.fetch(FetchDescriptor<StudyGoalRecord>())
        for record in records {
            guard let value = incoming.removeValue(forKey: record.id) else {
                context.delete(record)
                continue
            }
            if value.payload != record.payload { record.payload = value.payload }
        }
        for value in incoming.values { context.insert(value.makeRecord()) }
    }
}

@MainActor
struct StudyGoalStore {
    enum Failure: Error, Equatable { case disabled, changed, sourceUnavailable }

    let context: ModelContext
    let settings: AppSettings

    func load() throws -> [StudyGoalArchive] {
        guard settings.studyGoalsModuleEnabled else { throw Failure.disabled }
        return try StudyGoalBackup.validate(context.fetch(FetchDescriptor<StudyGoalRecord>()).map(StudyGoalBackup.init))
    }

    func preview(today: PlanDay, capacities: [DeadlineCapacity], calendar: Calendar,
                 resolveEvent: (EventReference) -> EventReferenceMatch = { _ in .unknown }) throws -> StudyPlan {
        try StudyPlan(goals: load().map(\.goal), today: today, capacities: capacities,
                      calendar: calendar, resolveEvent: resolveEvent)
    }

    /// The editor must not introduce unverified references, even through a pasted or stale draft.
    func save(_ draft: StudyGoal, replacing original: StudyGoalArchive?, deadline: CalendarEvent? = nil,
              isAvailableDeadline: (CalendarEvent) -> Bool = { _ in false }) throws {
        guard settings.studyGoalsModuleEnabled else { throw Failure.disabled }
        let previous = original?.goal
        var goal = draft
        if let deadline {
            guard !deadline.isCancelled, isAvailableDeadline(deadline) else { throw Failure.sourceUnavailable }
            goal.exam = .event(EventReference(eventKey: deadline.id, externalID: deadline.externalID,
                                              calendarID: deadline.calendarID, title: "", start: deadline.start))
        } else if case .event = goal.exam, previous?.exam != goal.exam {
            throw Failure.sourceUnavailable
        }
        let sources = Dictionary(uniqueKeysWithValues: (previous?.units ?? []).map { ($0.id, $0.sources) })
        for unit in goal.units where unit.sources != (sources[unit.id] ?? []) {
            throw Failure.sourceUnavailable
        }
        let next = try original?.editing(goal) ?? StudyGoalArchive(goal: goal)
        try commit(next, replacing: original)
    }

    func delete(_ original: StudyGoalArchive) throws {
        try commit(nil, replacing: original)
    }

    /// Use the same answer ID for retries. A stale focus screen cannot credit a changed unit.
    @discardableResult
    func record(_ answer: StudyGoalArchive.Answer, in original: StudyGoalArchive) throws -> PlanDay {
        var next = original
        try next.record(answer)
        guard let due = next.goal.units.first(where: { $0.id == answer.unitID })?.schedule?.dueDay else {
            throw Failure.changed
        }
        try commit(next, replacing: original, retry: answer)
        return due
    }

    /// Check the exact snapshot and today's source permissions before a study start or answer.
    func validateReview(_ target: StudyReviewTarget, books: BookLibrary? = nil, planning: PlanningModel? = nil,
                        taskAvailable: (TaskID) -> Bool = { _ in false }) throws {
        guard try load().contains(target.original) else { throw Failure.changed }
        if let booking = target.booking {
            guard let planning else { throw Failure.sourceUnavailable }
            try booking.validate(in: planning, requiresPending: !target.isSessionReview)
        }
        for source in target.unit.sources {
            try requireSource(source, books: books, taskAvailable: taskAvailable)
        }
    }

    /// One save per selection, including the source identity and any explicitly accepted questions.
    /// Titles of notes and tasks are resolved live and never copied to the study archive.
    func add(_ source: StudySource, in original: StudyGoalArchive, books: BookLibrary? = nil,
             taskAvailable: (TaskID) -> Bool = { _ in false }, questions: [String]? = nil) throws {
        try requireSource(source, books: books, taskAvailable: taskAvailable)
        var goal = original.goal
        let title: String
        let prompt = try acceptedPrompt(questions, for: source)
        switch source {
        case .book(let id, let chapterID):
            guard let chapterID, let chapter = books?.book(id)?.chapters.first(where: { $0.id == chapterID }),
                  !StudyPrivacy.sensitive(chapter.title) else { throw Failure.sourceUnavailable }
            title = chapter.title
        case .note:
            title = String(localized: "Notiz")
        case .task:
            title = String(localized: "Übungsaufgabe")
        }
        let unit = StudyUnit(title: title, prompt: prompt, sources: [source], initialMinutes: 30, reviewMinutes: 5)
        goal.units.append(unit)
        try commit(original.editing(goal), replacing: original)
    }

    private func acceptedPrompt(_ questions: [String]?, for source: StudySource) throws -> String? {
        guard let questions else { return nil }
        guard case .book(_, .some) = source, settings.appleModelFallbackEnabled else { throw Failure.sourceUnavailable }
        return try StudyQuestionRequest.validate(questions.joined(separator: "\n")).joined(separator: "\n")
    }

    func link(_ source: StudySource, to unitID: UUID, in original: StudyGoalArchive,
              books: BookLibrary? = nil, taskAvailable: (TaskID) -> Bool = { _ in false },
              questions: [String]? = nil) throws {
        try requireSource(source, books: books, taskAvailable: taskAvailable)
        var goal = original.goal
        guard let index = goal.units.firstIndex(where: { $0.id == unitID }) else { throw Failure.changed }
        if !goal.units[index].sources.contains(source) { goal.units[index].sources.append(source) }
        if let prompt = try acceptedPrompt(questions, for: source) { goal.units[index].prompt = prompt }
        try commit(original.editing(goal), replacing: original)
    }

    func unlink(_ source: StudySource, from unitID: UUID, in original: StudyGoalArchive) throws {
        var goal = original.goal
        guard let index = goal.units.firstIndex(where: { $0.id == unitID }) else { throw Failure.changed }
        goal.units[index].sources.removeAll { $0 == source }
        try commit(original.editing(goal), replacing: original)
    }

    func linkDeadline(_ event: CalendarEvent, in original: StudyGoalArchive,
                      isAvailableDeadline: (CalendarEvent) -> Bool) throws {
        try save(original.goal, replacing: original, deadline: event, isAvailableDeadline: isAvailableDeadline)
    }

    private func requireSource(_ source: StudySource, books: BookLibrary?, taskAvailable: (TaskID) -> Bool) throws {
        guard settings.studyGoalsModuleEnabled else { throw Failure.disabled }
        switch source {
        case .note(let id):
            guard try noteTitle(id) != nil else { throw Failure.sourceUnavailable }
        case .book(let id, let chapterID):
            guard settings.booksModuleEnabled, let books, let book = books.book(id), book.valid, books.stored(id),
                  chapterID == nil || book.chapters.filter({ $0.id == chapterID }).count == 1,
                  BookPDF.allowsStudyLink(books.file(id)) else { throw Failure.sourceUnavailable }
        case .task(let id):
            guard (!id.source.isRemote || settings.remoteModuleEnabled != false), taskAvailable(id) else {
                throw Failure.sourceUnavailable
            }
        }
    }

    /// Fail closed on ambiguous, missing or cyclic ancestry. Temporary unlocks never grant export rights.
    func noteTitle(_ id: UUID) throws -> String? {
        guard settings.studyGoalsModuleEnabled, settings.notesModuleEnabled != false else { return nil }
        let notes = try context.fetch(FetchDescriptor<NoteRecord>(predicate: #Predicate { $0.id == id }))
        guard notes.count == 1, let note = notes.first else { return nil }
        return try visibleTitle(note) { folderID in
            try context.fetch(FetchDescriptor<NoteFolderRecord>(predicate: #Predicate { $0.id == folderID }))
        }
    }

    func visibleTitle(_ note: NoteRecord, folders: (UUID) throws -> [NoteFolderRecord]) rethrows -> String? {
        guard note.deletedAt == nil, !note.isLocked,
              note.kindRaw == NoteKind.free.rawValue else { return nil }
        var parent = note.folderID
        var visited = Set<UUID>()
        while let folderID = parent {
            let folders = try folders(folderID)
            guard visited.insert(folderID).inserted, folders.count == 1, let folder = folders.first,
                  folder.roleRaw == nil || folder.role?.isPrivate == false,
                  folder.role != .recipes || settings.shoppingModuleEnabled != false else { return nil }
            parent = folder.parentID
        }
        let title = NoteText.title(note.text)
        guard !title.isEmpty, !ChatRegistry.containsCredential(note.text), !ChatRegistry.containsCredential(title) else { return nil }
        return title
    }

    private func commit(_ next: StudyGoalArchive?, replacing original: StudyGoalArchive?,
                        retry: StudyGoalArchive.Answer? = nil) throws {
        guard settings.studyGoalsModuleEnabled else { throw Failure.disabled }
        guard let id = next?.id ?? original?.id else { throw Failure.changed }
        let records = try context.fetch(FetchDescriptor<StudyGoalRecord>())
        let values = try StudyGoalBackup.validate(records.map(StudyGoalBackup.init))
        let current = values.first { $0.id == id }
        if let retry, current?.answers.contains(retry) == true { return }
        guard current == original else { throw Failure.changed }
        if current == next { return }
        if let next { try StudyGoalArchive.validateIdentities(values.filter { $0.id != id } + [next]) }
        let value = try next.map(StudyGoalBackup.init)
        // Keep unrelated pending edits out of this operation's rollback.
        if context.hasChanges { try context.save() }
        if let record = records.first(where: { $0.id == id }) {
            if let value { record.payload = value.payload }
            else { context.delete(record) }
        } else if let value {
            context.insert(value.makeRecord())
        }
        do { try context.save() }
        catch {
            context.rollback()
            throw error
        }
    }
}
