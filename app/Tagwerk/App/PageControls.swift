import SwiftUI
import TagwerkCore

/// Give the period picker the whole first line when the arrows and a second date action crowd the title.
struct PeriodHeader<Title: View, Controls: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let title: () -> Title
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            title().frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if stacked { Spacer(minLength: 0) }
                controls()
            }
        }
    }
}

/// Back and forward arrows as one glass capsule with 44-pt targets (mockups PK2, EK1).
struct PageArrowCapsule: View {
    let backLabel: String
    let forwardLabel: String
    var canGoForward = true
    let onStep: (PageSwipe) -> Void

    var body: some View {
        HStack(spacing: 0) {
            arrow(.back, symbol: "chevron.left", label: backLabel)
            arrow(.forward, symbol: "chevron.right", label: forwardLabel)
                .disabled(!canGoForward)
        }
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func arrow(_ direction: PageSwipe, symbol: String, label: String) -> some View {
        Button { withAnimation(.snappy) { onStep(direction) } } label: {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer()
    }
}

/// "Heute" next to the arrows while another period is shown (mockups PK2, EK1).
struct PageTodayButton: View {
    let action: () -> Void

    var body: some View {
        Button("Heute") { withAnimation(.snappy) { action() } }
            .buttonStyle(.borderless)
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .accessibilityShowsLargeContentViewer()
    }
}

/// Caption above a title with ▾ (mockups PK2, EK1): one VoiceOver element that opens the month calendar.
struct PageTitleLabel: View {
    let caption: String
    let title: String
    let isCurrent: Bool
    var titleFont: Font = .title3.bold()
    /// `false` keeps the title at full size; the plan header picks a shorter text instead of shrinking it.
    var titleScales = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            periodCaption
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if titleScales {
                    // Weekly review and capture can wrap below the caption.
                    Text(title).font(titleFont)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.8)
                        .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                } else {
                    // The plan toolbar chooses a date that fits at its semantic font size.
                    // Match PlanHeaderMetrics, including the navigation bar's upper size.
                    WrappingTextLabel(text: title, style: .title3, compact: true, bold: true, lineLimit: 1)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .fixedSize()
                }
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondaryText)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
            }
        }
    }

    /// At large sizes, wrap before the week as a whole, leaving no separator or week number on its own.
    @ViewBuilder private var periodCaption: some View {
        if typeSize.isAccessibilitySize, let separator = caption.range(of: " · ", options: .backwards) {
            ViewThatFits(in: .horizontal) {
                Text(caption).fixedSize()
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(caption[..<separator.lowerBound]))
                    Text(String(caption[separator.upperBound...]))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(caption)
        } else {
            Text(caption)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.8)
                .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
        }
    }
}
