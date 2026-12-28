import GitHubKit
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct PersonalIssuePlanTests {
    @Test func metadataPersistsAcrossContextsAndDoesNotCrossAccounts() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = SwiftDataPersonalIssuePlans(container: container)
        let day = PlanDay(year: 2027, month: 1, day: 1)
        let initial = try #require(PersonalIssuePlan(start: day, due: day))
        try store.set(initial, viewerID: "AB", issueID: "C")
        let reopened = SwiftDataPersonalIssuePlans(container: container)
        #expect(try reopened.plans(viewerID: "AB") == ["C": initial])
        #expect(try reopened.plans(viewerID: "A").isEmpty)
        let other = try #require(PersonalIssuePlan(start: nil, due: day))
        try reopened.set(other, viewerID: "A", issueID: "BC")
        try reopened.set(other, viewerID: "AB", issueID: "C")
        #expect(try store.plans(viewerID: "AB") == ["C": other])
        try store.set(nil, viewerID: "AB", issueID: "C")
        #expect(try reopened.plans(viewerID: "AB").isEmpty)
        #expect(try reopened.plans(viewerID: "A") == ["BC": other])
    }
}
