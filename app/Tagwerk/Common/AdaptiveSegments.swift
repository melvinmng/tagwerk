import SwiftUI

/// The system segmented picker keeps a small, single-line font even at accessibility sizes.
/// Retain one-tap selection and the selected trait when the choices need larger labels.
struct AdaptiveSegments<Option: Hashable>: View {
    let title: LocalizedStringResource
    @Binding var selection: Option
    let options: [Option]
    var pinned = false
    /// Use the labelled buttons even at standard sizes when the native picker would truncate.
    var compact = false
    let label: (Option) -> Text
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize || compact {
            let layout = pinned ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(ActionGridLayout(gap: 6))
            layout {
                ForEach(options, id: \.self) { option in
                    choice(option)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(title))
        } else {
            Picker(selection: $selection) {
                ForEach(options, id: \.self) { option in label(option).tag(option) }
            } label: { Text(title) }
            .pickerStyle(.segmented)
        }
    }

    private func choice(_ option: Option) -> some View {
        let selected = option == selection
        let maximumSize: DynamicTypeSize = pinned ? .xxxLarge : .accessibility5
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            if !selected { selection = option }
        } label: {
            label(option)
                .font((compact ? Font.footnote : .subheadline).weight(selected ? .bold : .medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(pinned ? 1 : nil)
                .minimumScaleFactor(pinned ? 0.75 : 1)
                .dynamicTypeSize(...(compact ? DynamicTypeSize.large : maximumSize))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, pinned ? 2 : 8)
                .padding(.vertical, 5)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                .background(selected ? Color.accentColor.opacity(0.17) : Color.primary.opacity(0.055), in: shape)
                .overlay {
                    if selected { shape.strokeBorder(Color.accentColor, lineWidth: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { label(option) }
    }
}
