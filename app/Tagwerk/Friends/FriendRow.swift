import SwiftUI
import TagwerkCore

/// One person in the list: picture or initials, name, the second line and the mark of the lamp. At the accessibility text sizes the
/// mark moves under the name and the second line may take as many lines as it needs.
struct FriendRow: View {
    let data: FriendRowData
    /// The chevron says that the row opens a page; the suggestion in the morning start is no link.
    var showsChevron = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            FriendAvatar(thumbnail: data.thumbnail, name: data.name)
            VStack(alignment: .leading, spacing: 4) {
                Text(data.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if data.hasBirthdayMark {
                        Image(systemName: "gift").font(.subheadline).foregroundStyle(.secondaryText).accessibilityHidden(true)
                    }
                    Text(data.detailLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                if typeSize.isAccessibilitySize { FriendLampBadge(level: data.level) }
            }
            Spacer(minLength: 8)
            if !typeSize.isAccessibilitySize { FriendLampBadge(level: data.level) }
            if showsChevron { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .contentShape(Rectangle())
    }
}
