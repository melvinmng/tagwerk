import CoreGraphics

/// Decides whether an element lies (mostly) under a system bar, i.e. under the navigation bar or the tab bar.
///
/// Used by the accessibility audit (`AuditAllowlist`): the contrast check measures text that a scroll view moved under a Liquid Glass bar
/// against the glass and not against the background the text was designed for. Plain geometry, no UIKit and no XCTest, so the rule is
/// unit tested in `TagwerkTests` (`SystemBarOverlapTests`).
enum SystemBarOverlap {
    /// A system bar of the app window with its frame in screen coordinates.
    struct Bar: Equatable {
        let name: String
        let frame: CGRect

        /// The bar with its upper edge moved to the top of `screen`. The glass of a navigation bar reaches under the status bar, and in the
        /// accessibility tree the bar starts below it (y 62 pt on the iPhone 17 Pro); content scrolled into the status bar area is measured
        /// against the same glass.
        func extendedToTop(of screen: CGRect) -> Bar {
            guard frame.minY > screen.minY else { return self }
            return Bar(name: name, frame: CGRect(x: frame.minX, y: screen.minY, width: frame.width, height: frame.maxY - screen.minY))
        }
    }

    /// The share of the visible height of an element that must lie inside a bar. The element is only partly hidden below this value,
    /// so its remaining part is measured against its own background and the finding is a real one.
    static let minimumCoveredShare: CGFloat = 0.5

    /// The day grid ends above the fixed task panel. XCTest still measures the
    /// pixels of the panel for scroll content completely outside that viewport.
    static func belowDayGrid(_ label: CGRect, viewport: CGRect, panel: CGRect) -> Bool {
        guard !label.isEmpty, !viewport.isEmpty, !panel.isEmpty,
              abs(viewport.maxY - panel.minY) < 1 else { return false }
        return label.minY >= viewport.maxY && label.intersects(panel)
    }

    /// The share (0 to 1) of the visible height of `element` that lies in the vertical band of `bar`.
    ///
    /// - The part of the element outside `screen` is not visible and does not count (a block that continues below the tab bar and beyond
    ///   the lower edge of the screen is judged by what is on the screen).
    /// - The share is measured on the vertical extent, but the element must also overlap the bar horizontally (by more than zero
    ///   points). The bars span the full width of the window in the accessibility tree, and the glass capsule of the tab bar is inset by
    ///   a few points; a text that starts a few points left of it still overlaps the bar and is measured against the glass. An element
    ///   that lies completely beside the horizontal span of a bar is never covered by it, however its vertical position matches.
    static func coveredShare(of element: CGRect, by bar: CGRect, within screen: CGRect) -> CGFloat {
        guard !element.isNull, !element.isEmpty, element.height > 0 else { return 0 }
        let overlapWidth = min(element.maxX, bar.maxX) - max(element.minX, bar.minX)
        guard overlapWidth > 0 else { return 0 }
        let visibleTop = max(element.minY, screen.minY)
        let visibleBottom = min(element.maxY, screen.maxY)
        let visibleHeight = visibleBottom - visibleTop
        guard visibleHeight > 0 else { return 0 }
        let overlapHeight = min(visibleBottom, bar.maxY) - max(visibleTop, bar.minY)
        guard overlapHeight > 0 else { return 0 }
        return overlapHeight / visibleHeight
    }

    /// The bar that covers at least `minimumCoveredShare` of the visible height of `element`; the bar with the larger share when both do.
    static func bar(covering element: CGRect, in bars: [Bar], within screen: CGRect) -> Bar? {
        bars
            .map { (bar: $0, share: coveredShare(of: element, by: $0.frame, within: screen)) }
            .filter { $0.share >= minimumCoveredShare }
            .max { $0.share < $1.share }?
            .bar
    }
}
