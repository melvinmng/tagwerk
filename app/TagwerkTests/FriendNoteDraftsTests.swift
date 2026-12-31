import Foundation
import Testing
@testable import Tagwerk

struct FriendNoteDraftsTests {
    private let id = UUID()

    @Test func untouchedOrRevertedFieldFollowsTheLatestNote() {
        var drafts = FriendNoteDrafts()
        #expect(drafts.text(for: id, saved: "Initial") == "Initial")
        #expect(drafts.finish(id, saved: "Newer") == nil)
        #expect(drafts.text(for: id, saved: "Newer") == "Newer")
        drafts.edit(id, displayed: "Newer", text: "Temporary")
        drafts.edit(id, displayed: "Newer", text: "Newer")
        #expect(drafts.finish(id, saved: "Latest") == nil)
        #expect(drafts.text(for: id, saved: "Latest") == "Latest")
    }

    @Test(arguments: ["Mine", "", "  "])
    func ownEditWritesOnceAndConvergingEditsDoNotWrite(_ text: String) {
        var drafts = FriendNoteDrafts()
        drafts.edit(id, displayed: "Initial", text: text)
        #expect(drafts.finish(id, saved: "Initial") == text)
        #expect(drafts.finish(id, saved: "Newer") == nil)
        drafts.edit(id, displayed: "Newer", text: text)
        #expect(drafts.finish(id, saved: text) == nil)
        #expect(drafts.text(for: id, saved: "Latest") == "Latest")
    }

    @Test func leavingTwicePreservesBothVersionsUntilExplicitResolution() throws {
        var drafts = FriendNoteDrafts()
        drafts.edit(id, displayed: "Initial", text: "Mine")
        drafts.edit(id, displayed: "Newer", text: "Mine too")
        #expect(drafts.finish(id, saved: "Newer") == nil)
        #expect(drafts.finish(id, saved: "Newer") == nil)
        #expect(drafts.conflict(for: UUID(), saved: "Newer") == nil)
        let pair = try #require(drafts.conflict(for: id, saved: "Newer"))
        #expect(pair == FriendNoteDrafts.Conflict(mine: "Mine too", saved: "Newer"))
        #expect(drafts.resolve(id, shown: pair, choice: .mine, saved: "Newer") == "Mine too")
        #expect(drafts.finish(id, saved: "Another change") == nil)
        #expect(drafts.conflict(for: id, saved: "Another change") == nil)
    }

    @Test func staleChoicesCannotOverwriteOrDiscardAndKeepingSavedDoesNotWrite() throws {
        var drafts = FriendNoteDrafts()
        drafts.edit(id, displayed: "Initial", text: "")
        let old = try #require(drafts.conflict(for: id, saved: "Other"))
        #expect(drafts.resolve(id, shown: old, choice: .mine, saved: "Latest") == nil)
        #expect(drafts.resolve(id, shown: old, choice: .saved, saved: "Latest") == nil)
        let latest = try #require(drafts.conflict(for: id, saved: "Latest"))
        #expect(latest.mine.isEmpty)
        #expect(drafts.resolve(id, shown: latest, choice: .saved, saved: "Latest") == nil)
        #expect(drafts.text(for: id, saved: "Latest") == "Latest")
    }

    @Test func unresolvedEditDoesNotAutoSaveIfOriginalReturnsOrPersonDisappears() {
        var drafts = FriendNoteDrafts()
        drafts.edit(id, displayed: "Initial", text: "Mine")
        #expect(drafts.finish(id, saved: "") == nil)
        #expect(drafts.finish(id, saved: "Initial") == nil)
        #expect(drafts.conflict(for: id, saved: "Initial") != nil)
        #expect(drafts.finish(id, saved: nil) == nil)
        #expect(drafts.text(for: id, saved: "Restored") == "Restored")
    }
}
