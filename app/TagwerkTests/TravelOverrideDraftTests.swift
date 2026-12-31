import Testing
import TagwerkCore
@testable import Tagwerk

struct TravelOverrideDraftTests {
    @Test(arguments: [false, true])
    func repeatedFailureRetainsScopeAndAutomaticOptions(series: Bool) {
        var draft = TravelOverrideDraft(current: TravelChoice(), suggestedMinutes: 25)
        draft.transport = .transit
        draft.start = .previousEvent
        let expected = TravelChoice(transport: .transit, start: .previousEvent)
        #expect(draft.series == nil)
        for _ in 0..<2 {
            let submitted = draft.beginSave(series: series)
            #expect(submitted == expected)
            let duplicate = draft.beginSave(series: !series)
            #expect(duplicate == nil)
            #expect(draft.isSaving)
            draft.saveFailed()
            #expect(!draft.isSaving)
            #expect(draft.series == series)
            #expect(draft.choice == expected)
        }
    }

    @Test func retryUsesTheEditedDurationAndAllowsAnExplicitScopeChange() {
        var draft = TravelOverrideDraft(current: TravelChoice(mode: .fixed(minutes: 15)), suggestedMinutes: 30)
        draft.minutes = 45
        let first = draft.beginSave(series: true)
        #expect(first == TravelChoice(mode: .fixed(minutes: 45)))
        draft.saveFailed()
        #expect(draft.choice == first)
        draft.series = false
        draft.minutes = 55
        let retry = draft.beginSave(series: draft.series == true)
        #expect(retry == TravelChoice(mode: .fixed(minutes: 55)))
        #expect(draft.series == false)
    }

    @Test func turningTravelOffSurvivesFailure() {
        var draft = TravelOverrideDraft(current: TravelChoice(transport: .cycling), suggestedMinutes: 30)
        draft.mode = .none
        let first = draft.beginSave(series: false)
        draft.saveFailed()
        let retry = draft.beginSave(series: false)
        #expect(first == TravelChoice(mode: .none))
        #expect(retry == first)
    }
}
