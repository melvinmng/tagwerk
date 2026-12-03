import SwiftUI
import TagwerkCore

extension ProjectOptionColor {
    /// The system colour that stands for the option colour of GitHub (rule 15). System colours bring their dark variant with them. The
    /// colour is only ever the fill of a dot next to a name, never the colour of a text.
    var uiColor: UIColor {
        switch self {
        case .gray: .systemGray
        case .blue: .systemBlue
        case .green: .systemGreen
        case .yellow: .systemYellow
        case .orange: .systemOrange
        case .red: .systemRed
        case .pink: .systemPink
        case .purple: .systemPurple
        }
    }

    var color: Color { Color(uiColor: uiColor) }
}

/// The dot in front of a column name or the value of a single-select field (rule 15). It is hidden from VoiceOver: the name stands
/// next to it. It scales with the text.
struct OptionColorDot: View {
    let color: ProjectOptionColor
    @ScaledMetric(relativeTo: .caption) private var size = 9.0

    var body: some View {
        Circle().fill(color.color).frame(width: size, height: size).accessibilityHidden(true)
    }
}
