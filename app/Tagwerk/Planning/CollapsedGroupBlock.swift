import SwiftUI
import TagwerkCore

/// What the group list shows of one entry.
struct CollapsedGroupRow: Identifiable, Equatable {
    let entry: DayEntry
    /// "10:00–11:00".
    let time: String
    let title: String
    /// Marks after the time ("Frei", "↻", deadline text), already prefixed with " · "; empty without marks.
    let suffix: String
    let color: Color
    /// The bell of an entry with a reminder of its own; the block itself shows none.
    var reminderMark: EventReminderMark?

    var id: String { entry.id }
}

/// A short group still has to fit on the time scale. Scale only the headline when it would be taller
/// than the whole group. Additional lines keep their preferred size, including at accessibility sizes.
struct CollapsedGroupFit {
    let pointSize: CGFloat
    let inset: CGFloat
    let slots: Int

    init(height: CGFloat, caption: UIFont) {
        let scale = min(1, max(0, height - 1) / caption.lineHeight)
        pointSize = max(10, floor(caption.pointSize * scale))
        let headline = ceil(UIFont.systemFont(ofSize: pointSize, weight: .semibold).lineHeight)
        let line = ceil(caption.lineHeight) + 1
        let available = max(0, height - headline)
        slots = Int(available / line)
        inset = min(6, floor((available - CGFloat(slots) * line) / 2))
    }
}

/// Entries that overlap and would get columns narrower than about six characters, as one block over the full width
/// (BF1c): "3 Termine · 10:00–11:00" and the titles; a tap opens the entries as a list. Neutral grey, a red bar on the
/// left when a deadline is among them, the frame of a running entry when one of them runs.
struct CollapsedGroupBlock: View {
    let count: Int
    /// "10:00–11:00".
    let timeText: String
    /// Start and end for VoiceOver ("10:00" and "11:00").
    let startText: String
    let endText: String
    let titles: [String]
    let hasDeadline: Bool
    let isRunning: Bool
    let height: CGFloat
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let fit = CollapsedGroupFit(height: height - 1, caption: .preferredFont(forTextStyle: .caption1, compatibleWith: traits))
        let shownTitles = Self.visibleTitles(titles, slots: fit.slots)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                ViewThatFits(in: .horizontal) {
                    Text("\(count) Termine · \(timeText)").fixedSize()
                    Text("\(count) Termine").lineLimit(1).minimumScaleFactor(0.75)
                }
                .font(.system(size: fit.pointSize, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Array(shownTitles.lines.enumerated()), id: \.offset) { _, title in
                    Text(title).font(.caption).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                if fit.slots == 1, shownTitles.hidden > 0, let first = titles.first {
                    HStack(spacing: 4) {
                        Text(first).lineLimit(1)
                        Text(verbatim: "+\(shownTitles.hidden - 1)").fixedSize()
                    }
                    .font(.caption)
                } else if fit.slots >= 2, shownTitles.hidden > 0 {
                    CollapsedGroupMoreLabel(hidden: shownTitles.hidden)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, fit.inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The grey fill lies on the page background, not on whatever the hour grid draws behind the block (grid lines, entries
            // that scroll under the translucent bars): the audit measures text on the translucent fill against that changing background.
            .background(Color.gray.opacity(0.24), in: RoundedRectangle(cornerRadius: 7))
            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(isRunning ? Color.gray : .clear, lineWidth: 2)
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(hasDeadline ? Color.red : Color.gray).frame(width: 3)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 7))
            }
            .contentShape(Rectangle())
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .padding(.bottom, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(count) Termine, \(startText) bis \(endText): \(titles.joined(separator: ", "))"))
        .accessibilityAddTraits(.isButton)
    }

    /// The titles that fit into `slots` lines; when not all fit, the last line says how many are left out
    /// ("+2 weitere"), so at least one title and that line are shown when there is room for two lines.
    nonisolated static func visibleTitles(_ titles: [String], slots: Int) -> (lines: [String], hidden: Int) {
        if titles.count <= slots { return (titles, 0) }
        guard slots >= 2 else { return ([], titles.count) }
        let shown = slots - 1
        return (Array(titles.prefix(shown)), titles.count - shown)
    }
}

/// The last line of a block that cannot show all titles ("+2 weitere"). It uses the primary colour like the titles: the translucent
/// tone `gridTimeText` (60 % in dark mode) measured about 5.7:1 on the block's fill and was reported by the accessibility audit
/// in the AX5 run in dark mode (the entries behind the translucent fill change the background).
struct CollapsedGroupMoreLabel: View {
    let hidden: Int

    var body: some View {
        Text("+\(hidden) weitere").font(.caption).foregroundStyle(.primary).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The entries of a collapsed group as a list in a sheet (time, title and marks per row). A row hands its entry to
/// `onOpen`, which closes this sheet first and opens the entry afterwards (no sheet over a sheet).
struct CollapsedGroupList: View {
    let rows: [CollapsedGroupRow]
    let onOpen: (DayEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows) { row in
                        Button { onOpen(row.entry) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                RoundedRectangle(cornerRadius: 2).fill(row.color).frame(width: 4)
                                VStack(alignment: .leading, spacing: 2) {
                                    WrappingTextLabel(text: row.title)
                                    WrappingRowLayout(spacing: 4) {
                                        Text(row.time + row.suffix).fixedSize(horizontal: false, vertical: true)
                                        if let mark = row.reminderMark {
                                            EventReminderMarkView(mark: mark, showsCount: true)
                                        }
                                    }
                                    .font(.caption).foregroundStyle(.secondaryText)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    WrappingTextLabel(text: String(localized: "Zum Verschieben den Eintrag öffnen."),
                                      style: .footnote, color: UIColor(Color.secondaryText))
                }
            }
            .navigationTitle("\(rows.count) Termine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { dismiss() } }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize || rows.count > 3 ? [.large] : [.medium, .large])
    }
}

/// A group the user tapped; the sheet shows its rows.
struct CollapsedGroup: Identifiable, Equatable {
    let rows: [CollapsedGroupRow]
    var id: String { rows.map(\.id).joined(separator: "|") }
}
