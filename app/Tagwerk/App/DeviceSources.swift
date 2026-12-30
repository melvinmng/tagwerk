import RemindersKit

/// One main-actor read for the access rows and every already-open source picker.
/// An authorized, empty account is different from a source we cannot read.
struct DeviceSources: Equatable {
    let calendarAccess: AccessState
    let reminderAccess: AccessState
    let calendars: [ListInfo]
    let reminderLists: [ListInfo]

    @MainActor
    init(store: any ReminderStore) {
        calendarAccess = store.calendarAccessState
        reminderAccess = store.accessState
        calendars = calendarAccess == .fullAccess ? store.calendars() : []
        reminderLists = reminderAccess == .fullAccess ? store.lists() : []
    }
}
