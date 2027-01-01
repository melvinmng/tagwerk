import SwiftUI
import TagwerkCore

/// The sections of the result of an event probe (design 9.3), in the order of the screen: the sentence that names the result,
/// notes, free time, deadlines, displaced entries. A section without content does not exist; "Alternativen" is added by the
/// alternatives strand below "Verdrängt". Everything that says something carries text and a symbol, never colour alone.

// MARK: Summary

struct ProbeSummarySection: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let impact: ProbeImpact
    /// The days the draft touches.
    let days: [ProbeImpact.Day]

    private var isDayOffOnly: Bool {
        !impact.hasConsequences && !days.isEmpty && days.allSatisfy { $0.notes.contains(.dayOff) }
    }

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let parts = isDayOffOnly ? [String(localized: "Kein Arbeitstag")]
            : stacked ? EventProbeText.summaryParts(impact) : [EventProbeText.summary(impact)]
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: impact.hasConsequences ? "exclamationmark.triangle.fill"
                          : isDayOffOnly ? "info.circle.fill" : "checkmark.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 22, height: 22)
                        .padding(.top, stacked ? 8 : 0)
                        .foregroundStyle(impact.hasConsequences ? Color.orangeText : isDayOffOnly ? Color.secondaryText : Color.greenText)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: parts.first ?? "", style: .headline, identifier: AccessibilityID.EventProbe.summary)
                        .accessibilityAddTraits(.isHeader)
                }
                if stacked {
                    ForEach(Array(parts.dropFirst().enumerated()), id: \.offset) { _, consequence in
                        WrappingTextLabel(text: consequence, style: .subheadline)
                    }
                }
                if let detail {
                    WrappingTextLabel(text: detail, style: .subheadline)
                        .padding(.leading, stacked ? 0 : 32)
                }
            }
        }
    }

    private var detail: String? {
        if isDayOffOnly { return String(localized: "Der Termin kostet keine Arbeitszeit. Keine Überschneidung, keine Frist betroffen.") }
        if !impact.hasConsequences { return String(localized: "Keine Frist gefährdet, nichts verdrängt, keine Überschneidung.") }
        return nil
    }
}

// MARK: Notes

struct ProbeNotesSection: View {
    let days: [ProbeImpact.Day]
    let calendar: Calendar
    let workHours: (PlanDay) -> WorkHours?

    private var lines: [String] {
        var result: [String] = []
        for day in days {
            let hours = workHours(day.day).map { EventProbeText.workHoursText($0, on: day.day, calendar: calendar) }
            for note in EventProbeText.ordered(day.notes) {
                let line = EventProbeText.note(note, on: day, workHours: hours, calendar: calendar)
                if !result.contains(line) { result.append(line) }
            }
        }
        if days.contains(where: { $0.notes.contains(.dayOff) || $0.notes.contains(.allDay) }) {
            result.append(EventProbeText.changeWorkingHoursHint)
        }
        return result
    }

    var body: some View {
        if !lines.isEmpty {
            Section {
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .top) {
                        Image(systemName: "info.circle").accessibilityHidden(true)
                        WrappingTextLabel(text: line, style: .subheadline, identifier: AccessibilityID.EventProbe.note)
                    }
                }
            }
        }
    }
}

// MARK: Free time

struct ProbeFreeTimeSection: View {
    let days: [ProbeImpact.Day]
    let calendar: Calendar

    var body: some View {
        Section {
            ForEach(days, id: \.day) { day in
                FreeTimeRow(day: day, calendar: calendar, showsDay: days.count > 1)
                    .groupedListRow()
            }
        } header: {
            Text("Freie Zeit").foregroundStyle(Color.primary)
        }
    }
}

private struct FreeTimeRow: View {
    let day: ProbeImpact.Day
    let calendar: Calendar
    let showsDay: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Side by side up to the largest standard size, one below the other with the accessibility sizes (design 9.4).
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        VStack(alignment: .leading, spacing: 6) {
            if showsDay {
                Text(EventProbeText.longDay(day.day, calendar: calendar)).font(.subheadline.weight(.semibold))
            }
            layout {
                column(String(localized: "Vorher"), day.before)
                column(String(localized: "Mit Entwurf"), day.after)
            }
            if let needed = EventProbeText.neededForDisplacedBlocks(day) {
                WrappingTextLabel(text: needed, style: .caption1, color: UIColor(Color.secondaryText))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EventProbeText.spokenFreeTime(day))
        .accessibilityIdentifier(AccessibilityID.EventProbe.freeTime)
    }

