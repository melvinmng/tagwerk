import SwiftUI
import TagwerkCore

/// The collection: one brick per focus session of a minute or more, stacked per weekday and grouped by week (FO8c).
/// The height of a brick follows its stage, a dashed outline marks a session that ended early. Drawn with shapes only.
struct FocusCollectionView: View {
    @Environment(AppEnvironment.self) private var environment
    @ScaledMetric(relativeTo: .body) private var columnHeight = 150.0

    @State private var selectedWeek: Date?
    @State private var selectedDay = 0

    private var weeks: [FocusCollectionWeek] {
        let sessions = environment.focusStore.finishedSessions().compactMap { record -> (endedAt: Date, piece: FocusRewardPiece, focusedSeconds: Int)? in
            guard let piece = record.piece else { return nil }
            return (record.endedAt ?? record.start, piece, record.focusedSeconds)
        }
        return FocusCollection.weeks(sessions: sessions, calendar: .tagwerk)
    }

    var body: some View {
        let weeks = weeks
        List {
            if weeks.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .bottom) {
                        ForEach([1, 10, 25, 50, 90], id: \.self) { minutes in
                            VStack {
                                RoundedRectangle(cornerRadius: 6).fill(Color.mint)
                                    .frame(height: 12 + CGFloat(minutes))
                                Text(String(minutes)).font(.caption)
                            }
                        }
                    }
                    Text("Beispiele in Minuten").font(.caption)
                    Text("Dein erster Baustein").font(.title2.bold())
                    Text("Jede Fokus-Sitzung ab einer Minute ergibt einen Baustein.")
                }.padding().foregroundStyle(.white).listRowBackground(Daylight.night)
            }
            if !weeks.isEmpty {
                DisclosureGroup {
                    Text("Höhe nach Dauer (1, 10, 25, 50, 90 min) · gestrichelt: vorzeitig beendet")
                } label: {
                    Text("■ Fokus · ⬚ Vorzeitig beendet").font(.subheadline)
                }
            }
            ForEach(weeks) { week in
                Section {
                    weekView(week)
                        .padding(.vertical, 4)
                    if selectedWeek == week.start {
                        let bricks = week.days[selectedDay]
                        let name = FocusTimerText.weekdayNames(calendar: .tagwerk).long[selectedDay]
                        VStack(alignment: .leading, spacing: 5) {
                            Text(FocusTimerText.dayAccessibility(weekday: name, bricks: bricks)).font(.headline)
                            if bricks.count > 1 {
                                Text(bricks.map { IntakeFormat.spokenDuration(minutes: $0.focusedMinutes) }.joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(.secondaryText)
                            }
                        }
                    }
                } header: {
                    Text(FocusTimerText.weekHeader(start: week.start, focusedMinutes: week.focusedMinutes))
                } footer: {
                    Text(FocusTimerText.collectionSummary(week.summary))
                }
            }
        }
        .navigationTitle("Sammlung")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func weekView(_ week: FocusCollectionWeek) -> some View {
        let names = FocusTimerText.weekdayNames(calendar: .tagwerk)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<7, id: \.self) { index in
                let selected = selectedWeek == week.start && selectedDay == index
                Button {
                    selectedDay = index
                    selectedWeek = selected ? nil : week.start
                } label: {
                    VStack(spacing: 6) {
                        stack(of: week.days[index])
                        Text(names.short[index])
                            .font(.caption2)
                            .foregroundStyle(.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .background(Color.accentColor.opacity(selected ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityLabel(FocusTimerText.dayAccessibility(weekday: names.long[index], bricks: week.days[index]))
            }
        }
    }

    private func stack(of bricks: [FocusBrick]) -> some View {
        let heights = FocusCollection.heights(of: bricks, available: columnHeight)
        return VStack(spacing: FocusCollection.brickSpacing) {
            Spacer(minLength: 0)
            // The newest brick sits on top, the first of the day at the bottom.
            ForEach(Array(bricks.enumerated()).reversed(), id: \.offset) { index, brick in
                BrickShape(isEndedEarly: brick.piece.isEndedEarly)
                    .frame(height: heights[index])
            }
        }
        .frame(height: columnHeight)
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
