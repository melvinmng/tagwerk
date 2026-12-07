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

/// Content of the widget "Rat des Tages" (#364). The motto must stay whole at every text size, so the parts around it give
/// way first.
public enum AdviceWidgetLayout {
    /// The small widget shows the card title under the motto only at the standard sizes.
    public static func showsTitle(for size: WidgetTextSize) -> Bool { size == .standard }

    /// The medium widget adds the practice tip under the title only at the standard sizes.
    public static func showsPractice(for size: WidgetTextSize) -> Bool { size == .standard }

    /// The header of the small widget is "RAT · 7" instead of "RAT DES TAGES · 7" from the first accessibility size on.
    public static func usesShortHeader(for size: WidgetTextSize) -> Bool { size >= .accessibility1 }
}
