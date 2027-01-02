import Foundation
import SwiftData
import TagwerkCore

/// What the start sheet, the rows and the reminder show about the running reading plan (#239).
struct ReadingPlanOffer: Equatable {
    var planID: UUID
    var book: BibleBook
    var plan: BibleReadingPlan
    /// The next section to read (the rest of it while it is partly read).
    var next: BibleReadingPlan.Reading
    var status: BibleReadingPlan.Status
    var projectedEnd: PlanDay?

    /// 1-based number of the next section.
    var number: Int { next.index + 1 }
    var sectionCount: Int { plan.sections.count }
}

/// Bible reading plans (#239) on top of the notes store. The plan only follows the passage read: it never touches sessions or
/// notes. Every change is saved and reported to `onBibleStudyChanged`, because the reminder names the next section.
extension NoteStore {
    // MARK: Reading

    /// All plans, the newest first.
    func readingPlans() -> [BibleReadingPlanRecord] {
        _ = revision
        return readingPlansCache.fetch(in: context).sorted { $0.createdAt > $1.createdAt }
    }

    /// The running plan; LP6: at most one runs at a time.
    var activeReadingPlan: BibleReadingPlanRecord? {
        readingPlans().first { $0.isActive }
    }

    /// The plan that was closed last, for the overview while no plan runs.
    var latestClosedReadingPlan: BibleReadingPlanRecord? {
        readingPlans().filter { $0.closedAt != nil }.max { ($0.closedAt ?? .distantPast) < ($1.closedAt ?? .distantPast) }
    }

    /// The most recently ended plan that still has something to read, offered only while no plan runs.
    var resumableReadingPlan: BibleReadingPlanRecord? {
        let plans = readingPlans()
        guard !plans.contains(where: \.isActive) else { return nil }
        return plans.sorted { ($0.closedAt ?? .distantPast) > ($1.closedAt ?? .distantPast) }
            .first { $0.plan?.next != nil }
    }

    /// The next section of the running plan with its status and expected end; `nil` without a running plan, for a plan that
    /// cannot be read and for a plan with nothing left to read.
    func readingPlanOffer(today: PlanDay, calendar: Calendar = .current) -> ReadingPlanOffer? {
        guard let record = activeReadingPlan, let plan = record.plan, let book = BibleBooks.book(key: record.book),
              let next = plan.next else { return nil }
        return ReadingPlanOffer(planID: record.id, book: book, plan: plan, next: next,
                                status: plan.status(today: today, calendar: calendar),
                                projectedEnd: plan.projectedEnd(today: today, calendar: calendar))
    }

    /// Book and next section of the running plan for the reminder text (LP9).
    func reminderPlanPassage() -> (book: BibleBook, passage: BiblePassage)? {
        guard let record = activeReadingPlan, let book = BibleBooks.book(key: record.book), let next = record.plan?.next else { return nil }
        return (book, next.passage)
    }

    // MARK: Writing

    /// Creates a plan from `fromChapter` to the end of `toChapter`. `nil` while another plan runs (LP6) or when the range is
    /// empty or the save fails. The first section is planned for `startDay`.
    @discardableResult
    func createReadingPlan(book: BibleBook, fromChapter: Int, toChapter: Int, unit: BibleReadingUnit, amount: Int,
                           weekdays: Set<Int>, startDay: PlanDay) -> BibleReadingPlanRecord? {
        guard activeReadingPlan == nil else { return nil }
        let sections = BibleReadingPlanBuilder.sections(book: book.number, from: BibleReference(chapter: fromChapter, verse: 1),
                                                        toChapter: toChapter, unit: unit, amount: amount)
        guard !sections.isEmpty else { return nil }
        let record = BibleReadingPlanRecord(book: book.key, unit: unit, amount: amount, startDayKey: startDay.dayKey, createdAt: now())
        record.apply(BibleReadingPlan(book: book.number, sections: sections, weekdays: weekdays, anchorDay: startDay))
        context.insert(record)
        guard saveReadingPlans() else {
            // Cancel only this insertion so a later save cannot persist a second plan.
            context.delete(record)
            readingPlansCache.invalidate()
            return nil
        }
        // A new plan replaces the previous one in the overview. Never revive two running plans.
        dismissReadingPlanUndo?()
        dismissReadingPlanUndo = nil
        return record
    }

