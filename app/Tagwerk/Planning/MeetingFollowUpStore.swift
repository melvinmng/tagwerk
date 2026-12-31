import CryptoKit
import Foundation
import RemindersKit
import SwiftData
import TagwerkCore

/// Device-only association. Never include these receipts in sync or export. Pending local
/// input is consumed in the same commit that inserts the note, tasks, marks and contact.
@Model
final class MeetingFollowUpRecord {
    @Attribute(.unique) var occurrence: String
    var runID: UUID
    var hasBatch: Bool
    var pending: Data?
    var completedAt: Date?
    var noteID: UUID?
    var localLinks: Data?

    init(occurrence: String, runID: UUID, hasBatch: Bool) {
        self.occurrence = occurrence
        self.runID = runID
        self.hasBatch = hasBatch
    }
}

@MainActor
struct MeetingFollowUpStore {
    struct Receipt {
        let runID: UUID
        let hasBatch: Bool
        let completedAt: Date?
        let noteID: UUID?
        let pending: MeetingFollowUpPlan.LocalDetails?
        let links: [UUID: TaskID]
    }

    let environment: AppEnvironment
    let model: PlanningModel
    let calendarID: String
    let eventID: String
    let start: Date
    let occurrence: String
    private let legacyOccurrence: String

    init(environment: AppEnvironment, model: PlanningModel, event: CalendarEvent) {
        self.environment = environment
        self.model = model
        calendarID = event.calendarID
        eventID = event.id
        start = event.start
        occurrence = Self.digest(MeetingFollowUpIdentity.key(event))
        legacyOccurrence = Self.digest(MeetingFollowUpIdentity.originalKey(event))
    }

    private static func digest(_ key: String) -> String {
        Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }

    var available: Bool {
        guard model.calendarStore.calendarAccessState == .fullAccess,
              let live = model.calendarStore.event(id: eventID), SearchEventID.base(live.id) == SearchEventID.base(eventID),
              live.calendarID == calendarID, live.start == start,
              Self.digest(MeetingFollowUpIdentity.key(live)) == occurrence else { return false }
        return MeetingPreparation(environment: environment, model: model).canPrepare(live)
    }

    var day: PlanDay { PlanDay(date: start, calendar: model.calendar) }

    var contacts: MeetingFollowUpContacts {
        guard environment.modules.isEnabled(.friends), day <= model.today else { return MeetingFollowUpContacts([]) }
        return contactChoices(environment.friendsStore.friends())
    }

    private func contactChoices(_ people: [FriendRecord]) -> MeetingFollowUpContacts {
        MeetingFollowUpContacts(people.map {
            .init(id: $0.id, name: $0.displayName, circle: FriendText.circleName($0.circle), paused: $0.isPaused)
        })
    }

    /// Display a local account label when available. Only the opaque ID goes in the journal.
    func reminderAccount(_ id: String) -> String {
        guard let gateway = environment.reminderStore as? EventKitGateway,
              let name = gateway.calendarAccounts().first(where: { $0.id == id })?.title,
              !name.isEmpty, !MeetingFollowUpPlan.hasAddress(name) else { return id }
        return name + " · " + id
    }

    private func context() -> ModelContext {
        let context = ModelContext(environment.modelContainer)
        context.autosaveEnabled = false
        return context
    }

