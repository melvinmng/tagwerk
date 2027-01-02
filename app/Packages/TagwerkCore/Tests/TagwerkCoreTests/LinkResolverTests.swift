import Foundation
import Testing
@testable import TagwerkCore

struct LinkResolverTests {
    private func event(_ id: String, _ title: String, url: URL? = nil) -> CalendarEvent {
        CalendarEvent(id: id, externalID: nil, calendarID: "c", title: title, start: .now, end: .now,
                      isAllDay: false, url: url, isBusy: true, version: "1")
    }

    private func issue(_ id: String, number: Int, title: String = "Issue") -> TaskItem {
        var item = makeItem(title, source: .github)
        item = TaskItem(id: TaskID(source: .github, rawValue: id), title: title, notes: nil, due: nil, priority: nil,
                        estimateMinutes: nil, isCompleted: false, container: item.container,
                        url: URL(string: "https://github.com/beispiel/app/issues/\(number)"), version: "1", editableFields: [])
        return item
    }

    @Test func resolve_urlWins() {
        let target = TaskID(source: .local, rawValue: "L1")
        let links = resolveLinks(events: [event("e", "#42 Login", url: TaskLinkURL.make(target))],
                                 tasks: [issue("I_42", number: 42)], manual: [:])
        #expect(links == [ResolvedLink(eventID: "e", taskID: target, origin: .url)])
    }

    @Test func resolve_manualBeforeAutomatic() {
        let manual = TaskID(source: .reminders, rawValue: "R1")
        let links = resolveLinks(events: [event("e", "#42 Login")], tasks: [issue("I_42", number: 42)], manual: ["e": manual])
        #expect(links == [ResolvedLink(eventID: "e", taskID: manual, origin: .manual)])
    }

    @Test func resolve_issueNumberUnique() {
        let links = resolveLinks(events: [event("e", "#42 Login-Fehler beheben")], tasks: [issue("I_42", number: 42)], manual: [:])
        #expect(links == [ResolvedLink(eventID: "e", taskID: TaskID(source: .github, rawValue: "I_42"), origin: .automatic)])
    }

    @Test func resolve_issueNumberAmbiguous_noLink() {
        let links = resolveLinks(events: [event("e", "#42 Login")],
                                 tasks: [issue("I_a", number: 42), issue("I_b", number: 42)], manual: [:])
        #expect(links.isEmpty)
    }

    @Test func qualifiedMeetingLinksRespectTheRepositoryAndRejectAmbiguousActions() {
        let first = issue("alpha", number: 12)
        var second = issue("beta", number: 12)
        second.url = URL(string: "https://example.invalid/beta/server/issues/12")
        let qualified = event("meeting", "Review BETA/server#12")
        #expect(resolveLinks(events: [qualified], tasks: [first], manual: [:]).isEmpty)
        let tasks = [first, second]
        #expect(resolveLinks(events: [qualified], tasks: tasks, manual: [:]).map(\.taskID) == [second.id])
        for title in ["Review beispiel/app#12 beta/server#12", "Review #12 and #13", "Review beta/server#12 APP-1"] {
            var jira = makeItem("Item", source: .jira)
            jira.url = URL(string: "https://example.invalid/browse/APP-1")
            #expect(resolveLinks(events: [event("meeting", title)], tasks: [second, jira], manual: [:]).isEmpty)
        }
        #expect(resolveLinks(events: [qualified], tasks: tasks, manual: ["meeting": first.id]).map(\.taskID) == [first.id])
    }

    @Test func resolve_exactReminderTitle() {
        let reminder = makeItem("Kapitel 2  gliedern", source: .reminders)
        let links = resolveLinks(events: [event("e", "kapitel 2 gliedern")], tasks: [reminder], manual: [:])
        #expect(links == [ResolvedLink(eventID: "e", taskID: reminder.id, origin: .automatic)])
    }

    @Test func resolve_ambiguousTitle_noLink() {
        let links = resolveLinks(events: [event("e", "Einkaufen")],
                                 tasks: [makeItem("Einkaufen", source: .reminders), makeItem("Einkaufen", source: .local)],
                                 manual: [:])
        #expect(links.isEmpty)
    }
}
