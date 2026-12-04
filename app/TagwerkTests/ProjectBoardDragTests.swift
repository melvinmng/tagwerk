import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct ProjectBoardDragTests {
    private let facts = [ProjectItemFact(id: "I_1", title: "A"), ProjectItemFact(id: "I_2", title: "B")]

    @Test func payload_roundTripsKeysWithColonsAndSlashes() {
        for key in ["gitHubProject:PVT_kwHOA", "gitHubRepository:melvinmng/tagwerk", "remindersList:abc-123", "local:local"] {
            let parsed = ProjectBoardDrag.parse(ProjectBoardDrag.payload(projectKey: key, factID: "I_1"))
            #expect(parsed?.projectKey == key && parsed?.factID == "I_1")
        }
    }

    @Test func parse_refusesForeignTexts() {
        #expect(ProjectBoardDrag.parse("hello") == nil)
        #expect(ProjectBoardDrag.parse("https://github.com/melvinmng/tagwerk/issues/1") == nil)
        #expect(ProjectBoardDrag.parse("tagwerk.board-card\nonly-one-part") == nil)
        #expect(ProjectBoardDrag.parse("other\ngitHubProject:PVT_1\nI_1") == nil)
        #expect(ProjectBoardDrag.parse("tagwerk.board-card\n\nI_1") == nil)
        #expect(ProjectBoardDrag.parse("tagwerk.board-card\ngitHubProject:PVT_1\n") == nil)
    }

    @Test func fact_refusesAnotherProjectAndUnknownCards() {
        let text = ProjectBoardDrag.payload(projectKey: "gitHubProject:PVT_1", factID: "I_2")
        #expect(ProjectBoardDrag.fact(from: text, projectKey: "gitHubProject:PVT_1", in: facts)?.title == "B")
        #expect(ProjectBoardDrag.fact(from: text, projectKey: "gitHubProject:PVT_2", in: facts) == nil, "another project")
        let unknown = ProjectBoardDrag.payload(projectKey: "gitHubProject:PVT_1", factID: "I_9")
        #expect(ProjectBoardDrag.fact(from: unknown, projectKey: "gitHubProject:PVT_1", in: facts) == nil, "no such card")
    }
}
