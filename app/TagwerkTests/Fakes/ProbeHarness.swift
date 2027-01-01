import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
@testable import Tagwerk

/// The parts of a planning model that the event probe tests need, defaulting to the clock of `testNow()`
/// (Wednesday, 2026-11-18, 10:00 in Berlin). Working time is Monday to Friday 9:00-18:00 with lunch 12:00-13:00.
@MainActor
final class ProbeHarness {
    let container: ModelContainer
    let settings: AppSettings
    let calendarStore = FakeCalendarStore()
    let accessStore = FakeAccessStore()
    let local: FakeTaskProvider
    let taskList: TaskListModel
    let planStore: PlanStore
    let blocks: BlockPlanner
    let estimator = FakeTravelEstimator()
    let calendar = testCalendar()
    private let observation: Date
    let today: PlanDay

    /// - Parameters:
    ///   - tasks: The open tasks of the local source.
    ///   - travel: Switches "Fahrzeit berücksichtigen" on with a home address, so that trips are known or unknown.
    ///   - now: Fixed observation time shared by the task list, travel service and planner.
    init(tasks: [TaskItem] = [], travel: Bool = false, now: Date = testNow()) throws {
        observation = now
        today = PlanDay(date: now, calendar: calendar)
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        settings.planCalendarID = "plan"
        settings.bufferMinutes = 0
        settings.travelTimeEnabled = travel
        if travel {
            settings.homeAddress = "Musterstraße 1, Berlin"
            settings.homeLatitude = 52.52
            settings.homeLongitude = 13.405
        }
        calendarStore.calendars = [
            ListInfo(id: "plan", title: "Tagwerk", colorHex: nil, kind: .calDAV),
            ListInfo(id: "work", title: "Arbeit", colorHex: nil, kind: .calDAV),
            ListInfo(id: "deadlines", title: "Fristen", colorHex: nil, kind: .calDAV),
        ]
        local = FakeTaskProvider(source: .local, tasks: tasks)
        taskList = TaskListModel(providers: [local], now: { now }, calendar: calendar)
        planStore = PlanStore(context: container.mainContext)
        blocks = BlockPlanner(store: calendarStore, planStore: planStore, links: EventLinkStore(context: container.mainContext),
                              settings: settings, calendar: calendar)
    }

    /// A planning model that has loaded the tasks and the calendar.
    func makeModel(suggestions: SuggestionStore? = nil) async -> PlanningModel {
        await taskList.reload()
        let now = observation
        let service = settings.travelTimeEnabled ? TravelTimeService(estimator: estimator, cacheURL: nil, now: { now }) : nil
        let model = PlanningModel(taskList: taskList, calendarStore: calendarStore, reminderStore: accessStore,
                                  planStore: planStore, efforts: RecurringEffortStore(context: container.mainContext),
                                  blocks: blocks, settings: settings, marks: EventMarkStore(context: container.mainContext),
                                  suggestions: suggestions, now: { now }, calendar: calendar, travelTimes: service)
        await model.reload()
        return model
    }

    /// A moment in 2026, in the calendar of the test.
    func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { date(11, day, hour, minute) }

    func planDay(_ month: Int, _ day: Int) -> PlanDay { PlanDay(year: 2026, month: month, day: day) }

    /// A stored event of the calendar "work"; `id` also is its title unless one is given.
    @discardableResult
    func store(_ id: String, title: String? = nil, from start: Date, minutes: Int = 60, calendarID: String = "work",
               location: String? = nil, isAllDay: Bool = false) -> CalendarEvent {
        var event = CalendarEvent(id: id, externalID: nil, calendarID: calendarID, title: title ?? id, start: start,
                                  end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: isAllDay, url: nil,
                                  isBusy: true, version: "1")
        event.location = location
        calendarStore.storedEvents.append(event)
        return event
    }

    /// The draft of an event that is not in the calendar yet; the default calendar is the plan calendar.
    func draft(_ title: String, from start: Date, minutes: Int = 60, calendarID: String = "plan", location: String? = nil,
               isAllDay: Bool = false) -> EventDraft {
        EventDraft(title: title, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: isAllDay,
                   calendarID: calendarID, notes: nil, location: location, url: nil)
    }

    /// An open task of the local source.
    static func task(_ title: String, due: DueDate? = nil, priority: Priority? = nil, estimate: Int? = nil,
                     recurrence: Recurrence? = nil) -> TaskItem {
        var item = makeTask(title, source: .local, due: due)
        item.priority = priority
        item.estimateMinutes = estimate
        item.recurrence = recurrence
        return item
    }
}
