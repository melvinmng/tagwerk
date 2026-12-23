import SwiftUI
import TagwerkCore

/// The height of an appointment is fixed by the time scale. Use whole lines only, with the time
/// beside the title if a second line would extend into the next appointment.
struct TimelineEntryFit: Equatable {
    let titleLines: Int
    let verticalInset: CGFloat
    var inline: Bool { titleLines == 0 }

    /// Prefer a complete time range over a truncated range with the start of a status label.
    /// A narrow column can still show the start, while VoiceOver keeps the full range.
    static func visibleDetail(_ detail: String, suffix: String, start: String?, width: CGFloat, font: UIFont) -> String {
        func fits(_ text: String) -> Bool {
            ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1 <= width
        }
        if !suffix.isEmpty && fits(detail + suffix) { return detail + suffix }
        if let start, !fits(detail) { return start }
        return detail
    }

    /// Keep a full-width title in an hour slot even with the largest text setting. A modest
    /// adjustment makes room for a readable time below. Short appointments stay on one line.
    static func titleFont(height: CGFloat, preferred: UIFont) -> UIFont {
        guard height >= TimelineGridMetrics.hourHeight - 1 else { return preferred }
        let available = height - ceil(UIFont.systemFont(ofSize: 14).lineHeight) - 3
        guard ceil(preferred.lineHeight) > available else { return preferred }
        let minimum = ceil(preferred.pointSize * 0.85)
        var size = floor(preferred.pointSize * available / preferred.lineHeight)
        while size >= minimum {
            let font = UIFont.systemFont(ofSize: size, weight: .semibold)
            if ceil(font.lineHeight) <= available { return font }
            size -= 1
        }
        return preferred
    }

    /// On a one-hour block at accessibility sizes a large title and a smaller time often
    /// fit on two lines, even though two full-size lines would overlap the next event.
    static func detailFont(height: CGFloat, titleLine: CGFloat, preferred: UIFont) -> UIFont {
        let available = height - ceil(titleLine) - 3
        guard available < ceil(preferred.lineHeight), preferred.pointSize > 14 else { return preferred }
        var size = floor(preferred.pointSize * available / preferred.lineHeight)
        while size >= 14 {
            let font = UIFont.systemFont(ofSize: size)
            if ceil(font.lineHeight) <= available { return font }
            size -= 1
        }
        // A shorter appointment needs an inline time, not a barely legible second line.
        return preferred
    }

    init(height: CGFloat, titleLine: CGFloat, detailLine: CGFloat) {
        let line = max(1, ceil(titleLine))
        let detail = ceil(detailLine) + 1
        let capacity = Int((height - detail - 2) / line)
        titleLines = min(3, max(0, capacity))
        verticalInset = titleLines == 0 ? 0 : min(6, floor((height - detail - CGFloat(titleLines) * line) / 2))
    }
}

struct TimelineEntryLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let mark: EventReminderMark?
    let picked: Bool
    let detail: String
    let suffix: String
    let spokenDetail: String
    let startTime: String?
    let height: CGFloat
    let width: CGFloat

    var body: some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let preferredTitle = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let caption = TimelineEntryFit.titleFont(height: height, preferred: preferredTitle)
        let preferred = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        let small = TimelineEntryFit.detailFont(height: height, titleLine: caption.lineHeight, preferred: preferred)
        let fit = TimelineEntryFit(height: height, titleLine: caption.lineHeight, detailLine: small.lineHeight)
        Group {
            if fit.inline {
                inline(caption: caption)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        selection
                        if caption.pointSize < preferredTitle.pointSize {
                            Text(title).lineLimit(1)
                        } else {
                            WrappingTextLabel(text: title, style: .caption1, compact: true, bold: true, lineLimit: fit.titleLines)
                        }
                        bell
                    }
                    .font(.system(size: caption.pointSize, weight: .semibold))
                    Text(TimelineEntryFit.visibleDetail(detail, suffix: suffix, start: startTime, width: width - 12, font: small))
                        .font(.system(size: small.pointSize)).foregroundStyle(.gridTimeText).lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .accessibilityLabel(spokenDetail)
                }
                .padding(.vertical, fit.verticalInset)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: fit.inline ? .leading : .topLeading)
    }

    /// Keep a full-size title where possible and reserve the reminder mark even in a narrow overlap column.
    /// The complete range and all flags stay in the spoken label regardless of the visible width.
    private func inline(caption: UIFont) -> some View {
        let size = floor(caption.pointSize * min(1, (height - 1) / caption.lineHeight))
        // Make space for a complete time range at the trailing edge even when a large title fills the line.
        let timeSize = max(10, min(size - 1, floor(width * 0.46 / 7.5)))
        let timeWidth = width * 0.46
        let font = UIFont.systemFont(ofSize: timeSize)
        let visible = TimelineEntryFit.visibleDetail(detail, suffix: suffix, start: startTime, width: timeWidth, font: font)
        let detailWidth = min(timeWidth, ceil((visible as NSString).size(withAttributes: [.font: font]).width) + 2)
        let showDetail = width >= 168
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            selection
            Text(title).lineLimit(1).minimumScaleFactor(0.9)
            bell
            if showDetail {
                Spacer(minLength: 0)
                Text(visible).font(.system(size: timeSize)).foregroundStyle(.gridTimeText)
                    .lineLimit(1).minimumScaleFactor(0.9)
                    .frame(width: detailWidth, alignment: .trailing)
                    .layoutPriority(1)
            }
        }
        .font(.system(size: size, weight: .semibold))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, mark.map(EventReminderMarkText.text), spokenDetail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    @ViewBuilder private var selection: some View {
        if picked { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).layoutPriority(1) }
    }

    @ViewBuilder private var bell: some View {
        if let mark { EventReminderMarkView(mark: mark).layoutPriority(2) }
    }
}
