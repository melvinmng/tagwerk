import SwiftUI
import Testing
@testable import Tagwerk

@MainActor
struct AdaptiveValueLayoutTests {
    @Test func longValueMovesBelowItsLabelBeforeEitherOneBreaks() {
        let layout = AdaptiveValueLayout(typeSize: .large)
        #expect(!layout.requiresStack(width: 330, idealWidths: [25, 295]))
        #expect(layout.requiresStack(width: 330, idealWidths: [25, 295.25]))
        #expect(layout.requiresStack(width: 330, idealWidths: [25, 315]))
        #expect(!layout.requiresStack(width: 330, idealWidths: [60, 94]))
        #expect(!layout.requiresStack(width: 330, idealWidths: [440]))
        #expect(!layout.requiresStack(width: nil, idealWidths: [80, 450]))
    }

    @Test func stepperControlsMoveDownOnlyWhenTheWholeValueNeedsMoreWidth() {
        let controls = AdaptiveValueLayout(typeSize: .accessibility5, stackAtLargeType: false)
        #expect(!controls.requiresStack(width: 330, idealWidths: [118, 92]))
        #expect(controls.requiresStack(width: 330, idealWidths: [248, 92]))
    }

    @Test func largeFontKeepsTheSameLeadingEdgeForShortValues() {
        for size in [DynamicTypeSize.xxLarge, .accessibility1, .accessibility5] {
            #expect(AdaptiveValueLayout(typeSize: size).requiresStack(width: 400, idealWidths: [90, 160]))
        }
    }
}
