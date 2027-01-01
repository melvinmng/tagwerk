import CoreGraphics
import Testing
@testable import Tagwerk

struct UndoCapsuleMetricsTests {
    @Test func bottomInset_growsByTheAccessoryAboveTheTabBar() {
        let hidden = UndoCapsuleMetrics.bottomInset(accessoryVisible: false)
        let shown = UndoCapsuleMetrics.bottomInset(accessoryVisible: true)
        #expect(hidden == UndoCapsuleMetrics.baseInset)
        #expect(shown - hidden == UndoCapsuleMetrics.accessoryHeight)
        #expect(hidden == CGFloat(104))
    }

    /// A running Bible study session takes the place of the accessory when no focus session runs, so capsules must clear it too.
    @Test func accessory_isShownForAFocusSessionOrAnOpenBibleStudySession() {
        #expect(UndoCapsuleMetrics.isAccessoryVisible(focusRunning: true, bibleSessionOpen: false))
        #expect(UndoCapsuleMetrics.isAccessoryVisible(focusRunning: false, bibleSessionOpen: true))
        #expect(UndoCapsuleMetrics.isAccessoryVisible(focusRunning: true, bibleSessionOpen: true))
        #expect(!UndoCapsuleMetrics.isAccessoryVisible(focusRunning: false, bibleSessionOpen: false))
    }
}