    /// Changes the pace: the sections read stay, the rest is cut again when the split or the amount changed, and the schedule
    /// starts again at `today` (no backlog after a change).
    @discardableResult
    func updateReadingPlan(_ record: BibleReadingPlanRecord, unit: BibleReadingUnit, amount: Int,
                           weekdays: Set<Int>, today: PlanDay) -> Bool {
        guard activeReadingPlan === record, var plan = record.plan else { return false }
        let previous = BibleReadingPlanBackup(record)
        if unit != record.unit || amount != record.amount {
            plan.resplit(unit: unit, amount: amount)
            record.unitRaw = unit.rawValue
            record.amount = amount
        }
        plan.weekdays = weekdays
        plan.redistribute(from: today)
        record.apply(plan)
        guard saveReadingPlanChange(record.id) else {
            // Restore the exact section bytes and position without rolling back unrelated edits.
            record.unitRaw = previous.unitRaw
            record.amount = previous.amount
            record.sectionsData = previous.sectionsData
            record.readChapter = previous.readChapter
            record.readVerse = previous.readVerse
            record.weekdayMask = previous.weekdayMask
            record.anchorDayKey = previous.anchorDayKey
            record.anchorSection = previous.anchorSection
            return false
        }
        return true
    }

    /// Marks the sections up to `index` as read (only a running plan). The last section closes the plan.
    func markReadingPlanRead(_ record: BibleReadingPlanRecord, throughSection index: Int) {
        guard record.isActive, var plan = record.plan else { return }
        plan.markRead(throughSection: index)
        record.apply(plan)
        closeIfFinished(record, plan)
        saveReadingPlanChange(record.id)
    }

    /// Opens section `index` and the ones after it again. A closed plan runs again, unless another plan runs.
    func reopenReadingPlan(_ record: BibleReadingPlanRecord, fromSection index: Int) {
        guard var plan = record.plan else { return }
        plan.reopen(fromSection: index)
        record.apply(plan)
        if record.closedAt != nil, activeReadingPlan == nil, !plan.isFinished { record.closedAt = nil }
        saveReadingPlanChange(record.id)
    }

    /// "Ab heute neu verteilen": the backlog is gone, the next section is planned for `today`.
    func redistributeReadingPlan(_ record: BibleReadingPlanRecord, today: PlanDay, undo: UndoCenter? = nil) {
        guard activeReadingPlan === record, var plan = record.plan, plan.next != nil else { return }
        let previousDay = record.anchorDayKey
        let previousSection = record.anchorSection
        plan.redistribute(from: today)
        guard let expected = moveReadingPlanAnchor(record, dayKey: plan.anchorDay.dayKey, section: plan.anchorSection),
              let undo, activeReadingPlan === record, BibleReadingPlanBackup(record) == expected else { return }

        // A restore can recreate an identical plan with the same UUID. Only undo on the original persisted row.
        let modelID = record.persistentModelID
        let id = UUID()
        var notice = UndoCenter.Notice(id: id, title: String(localized: "Leseplan")) { [weak self] in
            guard let self, redistributionUndo?.noticeID == id else { return }
            redistributionUndo = nil
            guard let current = activeReadingPlan, current.persistentModelID == modelID,
                  BibleReadingPlanBackup(current) == expected else { return }
            moveReadingPlanAnchor(current, dayKey: previousDay, section: previousSection)
        }
        notice.caption = "Neu verteilt"
        notice.actionHint = "Stellt die vorherigen Lesetermine wieder her"
        notice.onExpire = { [weak self] in
            if self?.redistributionUndo?.noticeID == id { self?.redistributionUndo = nil }
        }
        redistributionUndo = (record.id, id, { [weak undo] in undo?.dismiss(id) })
        undo.show(notice)
    }

