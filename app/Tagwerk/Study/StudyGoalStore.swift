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
    func save(_ goal: StudyGoal, replacing original: StudyGoalArchive?) throws {
        let previous = original?.goal
        if case .event = goal.exam, previous?.exam != goal.exam { throw Failure.sourceUnavailable }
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
    func validateReview(_ target: StudyReviewTarget, books: BookLibrary? = nil,
                        taskAvailable: (TaskID) -> Bool = { _ in false }) throws {
        guard try load().contains(target.original) else { throw Failure.changed }
        for source in target.unit.sources {
            try requireSource(source, books: books, taskAvailable: taskAvailable)
        }
    }

    /// Resolve access at the point of selection. Carry identities only, never source text.
    func link(_ source: StudySource, to unitID: UUID, in original: StudyGoalArchive,
              books: BookLibrary? = nil, taskAvailable: (TaskID) -> Bool = { _ in false }) throws {
        try requireSource(source, books: books, taskAvailable: taskAvailable)
        var goal = original.goal
        guard let index = goal.units.firstIndex(where: { $0.id == unitID }) else { throw Failure.changed }
        if !goal.units[index].sources.contains(source) { goal.units[index].sources.append(source) }
        try commit(original.editing(goal), replacing: original)
    }

    func linkDeadline(_ event: CalendarEvent, in original: StudyGoalArchive,
                      isAvailableDeadline: (CalendarEvent) -> Bool) throws {
        guard settings.studyGoalsModuleEnabled else { throw Failure.disabled }
        guard !event.isCancelled, isAvailableDeadline(event) else { throw Failure.sourceUnavailable }
        var goal = original.goal
        goal.exam = .event(EventReference(eventKey: event.id, externalID: event.externalID, calendarID: event.calendarID,
                                          title: "", start: event.start))
        try commit(original.editing(goal), replacing: original)
    }

    private func requireSource(_ source: StudySource, books: BookLibrary?, taskAvailable: (TaskID) -> Bool) throws {
        guard settings.studyGoalsModuleEnabled else { throw Failure.disabled }
        switch source {
        case .note(let id):
            guard settings.notesModuleEnabled != false, try allowsNote(id) else { throw Failure.sourceUnavailable }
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
    private func allowsNote(_ id: UUID) throws -> Bool {
        let notes = try context.fetch(FetchDescriptor<NoteRecord>(predicate: #Predicate { $0.id == id }))
        guard notes.count == 1, let note = notes.first, note.deletedAt == nil, !note.isLocked,
              note.kindRaw == NoteKind.free.rawValue else { return false }
        var parent = note.folderID
        var visited = Set<UUID>()
        while let folderID = parent {
            let folders = try context.fetch(FetchDescriptor<NoteFolderRecord>(predicate: #Predicate { $0.id == folderID }))
            guard visited.insert(folderID).inserted, folders.count == 1, let folder = folders.first,
                  folder.roleRaw == nil || folder.role?.isPrivate == false else { return false }
            parent = folder.parentID
        }
        return true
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
