import SwiftUI
import TagwerkCore

struct StudyScheduleSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var busy = false
    @State private var changed = false
    let schedule: StudySchedule
    let archives: [StudyGoalArchive]
    let reload: () -> Void

    private var plan: StudyPlan { schedule.plan }

    var body: some View {
        if schedule.cardsAreCurrent(in: environment.planning) {
            sections
        } else {
            ProgressView("Lernplan wird berechnet …").task { reload() }
        }
    }

    @ViewBuilder private var sections: some View {
        Section {
            if !schedule.hasCalendarAccess {
                Text("Kalenderzugriff fehlt. Die freie Zeit ist unvollständig. Die Übergabe bleibt gesperrt.")
                    .foregroundStyle(.orangeText)
            }
            if !schedule.excludedGoalIDs.isEmpty || plan.goals.contains(where: { $0.missingCapacityDays > 0 }) {
                Text("Nicht alle Lernziele konnten berechnet werden. Die Summen sind unvollständig.")
                    .foregroundStyle(.orangeText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("study.incomplete")
            }
            if !plan.unresolvedGoalIDs.isEmpty {
                Text("Ziele ohne bestätigte Frist: \(plan.unresolvedGoalIDs.count). Ihr Bedarf ist noch offen.")
                    .foregroundStyle(.orangeText)
            }
            if !plan.goals.isEmpty {
                totals
                if !plan.weeks.isEmpty {
                    NavigationLink {
                        StudyLoadList(schedule: schedule, archives: archives)
                    } label: {
                        Text("Tages- und Wochenlast")
                    }
                    .accessibilityIdentifier("study.loads")
                }
            }
        } header: {
            Text("Lernplan")
        } footer: {
            Text("Die Schätzung nimmt schwierige Abrufe an. Nach Terminen und Wiederholungen wird Zeit für zugeordnete oder fällige Aufgaben abgezogen.")
        }
        if !schedule.sessions.isEmpty {
            Section {
                ForEach(schedule.sessions) { session in
                    sessionRow(session)
                        .groupedListRow()
                }
            } header: {
                Text("Heute lernen")
            } footer: {
                if schedule.hasCalendarAccess {
                    Text("Weiter in „Planen“ → „Tag planen“. Die Auswahl gilt für heute und nur in dieser Sitzung. Erst nach Bestätigung steht „Lernzeit“ im Kalender. Lerninhalte bleiben privat.")
                }
            }
            .alert("Bitte prüfe den Lernplan erneut.", isPresented: $changed) {
                Button("OK") { reload() }
            }
        }
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 6) {
            if schedule.tasks.missingEstimateCount > 0 {
                Text("Aufgaben ohne Schätzung: \(schedule.tasks.missingEstimateCount). Ihr Aufwand ist nicht abgezogen.")
                    .foregroundStyle(.orangeText)
            }
            if schedule.tasks.shortfallMinutes > 0 {
                Text("Ungedeckter Aufgabenaufwand: \(schedule.tasks.shortfallMinutes) Min.")
            }
            if schedule.recurringOverflowMinutes > 0 {
                Text("Überhang bei wiederkehrenden Aufgaben: \(schedule.recurringOverflowMinutes) Min.")
            }
            if plan.shortfallMinutes > 0 {
                Text("Fehlende Lernzeit: \(plan.shortfallMinutes) Min.")
                    .font(.headline)
                    .foregroundStyle(.orangeText)
            }
            if let today = plan.days.first, today.day == schedule.today {
                Text("Heute: \(today.plannedMinutes) von \(today.capacityMinutes) Min. zum Lernen")
                    .font(plan.shortfallMinutes == 0 ? .headline : .body)
            }
            if plan.shortfallMinutes == 0 {
                Text("Fehlende Lernzeit: \(plan.shortfallMinutes) Min.")
                    .foregroundStyle(.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("study.summary")
    }

    @ViewBuilder private func sessionRow(_ session: StudySession) -> some View {
        let goal = session.original.goal
        let isCardBlock = session.allocation.activity == .cards
        let unit = goal.units.first { $0.id == session.allocation.unitID }
        if let title = isCardBlock ? String(localized: "Lernkarten") : unit?.title {
            let selected = environment.planning.studyCandidates.selected[session.id] == session
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: goal.title).font(.subheadline)
                    if !isCardBlock { Text(verbatim: title).font(.headline) }
                    Text(session.allocation.descriptionText).font(isCardBlock ? .headline : .body)
                }
                .accessibilityElement(children: .combine)
                if schedule.booked.contains(session.id) {
                    Text("Bereits im Kalender")
                        .accessibilityIdentifier("study.booked")
                } else if schedule.hasCalendarAccess {
                    if selected {
                        Label("Ausgewählt · noch nicht gebucht", systemImage: "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("study.selected")
                    }
                    Button {
                        if selected {
                            if environment.dayPlanner.withdrawStudy(session.id) {
                                Task { await environment.planning.reload() }
                            }
                        } else {
                            busy = true
                            Task {
                                defer { busy = false }
                                do {
                                    try await environment.dayPlanner.selectStudy(session, using: environment.deadlineCapacity)
                                } catch { changed = true }
                            }
                        }
                    } label: {
                        let label: LocalizedStringResource = selected ? "Auswahl aufheben" : "Für Tagesplanung auswählen"
                        Text(label)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(busy)
                    .accessibilityValue(Text(verbatim: "\(goal.title), \(title)"))
                    .accessibilityIdentifier(selected ? "study.withdraw" : "study.select")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension StudyPlan.Allocation {
    var descriptionText: LocalizedStringResource {
        switch activity {
        case .preparation: "Vorbereitung: \(minutes) Min."
        case .firstRecall: "Erstes Lernen mit Abruf: \(minutes) Min."
        case .review: "Erneuter Abruf: \(minutes) Min."
        case .cards: "Lernkarten: \(minutes) Min."
        }
    }
}

private struct StudyLoadList: View {
    @Environment(AppEnvironment.self) private var environment
    let schedule: StudySchedule
    let archives: [StudyGoalArchive]

    var body: some View {
        Group {
            if schedule.cardsAreCurrent(in: environment.planning) {
                loads
            } else {
                Text("Bitte prüfe den Lernplan erneut.")
            }
        }
        .navigationTitle("Tages- und Wochenlast")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }

    private var loads: some View {
        let names = Dictionary(uniqueKeysWithValues: archives.flatMap { archive in
            archive.goal.units.map { ($0.id, "\(archive.goal.title) · \($0.title)") }
        })
        let goals = Dictionary(uniqueKeysWithValues: archives.map { ($0.id, $0.goal.title) })
        let calendar = Calendar.tagwerk
        let date = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.wide).day().month(.abbreviated).year()
        return List {
            ForEach(schedule.weeklyLoads, id: \.week.start) { load in
                let week = load.week
                Section {
                    ForEach(load.days, id: \.day) { day in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: day.day.startDate(in: calendar).formatted(date))
                                .font(.body.weight(.semibold))
                            Text("Tageslast: \(day.plannedMinutes) von \(day.capacityMinutes) Min.")
                            ForEach(day.allocations.indices, id: \.self) { index in
                                let allocation = day.allocations[index]
                                let title = allocation.activity == .cards ? goals[allocation.goalID] : names[allocation.unitID]
                                Text(verbatim: title ?? "").fontWeight(.medium)
                                Text(allocation.descriptionText)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("study.day")
                    }
                } header: {
                    let end = week.start.adding(days: 6, calendar: calendar)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Woche vom \(studyDate(week.start)) bis \(studyDate(end))")
                            .font(.headline)
                        Text("Wochensumme: \(week.plannedMinutes) von \(week.capacityMinutes) Min.")
                            .font(.subheadline)
                    }
                    .textCase(nil)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("study.week")
                }
            }
        }
    }
}
