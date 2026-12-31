import Foundation
import Testing
@testable import TagwerkCore

struct MeetingMatcherTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let today = PlanDay(year: 2027, month: 1, day: 15)

    @Test func onlyUniqueFullNamesMatch() {
        let person = FriendName(id: UUID(), givenName: "Jo", familyName: "Köhler")
        let same = FriendName(id: UUID(), givenName: "Jo", familyName: "Köhler")
        let single = FriendName(id: UUID(), givenName: "Jo Köhler", familyName: "")
        let exact = " JO  Köhler "
        #expect(MeetingMatcher.participants(attendees: [exact], friends: [person]) == [person.id])
        #expect(MeetingMatcher.participants(attendees: [exact], friends: [person, same]).isEmpty)
        #expect(MeetingMatcher.participants(attendees: [exact, "Jo Köhler"], friends: [person]).isEmpty)
        #expect(MeetingMatcher.participants(attendees: [exact], friends: [single]).isEmpty)
        let uncertain = ["Jo", "Jo Kohler", "Jo Köhler <jo@example.invalid>", "Jo Köhler Jr."]
        #expect(MeetingMatcher.participants(attendees: uncertain, friends: [person]).isEmpty)
    }

    private func task(_ id: String, _ source: TaskSource, projects: [String] = []) -> TaskItem {
        TaskItem(id: TaskID(source: source, rawValue: id), title: id, notes: nil, due: nil, priority: nil,
                 estimateMinutes: nil, isCompleted: false, container: TaskContainer(id: "one", name: "One", colorHex: nil),
                 url: nil, version: "1", editableFields: [], statuses: projects.map {
                     SubContainerStatus(subContainerID: $0, subContainerName: $0, current: nil, options: [], isWritable: false)
                 })
    }

    @Test func dueWaitNeedsTheSamePersonTaskOrUnambiguousProject() {
        let friend = UUID()
        let linked = task("link", .github, projects: ["a"])
        func includes(_ item: TaskItem, on day: PlanDay?, person: UUID? = nil) -> Bool {
            MeetingMatcher.includes(item, followUp: day, friendID: person, today: today, participants: [friend],
                                    linked: linked, selectedProjects: nil)
        }
        let other = task("other", .github, projects: ["b"])
        #expect(includes(linked, on: today))
        #expect(includes(task("open", .github, projects: ["a"]), on: today))
        #expect(!includes(other, on: today, person: UUID()))
        #expect(includes(other, on: today, person: friend))
        #expect(!includes(other, on: nil, person: friend))
        #expect(!includes(linked, on: PlanDay(year: 2027, month: 1, day: 16)))
        var completed = linked
        completed.isCompleted = true
        #expect(!includes(completed, on: today))
        let multi = task("two", .github, projects: ["a", "b"])
        #expect(!MeetingMatcher.sharesProject(other, with: multi, selectedProjects: nil))
        #expect(MeetingMatcher.sharesProject(other, with: multi, selectedProjects: ["b"]))
        #expect(!MeetingMatcher.sharesProject(task("x", .local), with: task("y", .local), selectedProjects: nil))
        #expect(!MeetingMatcher.sharesProject(task("x", .jira), with: task("y", .reminders), selectedProjects: nil))
        #expect(MeetingMatcher.sharesProject(task("x", .jira), with: task("y", .jira), selectedProjects: nil))
    }

    @Test func onlyEarlierUnambiguousNotesInReverseOrder() {
        let first = UUID(), second = UUID()
        let entries = [(now.addingTimeInterval(-2), first), (now.addingTimeInterval(-1), second),
                       (now, UUID()), (now.addingTimeInterval(1), UUID())]
        #expect(MeetingMatcher.earlierNotes(entries, start: now.addingTimeInterval(3), now: now) == [second, first])
        #expect(MeetingMatcher.earlierNotes(entries, start: now.addingTimeInterval(-1), now: now) == [first])
        #expect(MeetingMatcher.earlierNotes(entries + [(now.addingTimeInterval(-1), UUID())], start: now, now: now) == [first])
    }

    @Test func cardOnlyInTheFifteenMinutesBeforeAMeeting() {
        func event(_ seconds: TimeInterval) -> CalendarEvent {
            var value = CalendarEvent(id: "id", externalID: nil, calendarID: "work", title: "Test", start: now.addingTimeInterval(seconds),
                                      end: now.addingTimeInterval(1800), isAllDay: false, url: nil, isBusy: true, version: "1")
            value.isInvitation = true
            return value
        }
        var cancelled = event(10)
        cancelled.isCancelled = true
        var solo = event(20)
        solo.isInvitation = false
        #expect(MeetingMatcher.upcoming(in: [solo, cancelled, event(0), event(901)], now: now) == nil)
        #expect(MeetingMatcher.upcoming(in: [event(900)], now: now) == event(900))
        #expect(MeetingMatcher.upcoming(in: [event(900), event(60)], now: now) == event(60))
    }
}
