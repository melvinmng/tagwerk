import Foundation

/// The kind of the widget "Rat des Tages" / "Daily advice". Shared by the app, which reloads its timeline when the main switch
/// changes, and the widget extension, which declares it.
enum AdviceWidgetKind {
    static let identifier = "tagwerk.advice"
}