    private func column(_ caption: String, _ capacity: DayCapacity) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            WrappingTextLabel(text: caption, style: .caption1)
            WrappingTextLabel(text: EventProbeText.freeTime(capacity), style: .subheadline,
                              color: capacity.isOverbooked ? UIColor(Color.redText) : .label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Deadlines

struct ProbeDeadlinesSection: View {
    let impact: ProbeImpact
    let calendar: Calendar

    var body: some View {
        if !impact.deadlineRisks.isEmpty {
            Section {
                ForEach(impact.deadlineRisks, id: \.deadline.id) { risk in
                    RiskRow(risk: risk, calendar: calendar)
                        .groupedListRow()
                }
                WrappingTextLabel(text: EventProbeText.deadlineHelp, style: .footnote, color: UIColor(Color.secondaryText))
            } header: {
                Text("Gefährdete Fristen · \(impact.deadlineRisks.count)")
                    .foregroundStyle(Color.primary)
                    .accessibilityIdentifier(AccessibilityID.EventProbe.deadlines)
            }
        }
        if let note = EventProbeText.coverageNote(impact.coverage, calendar: calendar) {
            Section {
                Label { Text(note).font(.subheadline) } icon: {
                    Image(systemName: "calendar.badge.exclamationmark").foregroundStyle(Color.secondaryText)
                }
                .accessibilityIdentifier(AccessibilityID.EventProbe.coverageNote)
            }
        }
        if !impact.alreadyAtRisk.isEmpty {
            Section {
                ForEach(impact.alreadyAtRisk, id: \.id) { deadline in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(deadline.title).font(.subheadline)
                        Text(EventProbeText.deadlineDetail(deadline, calendar: calendar)).font(.caption).foregroundStyle(.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("War schon gefährdet").foregroundStyle(.secondaryText)
            }
        }
    }
}

private struct RiskRow: View {
    let risk: ProbeImpact.DeadlineRisk
    let calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(risk.deadline.title).font(.subheadline.weight(.semibold))
            } icon: {
                Image(systemName: "flag.fill").foregroundStyle(Color.redText)
            }
            Text(EventProbeText.deadlineDetail(risk.deadline, calendar: calendar)).font(.caption).foregroundStyle(.secondaryText)
            ForEach(Array(risk.reasons.enumerated()), id: \.offset) { _, reason in
                Text(EventProbeText.reason(reason)).font(.subheadline).foregroundStyle(Color.redText)
            }
            if let needed = EventProbeText.neededLine(risk) {
                WrappingTextLabel(text: needed, style: .caption1, color: UIColor(Color.secondaryText))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Displaced

struct ProbeDisplacedSection: View {
    let days: [ProbeImpact.Day]
    let calendar: Calendar

    private var blocks: [(day: PlanDay, block: ProbeImpact.DisplacedBlock)] {
        days.flatMap { day in day.displacedBlocks.map { (day.day, $0) } }
    }

    private var untimed: [(day: ProbeImpact.Day, task: ProbeUntimedTask)] {
        days.flatMap { day in day.newlyUnfitting.map { (day, $0) } }
    }

    private var events: [ProbeEvent] {
        days.flatMap(\.overlappedEvents)
    }

    var body: some View {
        if !blocks.isEmpty || !untimed.isEmpty {
            Section {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Label {
                            WrappingTextLabel(text: entry.block.block.title, style: .headline,
                                              identifier: AccessibilityID.EventProbe.displacedBlock)
                        } icon: {
                            Image(systemName: "rectangle.stack.fill").foregroundStyle(Color.secondaryText)
                        }
                        WrappingTextLabel(text: EventProbeText.blockTime(entry.block.block, on: entry.day, calendar: calendar),
                                          style: .caption1, color: UIColor(Color.secondaryText))
                        WrappingTextLabel(text: EventProbeText.overlap(entry.block), style: .subheadline)
                        WrappingTextLabel(text: EventProbeText.replacement(entry.block.replacement, calendar: calendar),
                                          style: .footnote, color: UIColor(Color.secondaryText))
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(Array(untimed.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Label {
                            Text(entry.task.title).font(.subheadline.weight(.semibold))
                        } icon: {
                            Image(systemName: "checklist").foregroundStyle(Color.secondaryText)
                        }
                        Text(EventProbeText.untimed(entry.task)).font(.caption).foregroundStyle(.secondaryText)
                        Text("passt nicht mehr in die freie Zeit").font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(days.filter { !$0.newlyUnfitting.isEmpty }, id: \.day) { day in
                    Text(EventProbeText.untimedTotal(day)).font(.footnote).foregroundStyle(.secondaryText)
                }
            } header: {
                Text("Verdrängt · \(blocks.count + untimed.count)")
                    .foregroundStyle(Color.primary)
                    .accessibilityIdentifier(AccessibilityID.EventProbe.displaced)
            }
        }
        if !events.isEmpty {
            Section {
                ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                    Label {
                        WrappingTextLabel(text: event.title, style: .subheadline)
                    } icon: {
                        Image(systemName: "calendar").foregroundStyle(Color.secondaryText)
                    }
                }
            } header: {
                Text("Überschneidet · \(events.count)").foregroundStyle(Color.primary)
            }
        }
    }
}
