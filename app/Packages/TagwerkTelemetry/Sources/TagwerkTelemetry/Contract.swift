import Foundation

public enum TelemetryChannel: String, Codable, CaseIterable, Sendable {
    case usage, diagnostics

    var schema: Int { self == .usage ? 2 : 1 }
}

/// The only input accepted from features. There is deliberately no context dictionary or error parameter.
public enum TelemetryOutcome: CaseIterable, Sendable {
    case dayGenerated, dayEmpty, dayCancelled
    case assistedGenerated, assistedEmpty, assistedCancelled, assistedUnavailable, assistedInvalid
    case proposalAccepted, proposalPartiallyApplied, proposalDiscarded, proposalFailed
    case taskSaved, taskCancelled, taskFailed, taskReminderFailed
    case calendarSaved, calendarSystemSaved, calendarCancelled, calendarFailed
    case syncCompleted, syncCancelled, syncOffline, syncDenied, syncFailed

    case labelsOpen, labelsAssign, labelsRemove, labelsCreate, labelsEdit, labelsDelete, tasksFilter, focusSettings
    case tabsPlan, tabsTasks, tabsPlugins, tabsSettings
    case viewDay, viewWeek, viewMonth, viewDate
    case planningAssign, planningWorkday, planningBlock, planningTravel, planningProbe, planningAssisted
    case tasksEdit, tasksComplete, tasksPostpone, tasksDelete, tasksBulk, tasksWait
    case searchOpen, searchTask, searchEvent, searchOnline, searchSettings
    case sourcesCalendars, sourcesReminders, sourcesGithub, sourcesJira
    case projectsOverview, projectsDetail, projectsBoard, projectsMove
    case inboxGithub, inboxPersonal, inboxJira
    case focusStart, focusPause, focusResume, focusFinish
    case alarmSave, alarmToggle, alarmDelete
    case shoppingOpen, shoppingAdd, shoppingCheck, shoppingSort, shoppingTranslate
    case settingsModules, settingsLanguage, settingsSchedule, settingsReminders, settingsQuiet, settingsPlanner, settingsShortcuts, settingsBackup
    case backupExport, backupRestore
    case setupFinish
    case eventsRemind, eventsDeadline, eventsTime, eventsDelete, eventsCreate, eventsImport, remoteAssign, remotePersonal, remoteJira, remoteCreate, assistantOpen, remindersEdit

