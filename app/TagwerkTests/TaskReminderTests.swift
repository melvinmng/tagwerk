import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The reminders of a task in the editor (plan P4, Task 9). All data is invented.
@MainActor
struct TaskReminderTests {
    let container: ModelContainer
    let overrides: ReminderOverrideStore
    let defaults = ReminderDefaults.legacy(leadTimeMinutes: 120)
    let due = DueDate(year: 2026, month: 11, day: 27, hour: 12)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        overrides = ReminderOverrideStore(context: container.mainContext)
    }

    private func task(_ title: String, source: TaskSource, due: DueDate? = nil, recurrence: Recurrence? = nil) -> TaskItem {
        var item = makeTask(title, source: source, due: due ?? self.due)
        item.recurrence = recurrence
        item.editableFields.insert(.due)
        return item
    }

    private func weekly(from due: DueDate) -> Recurrence {
        Recurrence(rule: .weekly(interval: 1, weekdays: []), start: PlanDay(due), end: nil, count: nil)
    }

    private func editor(_ item: TaskItem, store: (any ReminderStore)? = nil) -> (TaskEditorModel, TaskReminderModel, FakeTaskProvider) {
        let provider = FakeTaskProvider(source: item.id.source, tasks: [item])
        let model = TaskEditorModel(item: item, provider: provider)
        let reminders = TaskReminderModel(item: item, overrides: overrides, reminderStore: store, defaults: defaults)
        model.reminders = reminders
        return (model, reminders, provider)
    }

    @Test func newTask_followsTheDefault() {
        let (_, reminders, _) = editor(task("Issue", source: .github))
        #expect(reminders.list.isUsingDefault)
        #expect(reminders.list.displayed == [.before(amount: 2, unit: .hours)])
        #expect(!reminders.hasChanges)
    }

    @Test func editor_showsTheDefaultOfTheTaskSource() {
        var perSource = defaults
        perSource.set([.before(amount: 1, unit: .days)], for: .githubIssue, isAllDay: false)
        perSource.set([.before(amount: 30, unit: .minutes)], for: .appleReminder, isAllDay: false)
        for (source, expected) in [(TaskSource.github, ReminderOffset.before(amount: 1, unit: .days)),
                                   (.reminders, .before(amount: 30, unit: .minutes)), (.local, .before(amount: 2, unit: .hours))] {
            let item = task("Eintrag", source: source)
            let reminders = TaskReminderModel(item: item, overrides: overrides, reminderStore: nil, defaults: perSource)
            #expect(reminders.list.isUsingDefault)
            #expect(reminders.list.displayed == [expected])
        }
    }

    @Test func save_githubTask_storesTagwerkOverride() async {
        let item = task("Issue", source: .github)
        let (model, reminders, provider) = editor(item)
        reminders.list.customize()
        reminders.list.add(.before(amount: 1, unit: .weeks))
        #expect(await model.save())
        // Only the reminders changed, so the task itself is not written.
        #expect(provider.appliedEdits.isEmpty)
        let stored = overrides.overrides(for: ReminderOverride.key(task: item.id))
        #expect(stored.map(\.scope) == [.always])
        #expect(stored.first?.storage == .tagwerk)
        #expect(stored.first?.offsets == [.before(amount: 1, unit: .weeks), .before(amount: 2, unit: .hours)])
    }

    @Test func equalRemoteIDsHaveSeparateDefaultsAndLocalOverridesWithoutRemoteEdits() async {
        let day = DueDate(year: 2026, month: 11, day: 27)
        let jira = task("same:42", source: .jira, due: day)
        let github = task("same:42", source: .github, due: day)
        var perSource = defaults
        perSource.set([.before(amount: 2, unit: .days)], for: .jiraIssue, isAllDay: true)
        perSource.set([.before(amount: 1, unit: .days)], for: .githubIssue, isAllDay: true)
        for issue in [jira, github] {
            let provider = FakeTaskProvider(source: issue.id.source, tasks: [issue])
            let editor = TaskEditorModel(item: issue, provider: provider)
            let reminders = TaskReminderModel(item: issue, overrides: overrides, reminderStore: nil, defaults: perSource)
            let offset = ReminderOffset.before(amount: issue.id.source == .jira ? 2 : 1, unit: .days)
            #expect(reminders.list.displayed == [offset])
            editor.reminders = reminders
            reminders.list.customize()
            reminders.list.add(.before(amount: 1, unit: .weeks))
            #expect(await editor.save())
            #expect(provider.appliedEdits.isEmpty)
        }
        let jiraStored = overrides.overrides(for: ReminderOverride.key(task: jira.id))
        let githubStored = overrides.overrides(for: ReminderOverride.key(task: github.id))
        #expect(jiraStored.first?.storage == .tagwerk && githubStored.first?.storage == .tagwerk)
        #expect(jiraStored.first?.offsets.contains(.before(amount: 2, unit: .days)) == true)
        #expect(githubStored.first?.offsets.contains(.before(amount: 1, unit: .days)) == true)
        #expect(jiraStored.first?.offsets != githubStored.first?.offsets)
    }

    @Test func save_unchangedReminders_writeNothing() async {
        let (model, _, _) = editor(task("Issue", source: .github))
        #expect(await model.save())
        #expect(overrides.overrides().isEmpty)
    }

    @Test func openingAndClosing_writesNothing() async {
        let (model, reminders, provider) = editor(task("Issue", source: .github))
        // Opening the selection page reads the rows, the checkmarks and the short form; none of it changes the list.
        _ = reminders.list.choiceRows
        _ = reminders.list.isSelected(.before(amount: 2, unit: .hours))
        _ = reminders.list.rowSummary(subject: .task)
        #expect(reminders.list.isUsingDefault)
        #expect(!reminders.hasChanges)
        #expect(await model.save())
        #expect(overrides.overrides().isEmpty)
        #expect(provider.appliedEdits.isEmpty)
    }

    @Test func tapOnADefaultRow_startsAnOwnListFromTheDefault() async {
        let item = task("Issue", source: .github)
        let (model, reminders, _) = editor(item)
        reminders.list.toggle(.before(amount: 1, unit: .weeks))
        #expect(!reminders.list.isUsingDefault)
        #expect(reminders.list.offsets == [.before(amount: 1, unit: .weeks), .before(amount: 2, unit: .hours)])
        #expect(await model.save())
        let stored = overrides.overrides(for: ReminderOverride.key(task: item.id))
        #expect(stored.count == 1)
        #expect(stored.first?.offsets == [.before(amount: 1, unit: .weeks), .before(amount: 2, unit: .hours)])
    }

    @Test func useDefault_removesTheOwnList() async throws {
        let item = task("Issue", source: .github)
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(task: item.id), scope: .always, offsets: []))
        let (model, reminders, _) = editor(item)
        #expect(!reminders.list.isUsingDefault)
        reminders.list.useDefault()
        #expect(await model.save())
        #expect(overrides.overrides().isEmpty)
    }

    @Test func save_reminder_writesAlarmsAndMarksEventKit() async {
        let record = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: due, ekPriority: 0, isCompleted: false, listID: "list",
                                    lastModified: Date(timeIntervalSince1970: 1))
        let store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)], records: [record])
        let item = task("Abgabe", source: .reminders)
        let renamed = TaskItem(id: TaskID(source: .reminders, rawValue: "r1"), title: "Abgabe", notes: nil, due: due, priority: nil,
                               estimateMinutes: nil, isCompleted: false, container: item.container, url: nil, version: "1",
                               editableFields: item.editableFields)
        let (model, reminders, _) = editor(renamed, store: store)
        reminders.list.customize()
        reminders.list.add(.before(amount: 1, unit: .days))
        #expect(await model.save())
        #expect(store.records["r1"]?.alarms.contains(.before(amount: 1, unit: .days)) == true)
        let stored = overrides.overrides(for: ReminderOverride.key(task: renamed.id))
        #expect(stored.first?.storage == .eventKit)
        #expect(stored.first?.offsets == [.before(amount: 1, unit: .days), .before(amount: 2, unit: .hours)])
    }

    @Test func useDefault_onReminder_removesOnlyOwnAlarms() async throws {
        let foreign = ReminderOffset.before(amount: 10, unit: .minutes)
        let dueTime = TaskReminderModel.atDueTime
        let own = ReminderOffset.before(amount: 1, unit: .days)
        let record = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: due, ekPriority: 0, isCompleted: false, listID: "list",
                                    lastModified: Date(timeIntervalSince1970: 1), alarms: [foreign, dueTime, own])
        let store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)], records: [record])
        let id = TaskID(source: .reminders, rawValue: "r1")
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(task: id), scope: .always, storage: .eventKit, offsets: [own]))
        var item = task("Abgabe", source: .reminders)
        item = TaskItem(id: id, title: "Abgabe", notes: nil, due: due, priority: nil, estimateMinutes: nil, isCompleted: false,
                        container: item.container, url: nil, version: "1", editableFields: item.editableFields)
        let (model, reminders, _) = editor(item, store: store)
        #expect(reminders.list.offsets == [own])
        reminders.list.useDefault()
        #expect(await model.save())
        #expect(store.records["r1"]?.alarms == [foreign, dueTime])
        #expect(store.dueTimeAlarmRemovals.isEmpty)
        #expect(overrides.overrides().isEmpty)
    }

    @Test func customList_replacesTheOwnAlarmsOnly() async throws {
        let foreign = ReminderOffset.before(amount: 10, unit: .minutes)
        let old = ReminderOffset.before(amount: 1, unit: .days)
        let record = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: due, ekPriority: 0, isCompleted: false, listID: "list",
                                    lastModified: Date(timeIntervalSince1970: 1), alarms: [foreign, old])
        let store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)], records: [record])
        let id = TaskID(source: .reminders, rawValue: "r1")
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(task: id), scope: .always, storage: .eventKit, offsets: [old]))
        let base = task("Abgabe", source: .reminders)
        let item = TaskItem(id: id, title: "Abgabe", notes: nil, due: due, priority: nil, estimateMinutes: nil, isCompleted: false,
                            container: base.container, url: nil, version: "1", editableFields: base.editableFields)
        let (model, reminders, _) = editor(item, store: store)
        reminders.list.remove(at: 0)
        reminders.list.add(.before(amount: 3, unit: .days))
        #expect(await model.save())
        #expect(Set(store.records["r1"]?.alarms ?? []) == [foreign, .before(amount: 3, unit: .days)])
    }

    @Test func recurringLocal_onlyThis_bindsToCurrentDue() async {
        let item = task("Serie", source: .local, recurrence: weekly(from: due))
        let (model, reminders, _) = editor(item)
        #expect(!model.asksReminderReach)
        reminders.list.customize()
        reminders.list.add(.before(amount: 1, unit: .weeks))
        #expect(model.asksReminderReach)
        reminders.reach = .onlyThis
        #expect(await model.save())
        let stored = overrides.overrides(for: ReminderOverride.key(task: item.id))
        #expect(stored.map(\.scope) == [.onlyDue(due)])
    }

    @Test func recurringLocal_allFollowing_isPermanent_andReplacesSingleDates() async throws {
        let item = task("Serie", source: .local, recurrence: weekly(from: due))
        let key = ReminderOverride.key(task: item.id)
        try overrides.save(ReminderOverride(itemKey: key, scope: .onlyDue(DueDate(year: 2026, month: 12, day: 4, hour: 12)), offsets: []))
        let (model, reminders, _) = editor(item)
        reminders.list.customize()
        reminders.list.add(.before(amount: 1, unit: .weeks))
        reminders.reach = .allFollowing
        #expect(await model.save())
        #expect(overrides.overrides(for: key).map(\.scope) == [.always])
    }

    @Test func recurringLocal_useDefaultForThisDue_whileAnEntryWideListApplies_writesTheDefaultDown() async throws {
        let item = task("Serie", source: .local, recurrence: weekly(from: due))
        let key = ReminderOverride.key(task: item.id)
        try overrides.save(ReminderOverride(itemKey: key, scope: .always, offsets: [.before(amount: 3, unit: .days)]))
        let (model, reminders, _) = editor(item)
        #expect(!reminders.list.isUsingDefault)
        reminders.list.useDefault()
        reminders.reach = .onlyThis
        #expect(await model.save())
        let resolved = ReminderOverrideResolution.resolve(itemKey: key, due: due, isAllDay: false, overrides: overrides.overrides(),
                                                          defaults: [.before(amount: 9, unit: .days)])
        #expect(resolved.offsets == [.before(amount: 2, unit: .hours)])
        // Other due dates keep the entry-wide list.
        let later = ReminderOverrideResolution.resolve(itemKey: key, due: DueDate(year: 2026, month: 12, day: 4, hour: 12), isAllDay: false,
                                                       overrides: overrides.overrides(), defaults: [])
        #expect(later.offsets == [.before(amount: 3, unit: .days)])
    }

    @Test func nonRecurringTask_asksNoReachQuestion() {
        let (model, reminders, _) = editor(task("Einmalig", source: .local))
        reminders.list.customize()
        reminders.list.add(.before(amount: 1, unit: .weeks))
        #expect(!model.asksReminderReach)
        #expect(TaskEditorModel.saveQuestion(effortChanged: false, blocksOffSeries: [], remindersReach: false) == nil)
        #expect(TaskEditorModel.saveQuestion(effortChanged: false, blocksOffSeries: [], remindersReach: true) == .remindersReach)
    }

    @Test func noDue_hidesReminders() async {
        var item = task("Ohne", source: .github)
        item.due = nil
        let (model, reminders, _) = editor(item)
        #expect(!reminders.isEditable(due: model.draft.due))
        reminders.list.customize()
        reminders.list.add(.before(amount: 1, unit: .weeks))
        #expect(await model.save())
        #expect(overrides.overrides().isEmpty)
    }

    @Test func dueWithoutTime_usesTheAllDayDefault() {
        let (_, reminders, _) = editor(task("Datum", source: .local, due: DueDate(year: 2026, month: 11, day: 27)))
        #expect(reminders.list.isAllDay)
        #expect(reminders.list.displayed == [.at(daysBefore: 0, hour: 9, minute: 0)])
        reminders.dueChanged(to: due)
        #expect(!reminders.list.isAllDay)
        #expect(reminders.list.displayed == [.before(amount: 2, unit: .hours)])
    }

    /// An Apple reminder open in the editor, written through the real provider as in the app.
    private func appleEditor(offsets: [ReminderOffset]?) throws -> (TaskEditorModel, InMemoryReminderStore) {
        let record = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: due, ekPriority: 0, isCompleted: false, listID: "list",
                                    lastModified: Date(timeIntervalSince1970: 1))
        let store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)], records: [record])
        let base = task("Abgabe", source: .reminders)
        let item = TaskItem(id: TaskID(source: .reminders, rawValue: "r1"), title: "Abgabe", notes: nil, due: due, priority: nil,
                            estimateMinutes: nil, isCompleted: false, container: base.container, url: nil, version: "1",
                            editableFields: base.editableFields)
        try overrides.removeAll(itemKey: ReminderOverride.key(task: item.id))
        if let offsets {
            try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(task: item.id), scope: .always, storage: .eventKit,
                                                offsets: offsets))
        }
        let overrides = self.overrides
        let provider = RemindersTaskProvider(store: store, selectedListIDs: { nil },
                                             alarmAnchors: overrides)
        let model = TaskEditorModel(item: item, provider: provider)
        model.reminders = TaskReminderModel(item: item, overrides: overrides, reminderStore: store, defaults: defaults)
        return (model, store)
    }

    @Test func appleReminder_changedDueTime_reanchorsTheTimeOfDayAlarms() async throws {
        let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
        let (model, store) = try appleEditor(offsets: [evening, .before(amount: 2, unit: .hours)])
        model.draft.due = DueDate(year: 2026, month: 11, day: 27, hour: 9)

        #expect(await model.saveAnyway())

        // Only the time-of-day alarm is rewritten, once, from the due date the reminder had.
        #expect(store.reanchorCalls.count == 1)
        #expect(store.reanchorCalls.first?.offsets == [evening])
        #expect(store.reanchorCalls.first?.oldDue == due)
        #expect(store.reanchorCalls.first?.id == "r1")
    }

    @Test func appleReminder_unchangedDue_orWithoutTimeOfDayAlarms_reanchorsNothing() async throws {
        let (model, store) = try appleEditor(offsets: [.before(amount: 1, unit: .days)])
        model.draft.due = DueDate(year: 2026, month: 11, day: 27, hour: 9)
        #expect(await model.saveAnyway())
        #expect(store.reanchorCalls.isEmpty)  // a distance moves with the due date on its own

        let (untouched, otherStore) = try appleEditor(offsets: nil)
        untouched.draft.due = DueDate(year: 2026, month: 11, day: 27, hour: 9)
        #expect(await untouched.saveAnyway())
        #expect(otherStore.reanchorCalls.isEmpty)  // without a list of Tagwerk's own, nothing of Tagwerk's was written
    }

    @Test func alarmWriteFailure_keepsTheTaskSaved_andShowsTheError() async throws {
        let record = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: due, ekPriority: 0, isCompleted: false, listID: "list",
                                    lastModified: Date(timeIntervalSince1970: 1))
        let store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)], records: [record])
        store.alarmWriteError = "Kein Zugriff"
        let base = task("Abgabe", source: .reminders)
        let item = TaskItem(id: TaskID(source: .reminders, rawValue: "r1"), title: "Abgabe", notes: nil, due: due, priority: nil,
                            estimateMinutes: nil, isCompleted: false, container: base.container, url: nil, version: "1",
                            editableFields: base.editableFields)
        let (model, reminders, provider) = editor(item, store: store)
        model.draft.title = "Abgabe 2"
        reminders.list.customize()
        reminders.list.add(.before(amount: 1, unit: .days))
        #expect(await model.save() == false)
        #expect(provider.appliedEdits.count == 1)
        #expect(model.saved != nil)
        #expect(model.errorMessage?.contains("Kein Zugriff") == true)
        #expect(model.reminderFailureAfterSave)
        #expect(overrides.overrides().isEmpty)
        // A second try writes the reminders only; the task is not written again.
        store.alarmWriteError = nil
        #expect(await model.save())
        #expect(provider.appliedEdits.count == 1)
        #expect(overrides.overrides().count == 1)
        #expect(!model.reminderFailureAfterSave)
    }

    // MARK: Reminders while creating a task (plan g1, ER9b)

    @Test func newTask_untouched_writesNoOverride() throws {
        let reminders = NewTaskReminders(defaults: defaults, source: .local, hasTime: true)
        #expect(reminders.ownList == nil)
        try reminders.save(for: task("Neu", source: .local), overrides: overrides, reminderStore: nil)
        #expect(overrides.overrides().isEmpty)
    }

    @Test func newTask_openingAndClosingThePage_writesNothing() throws {
        let reminders = NewTaskReminders(defaults: defaults, source: .github, hasTime: false)
        _ = reminders.list.choiceRows
        _ = reminders.list.rowSummary(subject: .task)
        try reminders.save(for: task("Neu", source: .github), overrides: overrides, reminderStore: nil)
        #expect(overrides.overrides().isEmpty)
    }

    @Test func newTask_ownList_isStoredForTheCreatedTask() throws {
        let reminders = NewTaskReminders(defaults: defaults, source: .local, hasTime: true)
        reminders.list.toggle(.before(amount: 1, unit: .weeks))
        #expect(reminders.ownList == [.before(amount: 1, unit: .weeks), .before(amount: 2, unit: .hours)])
        let created = task("Neu", source: .local)
        try reminders.save(for: created, overrides: overrides, reminderStore: nil)
        let stored = overrides.overrides(for: ReminderOverride.key(task: created.id))
        #expect(stored.map(\.scope) == [.always])
        #expect(stored.first?.storage == .tagwerk)
        #expect(stored.first?.offsets == [.before(amount: 1, unit: .weeks), .before(amount: 2, unit: .hours)])
    }

    @Test func newTask_ownList_ofARepeatingTask_countsForAllFollowing() throws {
        let reminders = NewTaskReminders(defaults: defaults, source: .local, hasTime: true)
        reminders.list.toggle(.before(amount: 1, unit: .weeks))
        let created = task("Neu", source: .local, recurrence: weekly(from: due))
        try reminders.save(for: created, overrides: overrides, reminderStore: nil)
        #expect(overrides.overrides(for: ReminderOverride.key(task: created.id)).map(\.scope) == [.always])
    }

    @Test func newTask_ownList_ofAnAppleReminder_isWrittenAsAlarms() throws {
        let record = ReminderRecord(id: "r1", title: "Neu", notes: nil, due: due, ekPriority: 0, isCompleted: false, listID: "list",
                                    lastModified: Date(timeIntervalSince1970: 1))
        let store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)], records: [record])
        let created = TaskItem(id: TaskID(source: .reminders, rawValue: "r1"), title: "Neu", notes: nil, due: due, priority: nil,
                               estimateMinutes: nil, isCompleted: false, container: TaskContainer(id: "list", name: "Liste", colorHex: nil),
                               url: nil, version: "1", editableFields: [.due])
        let reminders = NewTaskReminders(defaults: defaults, source: .reminders, hasTime: true)
        reminders.list.toggle(.before(amount: 1, unit: .days))
        try reminders.save(for: created, overrides: overrides, reminderStore: store)
        #expect(store.records["r1"]?.alarms.contains(.before(amount: 1, unit: .days)) == true)
        #expect(overrides.overrides(for: ReminderOverride.key(task: created.id)).first?.storage == .eventKit)
    }

    /// Creates an Apple reminder with a time through the store, which (like the real one) adds an alarm at the due time.
    private func createdAppleReminder(in store: InMemoryReminderStore) throws -> TaskItem {
        let record = try store.create(title: "Neu", notes: nil, due: due, ekPriority: 0, listID: "list", recurrence: nil)
        return TaskItem(id: TaskID(source: .reminders, rawValue: record.id), title: "Neu", notes: nil, due: due, priority: nil,
                        estimateMinutes: nil, isCompleted: false, container: TaskContainer(id: "list", name: "Liste", colorHex: nil),
                        url: nil, version: "1", editableFields: [.due])
    }

    private func appleStore() -> InMemoryReminderStore {
        let store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)])
        store.addsDueTimeAlarmOnCreate = true
        return store
    }

    @Test func newAppleReminder_ownListWithoutDueTime_dropsTheAlarmAtTheDueTime() throws {
        let store = appleStore()
        let created = try createdAppleReminder(in: store)
        #expect(store.records[created.id.rawValue]?.alarms == [.before(amount: 0, unit: .minutes)])
        let reminders = NewTaskReminders(defaults: defaults, source: .reminders, hasTime: true)
        reminders.list.setList([.before(amount: 1, unit: .days)])
        try reminders.save(for: created, overrides: overrides, reminderStore: store)
        #expect(store.records[created.id.rawValue]?.alarms == [.before(amount: 1, unit: .days)])
    }

    @Test func newAppleReminder_emptyOwnList_leavesNoAlarm() throws {
        let store = appleStore()
        let created = try createdAppleReminder(in: store)
        let reminders = NewTaskReminders(defaults: defaults, source: .reminders, hasTime: true)
        reminders.list.setList([])
        #expect(reminders.ownList == [])
        try reminders.save(for: created, overrides: overrides, reminderStore: store)
        #expect(store.records[created.id.rawValue]?.alarms.isEmpty == true)
    }

    @Test func newAppleReminder_ownListWithDueTime_keepsTheAlarm() throws {
        let store = appleStore()
        let created = try createdAppleReminder(in: store)
        let reminders = NewTaskReminders(defaults: defaults, source: .reminders, hasTime: true)
        reminders.list.setList([.before(amount: 0, unit: .minutes), .before(amount: 1, unit: .days)])
        try reminders.save(for: created, overrides: overrides, reminderStore: store)
        #expect(store.dueTimeAlarmRemovals.isEmpty)
        #expect(store.records[created.id.rawValue]?.alarms.contains(.before(amount: 0, unit: .minutes)) == true)
    }

    @Test(arguments: [false, true])
    func appleReminder_firstCustomListWithoutDueTime_preservesManualAlarms(empty: Bool) async throws {
        let store = appleStore()
        let created = try createdAppleReminder(in: store)
        let manualAlarm = ReminderOffset.before(amount: 10, unit: .minutes)
        try store.setAlarms([manualAlarm], forReminder: created.id.rawValue)
        let key = ReminderOverride.key(task: created.id)
        #expect(overrides.overrides(for: key).isEmpty)

        let offsets: [ReminderOffset] = empty ? [] : [.before(amount: 1, unit: .days)]
        let (model, reminders, _) = editor(created, store: store)
        reminders.list.setList(offsets)
        #expect(await model.save())

        #expect(store.dueTimeAlarmRemovals == [created.id.rawValue])
        #expect(Set(store.records[created.id.rawValue]?.alarms ?? []) == Set([manualAlarm] + offsets))
        #expect(overrides.overrides(for: key).first?.offsets == offsets)
    }

    @Test func appleReminder_takingDueTimeOffTheList_removesTheAlarmAtTheDueTime() async throws {
        let store = appleStore()
        let created = try createdAppleReminder(in: store)
        let reminders = NewTaskReminders(defaults: defaults, source: .reminders, hasTime: true)
        reminders.list.setList([.before(amount: 0, unit: .minutes), .before(amount: 1, unit: .days)])
        try reminders.save(for: created, overrides: overrides, reminderStore: store)
        #expect(store.records[created.id.rawValue]?.alarms.contains(.before(amount: 0, unit: .minutes)) == true)

        // Later, in the editor, the entry is taken off the list again.
        let (model, editorReminders, _) = editor(created, store: store)
        editorReminders.list.toggle(.before(amount: 0, unit: .minutes))
        #expect(await model.save())
        #expect(store.records[created.id.rawValue]?.alarms == [.before(amount: 1, unit: .days)])
    }

    @Test func newAppleReminder_defaultList_keepsTheAlarmAtTheDueTime() throws {
        let store = appleStore()
        let created = try createdAppleReminder(in: store)
        let reminders = NewTaskReminders(defaults: defaults, source: .reminders, hasTime: true)
        try reminders.save(for: created, overrides: overrides, reminderStore: store)
        #expect(store.dueTimeAlarmRemovals.isEmpty)
        #expect(store.records[created.id.rawValue]?.alarms == [.before(amount: 0, unit: .minutes)])
    }

    @Test func newTask_sourceChange_resetsToThatDefault() {
        var perSource = defaults
        perSource.set([.before(amount: 1, unit: .days)], for: .githubIssue, isAllDay: false)
        perSource.set([.before(amount: 30, unit: .minutes)], for: .appleReminder, isAllDay: false)
        let reminders = NewTaskReminders(defaults: perSource, source: .github, hasTime: true)
        #expect(reminders.list.displayed == [.before(amount: 1, unit: .days)])
        reminders.list.toggle(.before(amount: 1, unit: .weeks))
        reminders.configure(source: .reminders, hasTime: true)
        #expect(reminders.ownList == nil)
        #expect(reminders.list.displayed == [.before(amount: 30, unit: .minutes)])
    }

    @Test func newTask_timeChange_keepsAnOwnList_withoutHourDistances() {
        let reminders = NewTaskReminders(defaults: defaults, source: .local, hasTime: true)
        reminders.list.setList([.before(amount: 1, unit: .weeks), .before(amount: 1, unit: .hours)])
        reminders.configure(source: .local, hasTime: false)
        #expect(reminders.ownList == [.before(amount: 1, unit: .weeks)])
    }

    // MARK: Due changes outside the editor

    /// The list of tasks as the context menu, the swipe actions and the plan use it, over the real provider and a fake store.
    private func listWithAppleReminder(offsets: [ReminderOffset]?, recurring: Bool = false)
        async throws -> (TaskListModel, InMemoryReminderStore, TaskID) {
        var record = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: due, ekPriority: 0, isCompleted: false, listID: "list",
                                    lastModified: Date(timeIntervalSince1970: 1))
        if recurring { record.recurrence = weekly(from: due) }
        let store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)], records: [record])
        let id = TaskID(source: .reminders, rawValue: "r1")
        try overrides.removeAll(itemKey: ReminderOverride.key(task: id))
        if let offsets {
            try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(task: id), scope: .always, storage: .eventKit, offsets: offsets))
        }
        let overrides = self.overrides
        let provider = RemindersTaskProvider(store: store, selectedListIDs: { nil },
                                             alarmAnchors: overrides)
        let list = TaskListModel(providers: [provider], now: testNow, calendar: testCalendar())
        await list.reload()
        return (list, store, id)
    }

    @Test func rescheduleFromTheListActions_reanchorsTheTimeOfDayAlarms() async throws {
        let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
        let (list, store, id) = try await listWithAppleReminder(offsets: [evening])

        await list.reschedule(id, option: .nextMonday)

        #expect(store.reanchorCalls.count == 1)
        #expect(store.reanchorCalls.first?.offsets == [evening])
        #expect(store.reanchorCalls.first?.oldDue == due)
    }

    @Test func rescheduleFromTheAssistantAndPlan_reanchors_andWithoutOverridesTouchesNothing() async throws {
        let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
        let (list, store, id) = try await listWithAppleReminder(offsets: [evening])
        _ = try await list.rescheduleReturning(id, to: DueDate(year: 2026, month: 12, day: 2))
        #expect(store.reanchorCalls.map(\.oldDue) == [due])

        let (otherList, otherStore, otherID) = try await listWithAppleReminder(offsets: nil)
        _ = try await otherList.rescheduleReturning(otherID, to: DueDate(year: 2026, month: 12, day: 2))
        #expect(otherStore.reanchorCalls.isEmpty)
    }

    @Test func completingARepeatingReminderAndUndoing_reanchorsBothWays() async throws {
        let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
        let (list, store, id) = try await listWithAppleReminder(offsets: [evening], recurring: true)
        let next = DueDate(year: 2026, month: 12, day: 4, hour: 12)
        store.advanceDueOnCompletion = { _ in next }

        await list.complete(id)
        #expect(store.reanchorCalls.map(\.oldDue) == [due])
        #expect(store.records["r1"]?.due == next)

        await list.undoComplete()
        #expect(store.records["r1"]?.due == due)
        #expect(store.reanchorCalls.map(\.oldDue) == [due, next])
        #expect(store.reanchorCalls.allSatisfy { $0.offsets == [evening] })
    }

    @Test func writtenAlarms_areOnlyTheOwnAtOffsetsOfTheEventKitList() throws {
        let id = TaskID(source: .reminders, rawValue: "r1")
        let key = ReminderOverride.key(task: id)
        #expect(overrides.writtenAlarms(forReminder: "r1") == nil)
        let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
        try overrides.save(ReminderOverride(itemKey: key, scope: .always, storage: .eventKit, offsets: [evening, .before(amount: 2, unit: .hours)]))
        #expect(overrides.writtenAlarms(forReminder: "r1") == WrittenAlarms(offsets: [evening], anchor: nil))
        #expect(overrides.writtenAlarms() == ["r1": WrittenAlarms(offsets: [evening], anchor: nil)])
        // A list of Tagwerk's own storage is not an alarm of the Reminders app.
        try overrides.remove(itemKey: key, scope: .always)
        try overrides.save(ReminderOverride(itemKey: key, scope: .always, storage: .tagwerk, offsets: [evening]))
        #expect(overrides.writtenAlarms(forReminder: "r1") == nil)
        #expect(overrides.writtenAlarms().isEmpty)
    }
}
