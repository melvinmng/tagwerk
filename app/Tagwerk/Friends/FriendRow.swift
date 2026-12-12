import SwiftUI
import TagwerkCore

/// One person in the list: picture or initials, name, the second line and the mark of the lamp. At the accessibility text sizes the
/// mark moves under the name and the second line may take as many lines as it needs.
struct FriendRow: View {
    let data: FriendRowData
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            FriendAvatar(thumbnail: data.thumbnail, name: data.name)
            VStack(alignment: .leading, spacing: 4) {
                Text(data.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(data.detailLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                if typeSize.isAccessibilitySize { FriendLampBadge(level: data.level) }
            }
            Spacer(minLength: 8)
            if !typeSize.isAccessibilitySize { FriendLampBadge(level: data.level) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}