    var usage: Signal? {
        switch self {
        case .labelsOpen: .labelsOpen
        case .labelsAssign: .labelsAssign
        case .labelsRemove: .labelsRemove
        case .labelsCreate: .labelsCreate
        case .labelsEdit: .labelsEdit
        case .labelsDelete: .labelsDelete
        case .tasksFilter: .tasksFilter
        case .focusSettings: .focusSettings
        case .tabsPlan: .tabsPlan
        case .tabsTasks: .tabsTasks
        case .tabsPlugins: .tabsPlugins
        case .tabsSettings: .tabsSettings
        case .viewDay: .viewDay
        case .viewWeek: .viewWeek
        case .viewMonth: .viewMonth
        case .viewDate: .viewDate
        case .planningAssign: .planningAssign
        case .planningWorkday: .planningWorkday
        case .planningBlock: .planningBlock
        case .planningTravel: .planningTravel
        case .planningProbe: .planningProbe
        case .planningAssisted: .planningAssisted
        case .tasksEdit: .tasksEdit
        case .tasksComplete: .tasksComplete
        case .tasksPostpone: .tasksPostpone
        case .tasksDelete: .tasksDelete
        case .tasksBulk: .tasksBulk
        case .tasksWait: .tasksWait
        case .searchOpen: .searchOpen
        case .searchTask: .searchTask
        case .searchEvent: .searchEvent
        case .searchOnline: .searchOnline
        case .searchSettings: .searchSettings
        case .sourcesCalendars: .sourcesCalendars
        case .sourcesReminders: .sourcesReminders
        case .sourcesGithub: .sourcesGithub
        case .sourcesJira: .sourcesJira
        case .projectsOverview: .projectsOverview
        case .projectsDetail: .projectsDetail
        case .projectsBoard: .projectsBoard
        case .projectsMove: .projectsMove
        case .inboxGithub: .inboxGithub
        case .inboxPersonal: .inboxPersonal
        case .inboxJira: .inboxJira
        case .focusStart: .focusStart
        case .focusPause: .focusPause
        case .focusResume: .focusResume
        case .focusFinish: .focusFinish
        case .alarmSave: .alarmSave
        case .alarmToggle: .alarmToggle
        case .alarmDelete: .alarmDelete
        case .shoppingOpen: .shoppingOpen
        case .shoppingAdd: .shoppingAdd
        case .shoppingCheck: .shoppingCheck
        case .shoppingSort: .shoppingSort
        case .shoppingTranslate: .shoppingTranslate
        case .settingsModules: .settingsModules
        case .settingsLanguage: .settingsLanguage
        case .settingsSchedule: .settingsSchedule
        case .settingsReminders: .settingsReminders
        case .settingsQuiet: .settingsQuiet
        case .settingsPlanner: .settingsPlanner
        case .settingsShortcuts: .settingsShortcuts
        case .settingsBackup: .settingsBackup
        case .backupExport: .backupExport
        case .backupRestore: .backupRestore
        case .setupFinish: .setupFinish
        case .eventsRemind: .eventsRemind
        case .eventsDeadline: .eventsDeadline
        case .eventsTime: .eventsTime
        case .eventsDelete: .eventsDelete
        case .eventsCreate: .eventsCreate
        case .eventsImport: .eventsImport
        case .remoteAssign: .remoteAssign
        case .remotePersonal: .remotePersonal
        case .remoteJira: .remoteJira
        case .remoteCreate: .remoteCreate
        case .assistantOpen: .assistantOpen
        case .remindersEdit: .remindersEdit
        case .dayGenerated: .dayGenerated
        case .dayEmpty: .dayEmpty
        case .dayCancelled: .dayCancelled
        case .assistedGenerated: .assistedGenerated
        case .assistedEmpty: .assistedEmpty
        case .assistedCancelled: .assistedCancelled
        case .assistedUnavailable, .assistedInvalid: .assistedFailed
        case .proposalAccepted, .proposalPartiallyApplied: .proposalAccepted
        case .proposalDiscarded: .proposalDiscarded
        case .proposalFailed: .proposalFailed
        case .taskSaved: .taskSaved
        case .taskCancelled: .taskCancelled
        case .taskFailed: .taskFailed
        case .taskReminderFailed: nil
        case .calendarSaved: .calendarSaved
        case .calendarSystemSaved: .calendarSystemSaved
        case .calendarCancelled: .calendarCancelled
        case .calendarFailed: .calendarFailed
        case .syncCompleted: .syncCompleted
        case .syncCancelled: .syncCancelled
        case .syncOffline, .syncDenied, .syncFailed: .syncFailed
        }
    }

    var diagnostic: Signal? {
        switch self {
        case .assistedUnavailable: .plannerUnavailable
        case .assistedInvalid: .plannerResponse
        case .proposalFailed, .proposalPartiallyApplied: .proposalWrite
        case .taskFailed: .taskWrite
        case .taskReminderFailed: .reminderWrite
        case .calendarFailed: .calendarWrite
        case .syncOffline: .syncOffline
        case .syncDenied: .syncDenied
        case .syncFailed: .syncService
        default: nil
        }
    }
}

