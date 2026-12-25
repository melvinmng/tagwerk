import SwiftUI
import TagwerkCore

/// The mark of a level: a form, a sign and a text, so the lamp is never only a colour. Green is a circle with a tick, yellow a
/// square with a clock, red a triangle with an exclamation mark, grey a dashed circle ("Noch offen") or a pause sign ("Pausiert").
struct FriendLampBadge: View {
    let level: FriendLampLevel

    var body: some View {
        HStack(spacing: 5) {
            symbol.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            Text(FriendText.levelName(level))
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tone)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(tone.opacity(0.12), in: .rect(cornerRadius: 14))
        .fixedSize(horizontal: false, vertical: true)
        // The text belongs to the row: its label names the level.
        .accessibilityHidden(true)
    }

    @ViewBuilder private var symbol: some View {
        switch level {
        case .green:
            Image(systemName: "checkmark.circle.fill")
        case .yellow:
            ZStack {
                RoundedRectangle(cornerRadius: 3).stroke(lineWidth: 1.5).frame(width: 15, height: 15)
                Image(systemName: "clock").font(.system(size: 9, weight: .bold))
            }
        case .red:
            Image(systemName: "exclamationmark.triangle.fill")
        case .open:
            Image(systemName: "circle.dashed")
        case .paused:
            Image(systemName: "pause.circle.fill")
        }
    }

    private var tone: Color {
        switch level {
        case .green: .greenText
        case .yellow: .orangeText
        case .red: .redText
        case .open, .paused: .secondaryText
        }
    }
}