    /// Capture the intended state before notifying observers. A failed save reverts only the two anchor fields.
    @discardableResult
    private func moveReadingPlanAnchor(_ record: BibleReadingPlanRecord, dayKey: String, section: Int) -> BibleReadingPlanBackup? {
        let previousDay = record.anchorDayKey
        let previousSection = record.anchorSection
        guard previousDay != dayKey || previousSection != section else { return nil }
        record.anchorDayKey = dayKey
        record.anchorSection = section
        let expected = BibleReadingPlanBackup(record)
        guard saveReadingPlanChange(record.id) else {
            record.anchorDayKey = previousDay
            record.anchorSection = previousSection
            return nil
        }
        return expected
    }

    func closeReadingPlan(_ record: BibleReadingPlanRecord) {
        guard record.closedAt == nil else { return }
        record.closedAt = now()
        saveReadingPlanChange(record.id)
    }

    /// Reactivates the offered plan and reschedules unread sections from today, keeping the exact reading position.
    func resumeReadingPlan(id: UUID, today: PlanDay) {
        guard let record = resumableReadingPlan, record.id == id, var plan = record.plan else { return }
        let closedAt = record.closedAt
        let anchorDayKey = record.anchorDayKey
        let anchorSection = record.anchorSection
        plan.redistribute(from: today)
        record.anchorDayKey = plan.anchorDay.dayKey
        record.anchorSection = plan.anchorSection
        record.closedAt = nil
        if !saveReadingPlans() {
            record.closedAt = closedAt
            record.anchorDayKey = anchorDayKey
            record.anchorSection = anchorSection
        }
    }

    /// Deletes the plan only; sessions and notes stay (LP12).
    func deleteReadingPlan(_ record: BibleReadingPlanRecord, undo: UndoCenter? = nil) {
        let snapshot = BibleReadingPlanBackup(record)
        context.delete(record)
        guard saveReadingPlanChange(snapshot.id), let undo else { return }
        undo.showDeletion(String(localized: "Leseplan")) { [weak self] in
            guard let self else { return }
            dismissReadingPlanUndo = nil
            guard !readingPlans().contains(where: { $0.id == snapshot.id }),
                  snapshot.closedAt != nil || activeReadingPlan == nil else { return }
            context.insert(snapshot.makeRecord())
            saveReadingPlans()
        }
        if let id = undo.notice?.id {
            dismissReadingPlanUndo = { [weak undo] in undo?.dismiss(id) }
        }
    }

    /// Moves the running plan on after a completed session (LP7): the plan must be of the same book and the session must have
    /// a start and an end as numbers (A5). Writes into the context only; the caller saves.
    func advanceReadingPlan(afterCompleting session: BibleStudySessionRecord) {
        guard let record = activeReadingPlan, record.book == session.book,
              let start = session.resolvedStart, let end = session.resolvedEnd, var plan = record.plan,
              plan.advance(sessionStart: start, sessionEnd: end) else { return }
        dismissRedistributionUndo(for: record.id)
        record.apply(plan)
        closeIfFinished(record, plan)
    }

    @discardableResult
    private func saveReadingPlanChange(_ planID: UUID) -> Bool {
        guard saveReadingPlans() else { return false }
        dismissRedistributionUndo(for: planID)
        return true
    }

    private func dismissRedistributionUndo(for planID: UUID) {
        guard redistributionUndo?.planID == planID else { return }
        redistributionUndo?.dismiss()
        redistributionUndo = nil
    }

    private func closeIfFinished(_ record: BibleReadingPlanRecord, _ plan: BibleReadingPlan) {
        if plan.isFinished, record.closedAt == nil { record.closedAt = now() }
    }

    @discardableResult
    private func saveReadingPlans() -> Bool {
        save(affectsHabits: false, affectsBibleStudy: true)
    }
}
