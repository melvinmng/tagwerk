import Foundation
import SwiftData
import TagwerkCore

extension ProjectProgressStore {
    /// Unlike the detail page, a draft cannot use a partial response or stale fallback.
    func draftLoad(for reference: ProjectProgressReference) -> ProjectFactsLoad? {
        guard case .loaded(let load) = state(of: reference), !load.isTruncated, !load.facts.isEmpty else { return nil }
        return load
    }

    /// Synchronous by design. Only loaded facts and local time records are eligible.
    func statusDraft(for reference: ProjectProgressReference, load: ProjectFactsLoad, waitingKeys: Set<String>,
                     range: ProjectRange, now: Date, calendar: Calendar, includeTime: Bool) -> ProjectStatusDraft {
        let waiting = Set(load.facts.compactMap { fact -> String? in
            guard let key = ProjectFactsMapping.recordKey(of: reference.kind, fact),
                  waitingKeys.contains(key) else { return nil }
            return fact.id
        })
        var seconds: TimeInterval?
        if includeTime {
            let keys = ProjectFactsMapping.timeKeys(of: reference.kind, facts: load.facts)
            let inputs = timeInputs(taskKeys: keys, range: range)
            let summary = ProjectTime.summary(inputs: inputs, taskKeys: keys, range: range, calendar: calendar)
            if summary.hasInvested { seconds = summary.investedSeconds }
        }
        return ProjectStatusDraft(facts: load.facts, waitingIDs: waiting, range: range, fetchedAt: load.fetchedAt,
                                   now: now, calendar: calendar, investedSeconds: seconds)
    }
}

extension NoteStore {
    /// Only a new free note in the default folder. Never read or overwrite an existing note.
    func saveStatusDraft(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let record = NoteRecord(text: text, now: now())
        context.insert(record)
        guard save(affectsHabits: false) else {
            context.delete(record)
            return false
        }
        return true
    }
}
