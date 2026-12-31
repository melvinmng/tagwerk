import SwiftUI
import TagwerkCore

/// Shared by the list and the timeline. The background interval in the grid has no interaction of its own.
struct ExperimentDayCard: View {
    let planning: PlanningModel
    let plan: DayPlan
    @Environment(AppEnvironment.self) private var environment
    @State private var failed = false

    private var store: ExperimentStore { planning.experiments }

    var body: some View {
        if plan.day >= store.today, let experiment = store.planned(on: plan.day), let entry = experiment.entry(on: plan.day) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    ExperimentBadge(arm: entry.arm)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(experiment.plan.kind.title).font(.caption.weight(.medium)).foregroundStyle(.secondaryText)
                        Text(experiment.plan.label(entry.arm)).font(.headline)
                        if entry.omission != nil {
                            Text(experiment.dayStatus(entry, today: store.today)).foregroundStyle(.secondaryText)
                        } else {
                            guidance(experiment.plan, entry)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                if entry.omission == nil, entry.arm == .a, experiment.plan.kind == .buffer {
                    TimelineView(.everyMinute) { _ in
                        if store.canToggleRelease(id: experiment.id, on: plan.day) {
                            Button {
                                do { try store.toggleRelease(id: experiment.id, on: plan.day) } catch { failed = true }
                            } label: {
                                Text(releaseTitle(entry)).frame(minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("experiment.release")
                        }
                    }
                }
                if plan.day == store.today {
                    Divider()
                    if entry.omission != nil {
                        Button("Tag wieder aufnehmen") { update(.restore, id: experiment.id) }
                            .frame(minHeight: 44).buttonStyle(.borderless)
                            .accessibilityIdentifier("experiment.day.restore")
                    } else {
                        HStack(spacing: 8) {
                            Button { environment.routines.openEvening(plan.day) } label: {
                                Label(entry.rating == nil ? String(localized: "Zum Tagesabschluss") : String(localized: "Bewertung ansehen"),
                                      systemImage: "moon.stars")
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("experiment.evening")
                            // Once any observation exists, clearing it needs the confirmation in the evening sheet.
                            if entry.rating == nil && entry.actual == nil && entry.context == nil {
                                Menu {
                                    Button(experiment.plan.kind.cancelled) { update(.omit(.cancelled), id: experiment.id) }
                                    Button("Tag auslassen") { update(.omit(.skipped), id: experiment.id) }
                                } label: {
                                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("Tag auslassen")
                                .accessibilityIdentifier("experiment.day.omit")
                            }
                        }
                    }
                }
            }
            .font(.subheadline)
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .alert(ExperimentText.saveError, isPresented: $failed) { Button("OK", role: .cancel) {} }
        }
    }

    private func update(_ entry: ExperimentEntry, id: UUID) {
        do { try store.record(entry, id: id, on: plan.day) } catch { failed = true }
    }

    private func releaseTitle(_ entry: ExperimentDay) -> String {
        if entry.released { return String(localized: "Wieder frei halten") }
        return plan.day == planning.today ? String(localized: "Heute freigeben") : String(localized: "Für diesen Tag freigeben")
    }

    @ViewBuilder
    private func guidance(_ setup: ExperimentPlan, _ entry: ExperimentDay) -> some View {
        if setup.kind == .buffer {
            let time = setup.timeWindow(calendar: planning.calendar)
            if entry.arm == .b {
                Text("\(time) · Eine spontane Pause ist erlaubt.").foregroundStyle(.secondaryText)
            } else if entry.released {
                Text("\(time) · Freigegeben. Die Zuordnung zu A bleibt.").foregroundStyle(.secondaryText)
            } else if plan.day < planning.today {
                Text(time).foregroundStyle(.secondaryText)
            } else if store.buffer(on: plan.day) == nil {
                Text("Durch die Zeitumstellung kann Tagwerk diesen Puffer nicht frei halten.").foregroundStyle(.orangeText)
            } else if planning.experimentConflict(in: plan) == true {
                Label("\(time) · Puffer unterbrochen. Bestehende Einträge haben Vorrang.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orangeText)
            } else {
                Text("\(time) · Nur für „Tag planen“ frei gehalten.").foregroundStyle(.secondaryText)
            }
        } else {
            if setup.kind == .custom { Text(setup.question).foregroundStyle(.secondaryText) }
            Text(setup.eligibility).foregroundStyle(.secondaryText)
        }
    }
}

/// The routine is always optional. The same controls handle a correction from the experiment's pair list.
struct ExperimentEntrySection: View {
    let planning: PlanningModel
    let experiment: PersonalExperiment
    let entry: ExperimentDay
    @State private var failed = false
    @State private var pendingOmission: ExperimentOmission?

    private var setup: ExperimentPlan { experiment.plan }
    private var store: ExperimentStore { planning.experiments }

    var body: some View {
        Section {
            plannedVariant
            if entry.omission != nil {
                Text(experiment.dayStatus(entry, today: store.today)).foregroundStyle(.secondaryText)
                Button("Tag wieder aufnehmen") { record(.restore) }
                    .accessibilityIdentifier("experiment.restore")
            } else {
                rating
                actual
                contextMenu
                Menu {
                    Button("Tag auslassen") { requestOmission(.skipped) }
                    Button(setup.kind.cancelled) { requestOmission(.cancelled) }
                } label: {
                    Label("Tag auslassen …", systemImage: "minus.circle")
                }
                .accessibilityIdentifier("experiment.omit")
                .confirmationDialog("Einträge für diesen Tag entfernen?", isPresented: Binding(
                    get: { pendingOmission != nil }, set: { if !$0 { pendingOmission = nil } }
                ), titleVisibility: .visible, presenting: pendingOmission) { reason in
                    Button("Einträge entfernen", role: .destructive) { record(.omit(reason)) }
                    Button("Abbrechen", role: .cancel) {}
                } message: { _ in
                    Text("Der Tag bleibt im ursprünglichen Paar. Bewertung und weitere Angaben für diesen Tag werden gelöscht.")
                }
            }
        } header: {
            Text("Experiment · \(setup.kind.title)").foregroundStyle(.secondaryText)
        } footer: {
            Text("Freiwillig. Ein Tipp speichert sofort, ein weiterer entfernt die Auswahl. Fehlende Bewertungen bleiben leer.")
                .foregroundStyle(.secondaryText)
        }
        .alert(ExperimentText.saveError, isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private var plannedVariant: some View {
        let arm = entry.arm == .a ? "A" : "B"
        let heading = String(localized: "Geplante Variante")
        let label = setup.label(entry.arm)
        return HStack(alignment: .top, spacing: 10) {
            ExperimentBadge(arm: entry.arm)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: heading)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondaryText)
                Text(verbatim: label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(heading): \(arm), \(label)"))
        .accessibilityIdentifier("experiment.planned")
    }

    private var rating: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(setup.metric).font(.headline).fixedSize(horizontal: false, vertical: true)
            WrappingRowLayout(spacing: 8) {
                ForEach(1...5, id: \.self) { score in
                    let selected = entry.rating == score
                    Button { record(.rating(score)) } label: {
                        Text(verbatim: String(score)).font(.body.bold())
                            .frame(minWidth: 44, minHeight: 44)
                            .background(selected ? Color.accentColor.opacity(0.20) : Color(.tertiarySystemFill), in: Circle())
                            .overlay { if selected { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ratingLabel(score))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("experiment.rating.\(score)")
                }
            }
            WrappingRowLayout(spacing: 12) {
                Text(verbatim: "1 · \(setup.low)")
                Text(verbatim: "5 · \(setup.high)")
            }
            .font(.footnote).foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 4)
    }

    private func ratingLabel(_ score: Int) -> String {
        let scale = String(localized: "\(score) von 5")
        if score == 1 { return "\(scale), \(setup.low)" }
        if score == 5 { return "\(scale), \(setup.high)" }
        return scale
    }

    private var actual: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(setup.kind.actualQuestion).fixedSize(horizontal: false, vertical: true)
            if setup.kind == .custom {
                Text(verbatim: "A · \(setup.a)\nB · \(setup.b)").font(.footnote).foregroundStyle(.secondaryText)
            }
            WrappingRowLayout(spacing: 8) {
                ForEach(ExperimentActual.allCases, id: \.self) { choice in
                    let selected = entry.actual == choice
                    Button { record(.actual(choice)) } label: {
                        HStack(spacing: 5) {
                            if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                            Text(setup.kind.answer(choice, calendar: planning.calendar))
                        }
                        .font(.subheadline.weight(.medium)).padding(.horizontal, 12)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(selected ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemFill), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("experiment.actual.\(choice.rawValue)")
                }
            }
        }
    }

    private var contextMenu: some View {
        Menu {
            ForEach(ExperimentContext.allCases, id: \.self) { context in
                Button { record(.context(context)) } label: {
                    if entry.context == context {
                        Label(context.title, systemImage: "checkmark")
                    } else {
                        Text(context.title)
                    }
                }
            }
            if let context = entry.context { Button("Markierung entfernen") { record(.context(context)) } }
        } label: {
            LabeledContent("Besonderheit", value: entry.context?.title ?? String(localized: "Optional"))
        }
        .accessibilityIdentifier("experiment.context")
    }

    private func requestOmission(_ reason: ExperimentOmission) {
        if entry.rating != nil || entry.actual != nil || entry.context != nil {
            pendingOmission = reason
        } else {
            record(.omit(reason))
        }
    }

    private func record(_ value: ExperimentEntry) {
        let shown = planning.days.first { $0.day == entry.day }
        let conflict = shown.flatMap { planning.experimentConflict(in: $0) }
        do {
            try store.record(value, id: experiment.id, on: entry.day, conflict: conflict)
        } catch {
            failed = true
        }
    }
}
