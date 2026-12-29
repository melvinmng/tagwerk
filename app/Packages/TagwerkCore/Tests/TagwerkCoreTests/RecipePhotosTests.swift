import Testing
@testable import TagwerkCore

struct RecipePhotosTests {
    @Test func accepted_takesOnlyWhatFits() {
        #expect(RecipePhotos.maximumCount == 10)
        #expect(RecipePhotos.accepted(current: 0, incoming: 11) == 10)
        #expect(RecipePhotos.accepted(current: 6, incoming: 5) == 4)
        #expect(RecipePhotos.accepted(current: 9, incoming: 2) == 1)
        #expect(RecipePhotos.accepted(current: 10, incoming: 1) == 0)
        #expect(RecipePhotos.accepted(current: 11, incoming: 1) == 0)
        #expect(RecipePhotos.accepted(current: 0, incoming: -2) == 0)
    }

    @Test func remainingSlots_neverNegative() {
        #expect(RecipePhotos.remainingSlots(current: 0) == 10)
        #expect(RecipePhotos.remainingSlots(current: 6) == 4)
        #expect(RecipePhotos.remainingSlots(current: 9) == 1)
        #expect(RecipePhotos.remainingSlots(current: 10) == 0)
        #expect(RecipePhotos.remainingSlots(current: 11) == 0)
    }

    @Test func isSendable_checksCountAndSize() {
        #expect(RecipePhotos.isSendable(byteCounts: [200_000]))
        #expect(RecipePhotos.isSendable(byteCounts: Array(repeating: 300_000, count: 10)))
        #expect(!RecipePhotos.isSendable(byteCounts: []))
        #expect(RecipePhotos.validate(byteCounts: Array(repeating: 1, count: 11)) == .tooMany)
        #expect(RecipePhotos.validate(byteCounts: [100, 0]) == .empty)
        #expect(RecipePhotos.validate(byteCounts: [1, Int.max]) == .tooLarge)
    }

    @Test func tenPhotos_shareTheSameSixMiB() {
        let limit = 6 * 1024 * 1024
        #expect(RecipePhotos.maximumTotalBytes == limit)
        #expect(RecipePhotos.isSendable(byteCounts: [limit]))
        let firstNine = Array(repeating: 1, count: 9)
        #expect(RecipePhotos.isSendable(byteCounts: firstNine + [limit - 9]))
        #expect(RecipePhotos.validate(byteCounts: firstNine + [limit - 8]) == .tooLarge)
    }
}
