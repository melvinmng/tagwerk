import Testing
import XCTest

struct AuditRetryTests {
    @Test func splitPassesCoverEachRequestedCheckExactlyOnce() {
        let combined = XCUIAccessibilityAuditType.all.subtracting([.contrast, .elementDetection])
        for request: XCUIAccessibilityAuditType in [.all, combined, [.dynamicType, .textClipped],
                                                    [.hitRegion, .textClipped], [.dynamicType, .trait]] {
            let passes = AuditRetry.passes(for: request)
            #expect(passes.count > 1)
            var covered: XCUIAccessibilityAuditType = []
            for pass in passes {
                #expect(!pass.isEmpty)
                #expect(pass.intersection(covered).isEmpty)
                #expect(AuditRetry.passes(for: pass) == [pass])
                covered.formUnion(pass)
            }
            #expect(covered == request)
        }
    }

    @Test func layoutChangesRunSeparatelyAfterStaticChecks() {
        let types: XCUIAccessibilityAuditType = [.hitRegion, .trait, .textClipped, .dynamicType]
        #expect(AuditRetry.passes(for: types) == [[.hitRegion, .trait], .textClipped, .dynamicType])
        #expect(AuditRetry.passes(for: [.contrast]) == [.contrast])
        #expect(AuditRetry.passes(for: [.dynamicType]) == [.dynamicType])
    }
}
