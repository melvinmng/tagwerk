import SwiftUI
import TagwerkCore

/// The collection: one brick per focus session of a minute or more, stacked per weekday and grouped by week (FO8c).
/// The height of a brick follows its stage, a dashed outline marks a session that ended early. Drawn with shapes only.
struct FocusCollectionView: View {
    @Environment(AppEnvironment.self) private var environment
    private var weeks: [FocusCollectionWeek] {
        let sessions = environment.focusStore.finishedSessions().compactMap { record -> (endedAt: Date, piece: FocusRewardPiece, focusedSeconds: Int)? in
            guard let piece = record.piece else { return nil }
            return (record.endedAt ?? record.start, piece, record.focusedSeconds)
        }
        return FocusCollection.weeks(sessions: sessions, calendar: .tagwerk)
    }

    var body: some View {
        FocusCollectionList(weeks: weeks)
    }
}

/// Keep each day hit target as wide as its column. The selected day supplies the full weekday and durations.
struct FocusCollectionList: View {
    let weeks: [FocusCollectionWeek]
    @ScaledMetric(relativeTo: .body) private var scaledHeight = 150.0
    @State private var selectedWeek: Date?
    @State private var selectedDay = 0

    /// Leave room above the tallest stack without reserving a full chart for one short session.
    nonisolated static func columnHeight(days: [[FocusBrick]], maximum: CGFloat) -> CGFloat {
        let tallest = days.map { bricks in
            let heights = FocusCollection.heights(of: bricks, available: maximum)
            return heights.reduce(0, +) + Double(max(0, heights.count - 1)) * FocusCollection.brickSpacing
        }.max() ?? 0
        return min(maximum, max(52, ceil(tallest) + 8))
    }

    var body: some View {
        List {
            if weeks.isEmpty {
                firstSession
            } else {
                DisclosureGroup {
                    WrappingTextLabel(text: String(localized: "Höhe nach Dauer (1, 10, 25, 50, 90 min) · gestrichelt: vorzeitig beendet"),
                                      style: .subheadline)
                } label: {
                    WrappingRowLayout(spacing: 12) {
                        legend("Fokus", endedEarly: false)
                        legend("Vorzeitig beendet", endedEarly: true)
                    }
                    .frame(minHeight: 44)
                }
            }
            ForEach(weeks) { week in
                Section {
                    ViewThatFits(in: .horizontal) {
                        weekView(week).frame(minWidth: 7 * 44)
                        ScrollView(.horizontal) { weekView(week).frame(width: 7 * 44) }
                    }
                    .padding(.vertical, 8)
                    .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
                    if selectedWeek == week.start {
                        let bricks = week.days[selectedDay]
                        let name = FocusTimerText.weekdayNames(calendar: .tagwerk).long[selectedDay]
                        VStack(alignment: .leading, spacing: 5) {
                            WrappingTextLabel(text: FocusTimerText.dayAccessibility(weekday: name, bricks: bricks), style: .headline,
                                              identifier: "focus.collection.summary")
                                .accessibilityAddTraits(.isHeader)
                            if bricks.count > 1 {
                                ForEach(Array(bricks.enumerated()), id: \.offset) { _, brick in
                                    HStack(spacing: 8) {
                                        BrickShape(isEndedEarly: brick.piece.isEndedEarly)
                                            .frame(width: 16, height: 16)
                                            .accessibilityHidden(true)
                                        WrappingTextLabel(text: IntakeFormat.spokenDuration(minutes: brick.focusedMinutes),
                                                          style: .subheadline, compact: true)
                                        if brick.piece.isEndedEarly {
                                            WrappingTextLabel(text: String(localized: "Vorzeitig beendet"), style: .caption1,
                                                              color: UIColor(Color.secondaryText))
                                        }
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                } header: {
                    AdaptiveValueRow {
                        WrappingTextLabel(text: String(localized: "Woche ab \(week.start.formatted(.dateTime.day().month()))"),
                                          style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
                    } value: {
                        WrappingTextLabel(text: String(localized: "\(IntakeFormat.duration(minutes: week.focusedMinutes)) Fokus"),
                                          style: .subheadline, compact: true, bold: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(FocusTimerText.weekHeader(start: week.start, focusedMinutes: week.focusedMinutes))
                    .accessibilityAddTraits(.isHeader)
                } footer: {
                    Text(FocusTimerText.collectionSummary(week.summary)).foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("Sammlung")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }

    private var firstSession: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dein erster Baustein").font(.title2.bold())
            Text("Jede Fokus-Sitzung ab einer Minute ergibt einen Baustein.")
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(FocusRewardStage.allCases, id: \.rawValue) { stage in
                    VStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.mint)
                            .frame(height: FocusCollection.stageHeights[stage.rawValue - 1] * 2)
                        Text(String(stage.minimumMinutes))
                            .font(.caption.monospacedDigit())
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                }
            }
            .padding(.top, 8)
            Text("Beispiele in Minuten").font(.caption)
        }
        .padding(.vertical, 12)
        .foregroundStyle(.white)
        .listRowBackground(Daylight.night)
    }

    private func legend(_ title: LocalizedStringResource, endedEarly: Bool) -> some View {
        HStack(spacing: 6) {
            BrickShape(isEndedEarly: endedEarly)
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            WrappingTextLabel(text: String(localized: title), style: .subheadline, compact: true)
        }
    }

    private func weekView(_ week: FocusCollectionWeek) -> some View {
        let names = FocusTimerText.weekdayNames(calendar: .tagwerk)
        let height = Self.columnHeight(days: week.days, maximum: min(scaledHeight, 210))
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                let selected = selectedWeek == week.start && selectedDay == index
                Button {
                    selectedDay = index
                    selectedWeek = selected ? nil : week.start
                } label: {
                    VStack(spacing: 6) {
                        stack(of: week.days[index], columnHeight: height)
                            .padding(.horizontal, 4)
                        Text(names.short[index])
                            .font(.caption.weight(selected ? .bold : .regular))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundStyle(.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .frame(minWidth: 44, maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    .background(Color.accentColor.opacity(selected ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("focus.collection.day.\(index)")
                .accessibilityLabel(FocusTimerText.dayAccessibility(weekday: names.long[index], bricks: week.days[index]))
            }
        }
    }

    private func stack(of bricks: [FocusBrick], columnHeight: CGFloat) -> some View {
        let heights = FocusCollection.heights(of: bricks, available: columnHeight)
        return VStack(spacing: FocusCollection.brickSpacing) {
            // The newest brick sits on top, the first of the day at the bottom.
            ForEach(Array(bricks.enumerated()).reversed(), id: \.offset) { index, brick in
                BrickShape(isEndedEarly: brick.piece.isEndedEarly)
                    .frame(height: heights[index])
            }
        }
        .frame(height: columnHeight, alignment: .bottom)
    }
}

/// One brick: filled in the accent colour, or a dashed outline without fill when the session ended early.
private struct BrickShape: View {
    let isEndedEarly: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        if isEndedEarly {
            shape.strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
        } else {
            shape.fill(Color.accentColor)
        }
    }
}
