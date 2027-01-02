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
        Section {
            if !schedule.hasCalendarAccess {
                Text("Kalenderzugriff fehlt. Die freie Zeit ist unvollständig. Die Übergabe bleibt gesperrt.")
                    .foregroundStyle(.orangeText)
            }
            if !schedule.excludedGoalIDs.isEmpty {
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
                Text("Weiter in „Planen“ → „Tag planen“. Erst nach Bestätigung steht „Lernzeit“ im Kalender. Die Auswahl gilt heute in dieser Sitzung. Lerninhalte bleiben privat.")
            }
            .alert("Bitte prüfe den Lernplan erneut.", isPresented: $changed) {
                Button("OK") { reload() }
            }
        }
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let today = plan.days.first {
                Text("Heute: \(today.plannedMinutes) von \(today.capacityMinutes) Min. zum Lernen")
                    .font(plan.shortfallMinutes == 0 ? .headline : .body)
            }
            Text("Fehlende Lernzeit: \(plan.shortfallMinutes) Min.")
                .font(plan.shortfallMinutes > 0 || plan.days.isEmpty ? .headline : .subheadline)
                .foregroundStyle(plan.shortfallMinutes > 0 ? Color.orangeText : Color.secondaryText)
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
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("study.summary")
    }

    @ViewBuilder private func sessionRow(_ session: StudySession) -> some View {
        let goal = session.original.goal
        if let unit = goal.units.first(where: { $0.id == session.allocation.unitID }) {
            let selected = environment.planning.studyCandidates.selected[session.id] == session
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: goal.title).font(.subheadline)
                    Text(verbatim: unit.title).font(.headline)
                    Text(session.allocation.descriptionText)
                }
                .accessibilityElement(children: .combine)
                if schedule.booked.contains(session.id) {
                    Text("Bereits im Kalender")
                } else if schedule.hasCalendarAccess {
                    if selected {
                        Label("Ausgewählt · noch nicht gebucht", systemImage: "checkmark")
                            .font(.subheadline.weight(.semibold))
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
                        Text(label).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(busy)
                    .accessibilityValue(Text(verbatim: "\(goal.title), \(unit.title)"))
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
        }
    }
}

private struct StudyLoadList: View {
    let schedule: StudySchedule
    let archives: [StudyGoalArchive]

    var body: some View {
        let names = Dictionary(uniqueKeysWithValues: archives.flatMap { archive in
            archive.goal.units.map { ($0.id, "\(archive.goal.title) · \($0.title)") }
        })
        List {
            ForEach(schedule.weeklyLoads, id: \.week.start) { load in
                let week = load.week
                Section {
                    ForEach(load.days, id: \.day) { day in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(day.day.startDate(in: .tagwerk).formatted(.dateTime.weekday(.wide).day().month(.wide).year())).font(.headline)
                            Text("Lernzeit: \(day.plannedMinutes) von \(day.capacityMinutes) Min.")
                            ForEach(day.allocations, id: \.unitID) { allocation in
                                Text(verbatim: names[allocation.unitID] ?? "").fontWeight(.medium)
                                Text(allocation.descriptionText)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("study.day")
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Woche ab \(studyDate(week.start))").font(.headline)
                        Text("Lernzeit: \(week.plannedMinutes) von \(week.capacityMinutes) Min.")
                    }
                    .textCase(nil)
                    .foregroundStyle(.secondaryText)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("study.week")
                }
            }
        }
        .navigationTitle("Tages- und Wochenlast")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }
}
