import SwiftUI
import TagwerkCore

/// Let the history use the full line under the name. A long name or larger text moves
/// the status onto a separate line instead of squeezing either piece of information.
struct FriendRow: View {
    let data: FriendRowData
    var showsChevron = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
                FriendAvatar(thumbnail: data.thumbnail, name: data.name)
                if typeSize.isAccessibilitySize {
                    name
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            name.fixedSize()
                            Spacer(minLength: 0)
                            FriendLampBadge(level: data.level).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            name
                            FriendLampBadge(level: data.level)
                        }
                    }
                }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            if typeSize.isAccessibilitySize { FriendLampBadge(level: data.level) }
            HStack(alignment: .top, spacing: 6) {
                if data.hasBirthdayMark {
                    Image(systemName: "gift").font(.subheadline).foregroundStyle(.secondaryText).accessibilityHidden(true)
                }
                WrappingTextLabel(text: data.detailLine, style: .subheadline, color: UIColor(Color.secondaryText))
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private var name: some View {
        WrappingTextLabel(text: data.name, bold: true)
    }
}
