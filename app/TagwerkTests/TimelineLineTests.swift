import SwiftUI
import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct TimelineLineTests {
    private func labels(in view: UIView) -> [UILabel] {
        if let label = view as? UILabel { return [label] }
        return view.subviews.flatMap { labels(in: $0) }
    }

    @Test(arguments: [402, 320])
    func clockFollowsContentHeightAndStacksAtAccessibilitySizes(screenWidth: Int) throws {
        for size in [DynamicTypeSize.large, .accessibility5] {
            for expanded in [false, true] {
                let title = expanded ? "Review the updated schedule and confirm all remaining appointments" : "Call"
                let row = TimelineLine(time: "10:00", endTime: "10:15", title: title,
                                       detail: expanded ? NowText.runningDetail(remainingMinutes: 5) : "",
                                       color: .blue, isRunning: expanded,
                                       reminderMark: expanded ? .reminders(count: 2) : nil) {
                    if expanded { WrappingTextLabel(text: "Return trip", style: .caption1) }
                }
                let host = UIHostingController(rootView: row.dynamicTypeSize(size))
                let width = CGFloat(screenWidth) - 64
                let fitted = host.sizeThatFits(in: CGSize(width: width, height: 2000))
                host.view.frame = CGRect(x: 0, y: 0, width: width, height: fitted.height)
                host.view.layoutIfNeeded()
                let labels = labels(in: host.view)
                func frame(_ text: String) throws -> CGRect {
                    let label = try #require(labels.first { $0.text == text })
                    return label.convert(label.bounds, to: host.view)
                }
                let start = try frame("10:00")
                let end = try frame("10:15")
                let heading = try frame(title)
                #expect(start.height > 0 && end.height > 0)
                #expect(abs(start.minX - end.minX) < 1)
                #expect(start.maxY <= end.minY)
                #expect(end.maxX <= width)
                #expect(labels.filter { $0.text?.contains("10:15") == true }.count == 1)
                if size.isAccessibilitySize {
                    #expect(end.maxY <= heading.minY)
                } else {
                    #expect(max(start.maxX, end.maxX) <= heading.minX)
                    #expect(abs(start.minY) < 1)
                    #expect(abs(end.maxY - fitted.height) < 1)
                }
                if expanded {
                    let trip = try frame("Return trip")
                    #expect(trip.minY >= heading.maxY)
                    #expect(labels.contains { $0.text == NowText.runningDetail(remainingMinutes: 5) })
                }
            }
        }
    }
}
