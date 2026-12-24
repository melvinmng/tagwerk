import SwiftUI
import Testing
@testable import Tagwerk

@MainActor
struct WrappingRowLayoutTests {
    private let layout = WrappingRowLayout(spacing: 6)

    @Test func fractionalTextFitsAfterRoundingTheMeasuredRowToPixels() {
        let labels = [CGSize(width: 81.125, height: 15), CGSize(width: 32.25, height: 16)]
        let measured = layout.rows(width: 300, sizes: labels)
        #expect(measured.size == CGSize(width: 120, height: 16))
        let placed = layout.rows(width: measured.size.width.rounded(.down), sizes: labels)
        #expect(placed.origins == [CGPoint.zero, CGPoint(x: 87.125, y: 0)])
        #expect(placed.size.height == measured.size.height)
    }

    @Test func exactFitAndOverflowUseTheHeightOfTheTallestItemInEachRow() {
        let labels = [CGSize(width: 80.5, height: 18), CGSize(width: 28, height: 14), CGSize(width: 94, height: 40)]
        let exact = layout.rows(width: 114.5, sizes: labels)
        #expect(exact.size == CGSize(width: 114.5, height: 64))
        #expect(exact.origins.last == CGPoint(x: 0, y: 24))
        let narrow = layout.rows(width: 114, sizes: labels)
        #expect(narrow.size.height == 84)
        #expect(narrow.origins.last == CGPoint(x: 0, y: 44))
    }

    @Test func emptyAndUnconstrainedRowsHaveFiniteDimensions() {
        #expect(layout.rows(width: .infinity, sizes: [CGSize]()).size == .zero)
        let label = CGSize(width: 73, height: 24)
        #expect(layout.rows(width: .infinity, sizes: [label, label]).size == CGSize(width: 152, height: 24))
    }
}