enum Signal: String, Codable, CaseIterable, Sendable {
    case dayGenerated = "day_generated", dayEmpty = "day_empty", dayCancelled = "day_cancelled"
    case assistedGenerated = "assisted_generated", assistedEmpty = "assisted_empty"
    case assistedCancelled = "assisted_cancelled", assistedFailed = "assisted_failed"
    case proposalAccepted = "proposal_accepted", proposalDiscarded = "proposal_discarded", proposalFailed = "proposal_failed"
    case taskSaved = "task_saved", taskCancelled = "task_cancelled", taskFailed = "task_failed"
    case calendarSystemSaved = "calendar_system_saved"
    case calendarSaved = "calendar_saved", calendarCancelled = "calendar_cancelled", calendarFailed = "calendar_failed"
    case syncCompleted = "sync_completed", syncCancelled = "sync_cancelled", syncFailed = "sync_failed"
    case plannerUnavailable = "planner_unavailable", plannerResponse = "planner_response"
    case proposalWrite = "proposal_write", taskWrite = "task_write", reminderWrite = "reminder_write"
    case calendarWrite = "calendar_write", syncOffline = "sync_offline", syncDenied = "sync_denied", syncService = "sync_service"

    case labelsOpen = "labels_open"
    case labelsAssign = "labels_assign"
    case labelsRemove = "labels_remove"
    case labelsCreate = "labels_create"
    case labelsEdit = "labels_edit"
    case labelsDelete = "labels_delete"
    case tasksFilter = "tasks_filter"
    case focusSettings = "focus_settings"
    case tabsPlan = "tabs_plan"
    case tabsTasks = "tabs_tasks"
    case tabsPlugins = "tabs_plugins"
    case tabsSettings = "tabs_settings"
    case viewDay = "view_day"
    case viewWeek = "view_week"
    case viewMonth = "view_month"
    case viewDate = "view_date"
    case planningAssign = "planning_assign"
    case planningWorkday = "planning_workday"
    case planningBlock = "planning_block"
    case planningTravel = "planning_travel"
    case planningProbe = "planning_probe"
    case planningAssisted = "planning_assisted"
    case tasksEdit = "tasks_edit"
    case tasksComplete = "tasks_complete"
    case tasksPostpone = "tasks_postpone"
    case tasksDelete = "tasks_delete"
    case tasksBulk = "tasks_bulk"
    case tasksWait = "tasks_wait"
    case searchOpen = "search_open"
    case searchTask = "search_task"
    case searchEvent = "search_event"
    case searchOnline = "search_online"
    case searchSettings = "search_settings"
    case sourcesCalendars = "sources_calendars"
    case sourcesReminders = "sources_reminders"
    case sourcesGithub = "sources_github"
    case sourcesJira = "sources_jira"
    case projectsOverview = "projects_overview"
    case projectsDetail = "projects_detail"
    case projectsBoard = "projects_board"
    case projectsMove = "projects_move"
    case inboxGithub = "inbox_github"
    case inboxPersonal = "inbox_personal"
    case inboxJira = "inbox_jira"
    case focusStart = "focus_start"
    case focusPause = "focus_pause"
    case focusResume = "focus_resume"
    case focusFinish = "focus_finish"
    case alarmSave = "alarm_save"
    case alarmToggle = "alarm_toggle"
    case alarmDelete = "alarm_delete"
    case shoppingOpen = "shopping_open"
    case shoppingAdd = "shopping_add"
    case shoppingCheck = "shopping_check"
    case shoppingSort = "shopping_sort"
    case shoppingTranslate = "shopping_translate"
    case settingsModules = "settings_modules"
    case settingsLanguage = "settings_language"
    case settingsSchedule = "settings_schedule"
    case settingsReminders = "settings_reminders"
    case settingsQuiet = "settings_quiet"
    case settingsPlanner = "settings_planner"
    case settingsShortcuts = "settings_shortcuts"
    case settingsBackup = "settings_backup"
    case backupExport = "backup_export"
    case backupRestore = "backup_restore"
    case setupFinish = "setup_finish"
    case eventsRemind = "events_remind"
    case eventsDeadline = "events_deadline"
    case eventsTime = "events_time"
    case eventsDelete = "events_delete"
    case eventsCreate = "events_create"
    case eventsImport = "events_import"
    case remoteAssign = "remote_assign"
    case remotePersonal = "remote_personal"
    case remoteJira = "remote_jira"
    case remoteCreate = "remote_create"
    case assistantOpen = "assistant_open"
    case remindersEdit = "reminders_edit"