    private func row(in context: ModelContext) throws -> MeetingFollowUpRecord? {
        let key = occurrence
        let legacy = legacyOccurrence
        let rows = try context.fetch(FetchDescriptor<MeetingFollowUpRecord>(predicate: #Predicate {
            $0.occurrence == key || $0.occurrence == legacy
        }))
        guard rows.count <= 1 else { throw TaskBatchError.mismatchedRecord }
        return rows.first
    }

    func receipt() throws -> Receipt? {
        guard available else { throw TaskBatchError.invalidSelection }
        let reader = context()
        guard let row = try row(in: reader) else { return nil }
        let decoder = JSONDecoder()
        let pending = try row.pending.map { try decoder.decode(MeetingFollowUpPlan.LocalDetails.self, from: $0) }
        let links = try row.localLinks.map { try decoder.decode([UUID: TaskID].self, from: $0) }
        guard (row.completedAt == nil) == (pending != nil), (row.completedAt != nil) == (links != nil),
              row.hasBatch || row.completedAt != nil else { throw TaskBatchError.mismatchedRecord }
        // Upgrade only an exact old event ID while it is still resolvable.
        if row.occurrence != occurrence {
            row.occurrence = occurrence
            try reader.save()
        }
        return Receipt(runID: row.runID, hasBatch: row.hasBatch, completedAt: row.completedAt, noteID: row.noteID,
                       pending: pending, links: links ?? [:])
    }

    /// Synchronous claim before the first suspension. A journal containing only pending
    /// steps grants no write permission. Never replace a previous receipt on a second tap.
    func confirm(_ plan: MeetingFollowUpPlan, journal: any TaskBatchJournal) throws -> TaskBatchRecord? {
        let context = context()
        guard available, try row(in: context) == nil else { throw TaskBatchError.mismatchedRecord }
        let record = try plan.prepared(calendar: model.calendar)
        let row = MeetingFollowUpRecord(occurrence: occurrence, runID: plan.id, hasBatch: record != nil)
        context.insert(row)
        let hasLocalTasks = plan.steps.contains { $0.target == .local }
        try checkModules(plan.local)
        if hasLocalTasks {
            row.pending = try JSONEncoder().encode(plan.local)
        } else {
            try complete(row, details: plan.local, steps: [], ids: [:], in: context)
        }
        if let record {
            // A previous attempt can have saved only the empty intent before a failed
            // database save. Reuse it only if the entire confirmed selection is unchanged.
            if let stored = try journal.load(record.batch.id) {
                guard stored == record else { throw TaskBatchError.mismatchedRecord }
            } else {
                try journal.replace(record, expecting: nil)
            }
        }
        try context.save()
        if !hasLocalTasks {
            TaskBatchAppWriter.publishCommit(in: context.container)
            publish(plan.local)
        }
        return record
    }

    /// Called only from the batch writer, immediately before its SwiftData save.
    func stage(_ record: TaskBatchRecord, details: MeetingFollowUpPlan.LocalDetails) -> TaskBatchAppWriter.StageLocal {
        { context, ids in
            guard available, let row = try row(in: context), row.runID == record.batch.id,
                  row.completedAt == nil, let pending = row.pending,
                  try JSONDecoder().decode(MeetingFollowUpPlan.LocalDetails.self, from: pending) == details
            else { throw TaskBatchError.mismatchedRecord }
            try checkModules(details)
            try complete(row, details: details, steps: record.batch.steps.filter { $0.target == .local },
                         ids: ids, in: context)
        }
    }

    private func checkModules(_ details: MeetingFollowUpPlan.LocalDetails) throws {
        guard details.decisions.isEmpty || environment.modules.isEnabled(.notes),
              details.friendID == nil || (environment.modules.isEnabled(.friends) && day <= model.today)
        else { throw TaskBatchError.invalidSelection }
    }

    private func complete(_ row: MeetingFollowUpRecord, details: MeetingFollowUpPlan.LocalDetails,
                          steps: [ConfirmedTaskBatch.Step], ids: [UUID: TaskID], in context: ModelContext) throws {
        guard Set(steps.map(\.id)) == Set(ids.keys), Set(details.waiting.keys).isSubset(of: Set(ids.keys)),
              ids.values.allSatisfy({ $0.source == .local }) else { throw TaskBatchError.mismatchedRecord }
        let now = model.now()
        let decisions = details.decisions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !decisions.isEmpty {
            let heading = String(localized: "Entscheidungen") + " · " + start.formatted(date: .abbreviated, time: .shortened)
            let note = NoteRecord(text: heading + "\n\n" + decisions, now: now)
            context.insert(note)
            row.noteID = note.id
        }
        for step in steps {
            guard let wait = details.waiting[step.id], let taskID = ids[step.id] else { continue }
            let mark = WaitingMark(taskKey: taskID.key, createdAt: now)
            mark.title = step.title
            mark.containerName = LocalTaskProvider.container.name
            mark.personName = wait.person.trimmingCharacters(in: .whitespacesAndNewlines)
            mark.note = step.notes ?? ""
            mark.followUp = wait.day
            context.insert(mark)
        }
        if let id = details.friendID {
            let friends = try context.fetch(FetchDescriptor<FriendRecord>())
            guard contactChoices(friends).label(for: id) != nil, let friend = friends.first(where: { $0.id == id })
            else { throw TaskBatchError.invalidSelection }
            let key = NoteDayKey.string(day)
            let history = try context.fetch(FetchDescriptor<FriendContactRecord>(predicate: #Predicate { $0.friendID == id }))
            if !history.contains(where: { ($0.dayKey == key && $0.kind == .met) || $0.eventKey == eventID }) {
                context.insert(FriendContactRecord(friendID: id, dayKey: key, kind: .met, note: "",
                                                   source: .calendar, eventKey: nil, createdAt: now))
                friend.snoozedUntilKey = nil
            }
        }
        row.localLinks = try JSONEncoder().encode(ids)
        row.pending = nil
        row.completedAt = now
    }

    func publish(_ details: MeetingFollowUpPlan.LocalDetails) {
        if !details.decisions.isEmpty { environment.notes.noteExternalInsert() }
        if !details.waiting.isEmpty { environment.waitingStore.noteExternalChange() }
        if details.friendID != nil { environment.friendsStore.noteExternalChange() }
    }
}
