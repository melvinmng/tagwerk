import Foundation

/// The text size of a widget in the steps that change its layout. The widget maps `DynamicTypeSize` onto it, so the rules
/// below can be tested without WidgetKit: every size up to the largest standard one counts as `standard`.
public enum WidgetTextSize: Int, Sendable, Hashable, CaseIterable, Comparable {
    case standard, accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

    public static func < (lhs: WidgetTextSize, rhs: WidgetTextSize) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Rows of the large widget "Tagesplan". Larger text gets fewer rows instead of cut-off text.
public enum DayPlanLayout {
    /// Rows at the standard text sizes ("+ n weitere" follows when more entries are pending).
    public static let standardRows = 7

    public static func rows(for size: WidgetTextSize) -> Int {
        switch size {
        case .standard: standardRows
        case .accessibility1, .accessibility2: 5
        case .accessibility3, .accessibility4, .accessibility5: 4
        }
    }
}

/// Content of the small widget "Ungeplant".
public enum UnplannedWidgetLayout {
    /// The two titles give way to the number from the first accessibility size on: there is no room for them, and the
    /// number is what the widget is for.
    public static func showsTitles(for size: WidgetTextSize) -> Bool { size == .standard }
}