    var channel: TelemetryChannel {
        switch self {
        case .plannerUnavailable, .plannerResponse, .proposalWrite, .taskWrite, .reminderWrite, .calendarWrite,
             .syncOffline, .syncDenied, .syncService: .diagnostics
        default: .usage
        }
    }

    // Calendar failures may contribute a generic usage outcome, never a new pilot diagnostic.
    var allowedInPilot: Bool { self != .calendarWrite }

    var oncePerSession: Bool {
        switch self {
        case .labelsOpen, .labelsAssign, .labelsRemove, .tasksFilter, .focusSettings,
             .assistantOpen, .remindersEdit, .tabsPlan, .tabsTasks, .tabsPlugins, .tabsSettings,
             .viewDay, .viewWeek, .viewMonth, .searchOpen, .shoppingOpen,
             .projectsOverview, .projectsDetail, .projectsBoard, .inboxGithub, .inboxPersonal, .inboxJira,
             .settingsModules, .settingsLanguage, .settingsSchedule, .settingsReminders,
             .settingsQuiet, .settingsPlanner, .settingsShortcuts, .settingsBackup,
             .sourcesCalendars, .sourcesReminders, .sourcesGithub, .sourcesJira: true
        default: false
        }
    }

    var measuresDuration: Bool {
        switch self {
        case .dayGenerated, .assistedGenerated, .taskSaved, .calendarSaved, .syncCompleted: true
        default: channel == .diagnostics
        }
    }
}

enum Latency: String, Codable, CaseIterable, Sendable {
    case under250 = "lt250", under1000 = "lt1000", under3000 = "lt3000", under10000 = "lt10000", longer = "gte10000"

    init(_ elapsed: Duration) {
        switch elapsed {
        case ..<(.milliseconds(250)): self = .under250
        case ..<(.seconds(1)): self = .under1000
        case ..<(.seconds(3)): self = .under3000
        case ..<(.seconds(10)): self = .under10000
        default: self = .longer
        }
    }
}

public struct TelemetryRelease: Sendable, Equatable {
    let version: String
    let build: Int

    public init?(version: String, build: String) {
        guard version.wholeMatch(of: /[0-9]{1,3}\.[0-9]{1,3}(\.[0-9]{1,3})?/) != nil,
              build.wholeMatch(of: /[1-9][0-9]{0,5}/) != nil, let number = Int(build) else { return nil }
        self.version = version
        self.build = number
    }
}

struct Sample: Codable, Equatable, Sendable {
    let seq: Int
    /// Fifteen-second steps since the first allowed event in this channel.
    let offset: Int
    let kind: Signal
    let duration: Latency?
}

struct Batch: Codable, Sendable {
    let schema: Int
    let channel: TelemetryChannel
    let version: String
    let build: Int
    let session: UUID
    var events: [Sample]

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }
}

struct Session {
    let id: UUID
    let start: Duration
    var last: Duration
    var sequence = 0
    var entries: Set<Signal> = []

    func isCurrent(at now: Duration) -> Bool {
        now >= last && now - last < .seconds(900) && now - start < .seconds(3600) && sequence < 120
    }

    mutating func record(_ kind: Signal, at now: Duration, elapsed: Duration) -> Sample {
        last = now
        sequence += 1
        return Sample(seq: sequence, offset: Int((now - start).components.seconds / 15), kind: kind,
                      duration: kind.measuresDuration ? Latency(elapsed) : nil)
    }
}
