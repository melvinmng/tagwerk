import Foundation

/// A calendar event as Tagwerk sees it. For recurring events, `id` identifies one occurrence.
public struct CalendarEvent: Sendable, Hashable, Identifiable {
    public var id: String
    public let externalID: String?
    public var calendarID: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var url: URL?
    /// False for events marked "free" and for declined invitations.
    public var isBusy: Bool
    public var isCancelled = false
    /// Display names of the other attendees.
    public var attendeeNames: [String] = []
    public var version: String
    /// Other calendars that hold the same event (merged display, design §13.11).
    public var mergedCalendarIDs: [String] = []
    /// Occurrence of a series: changes need a span ("only this" / "this and following").
    public var isRecurring = false
    /// An edited occurrence can retain its original date without carrying recurrence rules.
    public var isDetached = false
    /// The calendar allows changes and the event is not someone else's invitation.
    public var isEditable = true
    /// Someone else organizes the event; Tagwerk can read and link it but not change it.
    public var isInvitation = false
    public var notes: String?
    public var location: String?
    /// Coordinates of the event's structured location, when the calendar app resolved the address.
    public var latitude: Double?
    public var longitude: Double?
    /// The alarms of the event that Tagwerk can show (no location alarms, none after the start), as the calendar read them
    /// together with the event. Empty for an event without alarms. Editing reads them again through `CalendarStore.alarms(ofEvent:)`.
    public var alarms: [ReminderOffset] = []

    public init(id: String, externalID: String?, calendarID: String, title: String, start: Date, end: Date,
                isAllDay: Bool, url: URL?, isBusy: Bool, version: String) {
        self.id = id
        self.externalID = externalID
        self.calendarID = calendarID
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.url = url
        self.isBusy = isBusy
        self.version = version
    }
}
