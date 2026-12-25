import RemindersKit
import SwiftUI
import TagwerkCore

/// "Termin eintragen?" (mockup TP2b): a sheet of its own over the probe, with the event, the target calendar and the consequences
/// in words. The button here is the only place that writes, and it asks the model to check the calendar once more before it does
/// (`EventProbeModel.confirmAccept`). There is no "Verwerfen" here: "Zurück zur Probe" closes only this sheet.
struct ProbeConfirmSheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: EventProbeModel
    let result: ProbeResult?
    let calendar: Calendar
    /// "Zurück zur Probe".
    let onBack: () -> Void
    /// "Termin eintragen" or "Trotzdem eintragen".
    let onWrite: () -> Void

    private var draft: EventDraft { model.draft }

    private var hasConsequences: Bool { result?.impact.hasConsequences ?? false }

    var body: some View {
        NavigationStack {
            Form {
                if case .failed(let message, _) = model.phase {
                    Section {
                        WrappingTextLabel(text: String(localized: "Termin nicht gesichert"), style: .headline)
                            .accessibilityAddTraits(.isHeader)
                        WrappingTextLabel(text: message)
                        Button("OK", action: onBack)
                    }
                    .onAppear {
                        AccessibilityNotification.Announcement(String(localized: "Termin nicht gesichert") + ". " + message).post()
                    }
                } else {
                    eventSection
                    calendarSection
                    if hasConsequences, let result {
                        consequencesSection(result.impact)
                    }
                    actionSection
                }
            }
            .navigationTitle("Termin eintragen?")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
        }
        // Like a swipe down: nothing is written, the probe stays as it was.
        .interactiveDismissDisabled(model.phase == .writing)
    }

    // MARK: Sections

    private var eventSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "calendar.badge.plus")
                        .foregroundStyle(Color.probeText)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    let schedule = EventScheduleText(start: draft.start, end: draft.end, allDay: draft.isAllDay, calendar: calendar)
                    WrappingTextLabel(text: draft.title, style: .headline)
                    WrappingTextLabel(text: schedule.date, style: .subheadline, color: UIColor(Color.secondaryText))
                    WrappingTextLabel(text: schedule.time, style: .subheadline, digitWeight: .medium)
                    if let place = placeText {
                        WrappingTextLabel(text: place, style: .subheadline, color: UIColor(Color.secondaryText))
                    }
                }
            }
        }
    }

    private var calendarSection: some View {
        Section {
            let calendars = model.planning.writableCalendars
            FormChoiceRow(title: "Kalender", selection: Bindable(model).draft.calendarID, options: calendars.map(\.id)) { id in
                calendars.first { $0.id == id }?.title ?? String(localized: "Keine")
            }
            .accessibilityIdentifier(AccessibilityID.EventProbe.confirmCalendar)
        } footer: {
            if result?.impact.days.contains(where: { $0.notes.contains(.isDeadline) }) == true {
                Text(EventProbeText.deadlineCalendarNote).foregroundStyle(.secondaryText)
            }
        }
    }

    private func consequencesSection(_ impact: ProbeImpact) -> some View {
        Section {
            ForEach(Array(EventProbeText.consequenceLines(impact, calendar: calendar).enumerated()), id: \.offset) { _, line in
                WrappingTextLabel(text: line, style: .subheadline)
            }
        } header: {
            Label("Das nimmst du in Kauf", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.orangeText)
        }
    }

    private var actionSection: some View {
        Section {
            VStack(spacing: 10) {
                if model.canWrite {
                    Button(action: onWrite) {
                        WrappingTextLabel(text: hasConsequences ? String(localized: "Trotzdem eintragen") : String(localized: "Termin eintragen"),
                                          style: .headline, color: .systemBackground, alignment: .center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .primaryFormAction()
                    .tint(Color.primary)
                    .foregroundStyle(Color(.systemBackground))
                    .disabled(!canWrite)
                    .accessibilityLabel(hasConsequences ? "Trotzdem eintragen" : "Termin eintragen")
                    .accessibilityIdentifier(AccessibilityID.EventProbe.confirmWrite)
                } else {
                    WrappingTextLabel(text: String(localized: "Es gibt keinen Kalender, in den Tagwerk eintragen darf."),
                                      style: .subheadline, identifier: AccessibilityID.EventProbe.noWritableCalendar)
                }
                Button(action: onBack) {
                    WrappingTextLabel(text: String(localized: "Zurück zur Probe"), style: .headline, alignment: .center)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .secondaryFormAction()
                .disabled(model.phase == .writing)
                .accessibilityIdentifier(AccessibilityID.EventProbe.confirmBack)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } footer: {
            WrappingTextLabel(text: String(localized: "Danach kannst du den Termin mit „Rückgängig“ wieder entfernen."), style: .footnote)
        }
    }

    /// The button writes only on a result that is shown: not while the model computes again or writes.
    private var canWrite: Bool {
        switch model.phase {
        case .preview, .confirming, .failed: true
        default: false
        }
    }

    // MARK: Texts

    private var placeText: String? {
        guard let place = draft.location?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty else { return nil }
        switch result?.travel {
        case .known(let minutes)?, .manual(let minutes)?: return String(localized: "\(place) · Fahrzeit \(minutes) min je Weg")
        default: return place
        }
    }
}
