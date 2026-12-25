import SwiftUI
import TagwerkCore

/// The height of an appointment is fixed by the time scale. Use whole lines only, with the time
/// beside the title if a second line would extend into the next appointment.
struct TimelineEntryFit: Equatable {
    let titleLines: Int
    let verticalInset: CGFloat
    var inline: Bool { titleLines == 0 }

    /// Match the visible text's scale limit. A tall, narrow appointment has room for both
    /// ends of the interval on separate lines, including any AM/PM markers.
    static func visibleDetail(_ detail: String, suffix: String, start: String?, width: CGFloat,
                              font: UIFont, canWrap: Bool = false, remainingMinutes: Int? = nil) -> String {
        func fits(_ text: String, scale: CGFloat = 1) -> Bool {
            ceil((text as NSString).size(withAttributes: [.font: font]).width * scale) + 1 <= width
        }
        if !suffix.isEmpty && fits(detail + suffix) { return detail + suffix }
        guard !fits(detail, scale: 0.9) else { return detail }
        // In overlap columns the number matters more than the running status.
        // Leave the full status in the spoken label.
        if let remainingMinutes {
            let duration = CapacityText.duration(remainingMinutes)
            let compact = String(localized: "noch \(duration)")
            return fits(compact, scale: 0.9) ? compact : duration
        }
        guard let start else { return detail }
        let prefix = start + "–"
        if canWrap && detail.hasPrefix(prefix) {
            let end = String(detail.dropFirst(prefix.count))
            if !end.isEmpty && fits(prefix) && fits(end) { return prefix + "\n" + end }
        }
        return start
    }

    /// The grid cannot grow with the text. Leave room for the title, both insets and line spacing.
    func fitsSecondTimeLine(height: CGFloat, titleLine: CGFloat, detailLine: CGFloat) -> Bool {
        guard !inline else { return false }
        let used = 2 * verticalInset + CGFloat(titleLines) * ceil(titleLine) + 1
        return used + 2 * ceil(detailLine) + 2 <= height
    }

    /// Two narrow columns can have ample height for the calendar names. Reserve
    /// the title and the complete time first, including a wrapped end time.
    func sourceLines(height: CGFloat, titleLine: CGFloat, detailLine: CGFloat, timeLines: Int) -> Int {
        guard !inline else { return 0 }
        let line = ceil(detailLine) + 1
        let used = 2 * verticalInset + CGFloat(titleLines) * ceil(titleLine) + CGFloat(timeLines) * line
        return min(3, max(0, Int(floor((height - used - 1) / line))))
    }

    /// Keep a full-width title in an hour slot even with the largest text setting. A modest
    /// adjustment makes room for a readable time below. Short appointments stay on one line.
    static func titleFont(height: CGFloat, preferred: UIFont) -> UIFont {
        guard height >= TimelineGridMetrics.hourHeight - 1 else { return preferred }
        let available = height - ceil(UIFont.systemFont(ofSize: 14).lineHeight) - 3
        guard ceil(preferred.lineHeight) > available else { return preferred }
        return fittingFont(preferred, weight: .semibold, minimum: preferred.pointSize * 0.85, available: available)
    }

    /// On a one-hour block at accessibility sizes a large title and a smaller time often
    /// fit on two lines, even though two full-size lines would overlap the next event.
    static func detailFont(height: CGFloat, titleLine: CGFloat, preferred: UIFont) -> UIFont {
        fittingFont(preferred, weight: .regular, minimum: 14, available: height - ceil(titleLine) - 3)
    }

    /// Line height is not proportional to point size. In particular, scaling the preferred
    /// caption can predict 13 pt even when the real 14 pt time label fits exactly.
    private static func fittingFont(_ preferred: UIFont, weight: UIFont.Weight, minimum: CGFloat, available: CGFloat) -> UIFont {
        guard ceil(preferred.lineHeight) > available, preferred.pointSize > minimum else { return preferred }
        let smallest = UIFont.systemFont(ofSize: minimum, weight: weight)
        guard ceil(smallest.lineHeight) <= available else { return preferred }
        var result = smallest
        var low = Int(floor(minimum)) + 1
        var high = Int(floor(preferred.pointSize))
        while low <= high {
            let size = (low + high) / 2
            let font = UIFont.systemFont(ofSize: CGFloat(size), weight: weight)
            if ceil(font.lineHeight) <= available {
                result = font
                low = size + 1
            } else {
                high = size - 1
            }
        }
        return result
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
    let source: String?
    let suffix: String
    let spokenDetail: String
    let startTime: String?
    let remainingMinutes: Int?
    let height: CGFloat
    let width: CGFloat

    private var sourceSuffix: String { source.map { " · " + $0 } ?? "" }
    private var spokenTime: String { spokenDetail + sourceSuffix }

    var body: some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let preferredTitle = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let caption = TimelineEntryFit.titleFont(height: height, preferred: preferredTitle)
        let preferred = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        let small = TimelineEntryFit.detailFont(height: height, titleLine: caption.lineHeight, preferred: preferred)
        let fit = TimelineEntryFit(height: height, titleLine: caption.lineHeight, detailLine: small.lineHeight)
        let trailing: CGFloat = width < 100 ? 3 : 6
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
                    let canWrap = fit.fitsSecondTimeLine(height: height, titleLine: caption.lineHeight, detailLine: small.lineHeight)
                    let extras = canWrap ? suffix : sourceSuffix + suffix
                    let time = TimelineEntryFit.visibleDetail(detail, suffix: extras, start: startTime,
                                                             width: width - 6 - trailing, font: small,
                                                             canWrap: canWrap, remainingMinutes: remainingMinutes)
                    Text(time)
                        .font(.system(size: small.pointSize)).foregroundStyle(.gridTimeText)
                        .lineLimit(time.contains("\n") ? 2 : 1)
                        .minimumScaleFactor(0.9)
                        .accessibilityLabel(spokenTime)
                    if let source, canWrap {
                        let lines = fit.sourceLines(height: height, titleLine: caption.lineHeight,
                                                    detailLine: small.lineHeight, timeLines: time.contains("\n") ? 2 : 1)
                        if lines > 0 {
                            Text(source).font(.system(size: small.pointSize, weight: .medium))
                                .lineLimit(lines).minimumScaleFactor(0.9)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .padding(.vertical, fit.verticalInset)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, trailing)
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
        let visible = TimelineEntryFit.visibleDetail(detail, suffix: sourceSuffix + suffix, start: startTime,
                                                      width: timeWidth, font: font, remainingMinutes: remainingMinutes)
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
        .accessibilityLabel([title, mark.map(EventReminderMarkText.text), spokenTime].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    @ViewBuilder private var selection: some View {
        if picked { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).layoutPriority(1) }
    }

    @ViewBuilder private var bell: some View {
        if let mark { EventReminderMarkView(mark: mark).layoutPriority(2) }
    }
}
