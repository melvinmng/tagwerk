import SwiftUI
import TagwerkCore

/// The collection: one brick per focus session of a minute or more, stacked per weekday and grouped by week (FO8c).
/// The height of a brick follows its stage, a dashed outline marks a session that ended early. Drawn with shapes only.
struct FocusCollectionView: View {
    @Environment(AppEnvironment.self) private var environment
    private var weeks: [FocusCollectionWeek] {
        let sessions = environment.focusStore.finishedSessions().compactMap { record -> FocusCollection.Session? in
            guard let piece = record.piece else { return nil }
            return (record.start, record.endedAt ?? record.start, record.title, piece, record.focusedSeconds)
        }
        return FocusCollection.weeks(sessionDetails: sessions, calendar: .tagwerk)
    }

    var body: some View {
        FocusCollectionList(weeks: weeks, now: environment.planning.now)
    }
}

/// Keep each day hit target as wide as its column. The selected day supplies the full weekday and durations.
struct FocusCollectionList: View {
    let weeks: [FocusCollectionWeek]
    let now: () -> Date
    @State private var period = FocusCollection.SearchPeriod.all
    @ScaledMetric(relativeTo: .body) private var scaledHeight = 150.0
    @State private var query = ""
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
        Group {
            if weeks.isEmpty {
                List { firstSession }
            } else {
                collection
                    .adaptiveListSearch(text: $query, prompt: Text("Aufgabentitel suchen"))
                    .onChange(of: query) { _, text in
                        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { period = .all }
                    }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle("Sammlung")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }

    private var collection: some View {
        List {
            let scopedWeeks = period.weeks(in: weeks, now: now(), calendar: .tagwerk)
            if let matches = FocusCollection.search(in: scopedWeeks, query: query, title: FocusTimerText.sessionTitle) {
                searchResults(matches)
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
                ForEach(weeks) { week in
                    weekSection(week)
                }
            }
        }
    }

    @ViewBuilder private func searchResults(_ matches: [FocusBrick]) -> some View {
        Picker("Zeitraum", selection: $period) {
            Text("Alle Wochen").tag(FocusCollection.SearchPeriod.all)
            Text("Diese Woche").tag(FocusCollection.SearchPeriod.thisWeek)
            Text("Letzte Woche").tag(FocusCollection.SearchPeriod.lastWeek)
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("focus.collection.search.period")
        let duration = IntakeFormat.duration(minutes: FocusCollection.totalMinutes(matches))
        WrappingTextLabel(text: String(localized: "Insgesamt \(duration) Fokus"), style: .headline,
                          identifier: "focus.collection.search.total")
            .accessibilityAddTraits(.isHeader)
        if matches.isEmpty {
            WrappingTextLabel(text: String(localized: "Keine Treffer für „\(query)“."), identifier: "focus.collection.search.empty")
        }
        ForEach(matches.indices, id: \.self) { index in
            sessionRow(matches[index], showDate: true)
                .accessibilityIdentifier("focus.collection.search.session.\(index)")
                .groupedListRow()
        }
    }

    private func weekSection(_ week: FocusCollectionWeek) -> some View {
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
                WrappingTextLabel(text: FocusTimerText.dayAccessibility(weekday: name, bricks: bricks), style: .headline,
                                  identifier: "focus.collection.summary")
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(bricks.enumerated()), id: \.offset) { index, brick in
                    sessionRow(brick)
                        .accessibilityIdentifier("focus.collection.session.\(index)")
                        .groupedListRow()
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

    private func sessionRow(_ brick: FocusBrick, showDate: Bool = false) -> some View {
        let title = FocusTimerText.sessionTitle(brick)
        let detail = FocusTimerText.sessionDetail(brick, calendar: .tagwerk, showDate: showDate)
        return HStack(alignment: .top, spacing: 8) {
            BrickShape(isEndedEarly: brick.piece.isEndedEarly)
                .frame(width: 16, height: 16)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 5) {
                WrappingTextLabel(text: title, bold: true)
                WrappingTextLabel(text: detail, style: .subheadline, color: UIColor(Color.secondaryText))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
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
