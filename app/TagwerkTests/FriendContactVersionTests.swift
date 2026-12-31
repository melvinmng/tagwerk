import Foundation
import Testing
@testable import Tagwerk

struct FriendContactVersionTests {
    private let id = UUID()
    private let person = UUID()

    private func version(day: String = "2026-12-01", kind: String = "met", note: String = "Original") -> FriendContactVersion {
        FriendContactVersion(id: id, friendID: person, dayKey: day, kindRaw: kind, note: note)
    }

    @Test func eachChangedFieldInvalidatesTheOriginal() throws {
        let original = version()
        for changed in [version(day: "2026-12-02"), version(kind: "called"), version(note: ""), version(note: " Original ")] {
            #expect(throws: FriendContactEditError.changed) { try original.checkedIndex(in: [changed]) }
        }
        #expect(try original.checkedIndex(in: [original]) == 0)
    }

    @Test func deletionAndReassignmentDoNotTargetAnotherEntry() {
        let original = version()
        let other = FriendContactVersion(id: id, friendID: UUID(), dayKey: original.dayKey, kindRaw: "met", note: "Original")
        #expect(throws: FriendContactEditError.deleted) { try original.checkedIndex(in: []) }
        #expect(throws: FriendContactEditError.deleted) { try original.checkedIndex(in: [other]) }
    }

    @Test func duplicateRequiresAnotherEntryForTheSamePersonDayAndKind() {
        let original = version()
        let other = FriendContactVersion(id: UUID(), friendID: UUID(), dayKey: original.dayKey, kindRaw: "met", note: "")
        let second = FriendContactVersion(id: UUID(), friendID: person, dayKey: original.dayKey, kindRaw: "called", note: "")
        let history = [original, other, second]
        #expect(!original.wouldDuplicate(dayKey: original.dayKey, kindRaw: "met", in: history))
        #expect(!original.wouldDuplicate(dayKey: "2026-12-02", kindRaw: "called", in: history))
        #expect(original.wouldDuplicate(dayKey: original.dayKey, kindRaw: "called", in: history))
    }
}
