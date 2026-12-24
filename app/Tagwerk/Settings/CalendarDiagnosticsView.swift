import SwiftUI
import RemindersKit
import TagwerkCore

/// Why events of a calendar do or do not appear in "Planen" (next 7 days).
struct CalendarDiagnosticsView: View {
    let model: PlanningModel
    @State private var rows: [CalendarDiagnostic] = []
    #if DEBUG
    @State private var identifiers: [PlanningModel.IdentifierSample] = []
    #endif

    var body: some View {
        List {
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        AdaptiveValueRow {
                            WrappingTextLabel(text: row.title, style: .headline)
                        } value: {
                            WrappingTextLabel(text: row.isRead ? String(localized: "wird gelesen") : String(localized: "nicht ausgewählt"),
                                              style: .caption1, color: UIColor(row.isRead ? Color.greenText : Color.orangeText),
                                              compact: true, bold: true)
                        }
                        if row.isRead && row.events > 0 {
                            ProgressView(value: Double(min(row.shown, row.events)), total: Double(row.events))
                                .tint(.blue).accessibilityHidden(true)
                            if row.hiddenByMerge > 0 {
                                Label("\(row.hiddenByMerge) über andere Kalender sichtbar", systemImage: "square.on.square")
                                    .font(.subheadline)
                            }
                        }
                        WrappingTextLabel(text: details(row), style: .footnote, color: UIColor(Color.secondaryText))
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                WrappingTextLabel.footnote("Termine der nächsten 7 Tage. „Zusammengefasst“: gleicher Termin wird über die Kopie aus einem anderen Kalender gezeigt.")
            }
            #if DEBUG
            if !identifiers.isEmpty {
                Section {
                    NavigationLink {
                        identifierDetails
                    } label: {
                        Label("Termin-IDs", systemImage: "number")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("calendarDiagnostics.identifiers")
                }
            }
            #endif
        }
        .navigationTitle("Kalender-Diagnose")
        .task { reloadRows() }
        .refreshable { reloadRows() }
    }

    private func reloadRows() {
        rows = model.calendarDiagnostics()
        #if DEBUG
        identifiers = model.eventIdentifierSamples()
        #endif
    }

    #if DEBUG
    /// Debug only (plan deadline-marking, Task 1): local and server identifiers of up to five events per calendar,
    /// to compare before and after a subscription refresh. Shown on screen only, never logged; no titles.
    private var identifierDetails: some View {
        List {
            ForEach(identifiers, id: \.calendarID) { sample in
                Section {
                    ForEach(sample.events) { event in
                        VStack(alignment: .leading, spacing: 10) {
                            WrappingTextLabel(text: event.start.formatted(date: .abbreviated, time: .shortened),
                                              style: .headline)
                            identifier("id", value: event.id)
                            identifier("externalID", value: event.externalID ?? "–")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    }
                } header: {
                    WrappingTextLabel(text: sample.calendarTitle, style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
                }
            }
        }
        .navigationTitle("Termin-IDs")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }

    private func identifier(_ name: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            WrappingTextLabel(text: name, style: .caption1, color: UIColor(Color.secondaryText), bold: true)
            Text(verbatim: value)
                .font(.footnote.monospaced())
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("calendarDiagnostics." + name)
        }
    }
    #endif

    private func details(_ row: CalendarDiagnostic) -> String {
        var parts = [String(localized: "\(row.events) Termine"), String(localized: "\(row.shown) gezeigt")]
        if row.hiddenByMerge > 0 { parts.append(String(localized: "\(row.hiddenByMerge) zusammengefasst")) }
        if row.hiddenByPlaceholderDecision > 0 { parts.append(String(localized: "\(row.hiddenByPlaceholderDecision) per „Zusammenfassen“ ausgeblendet")) }
        if row.shownAsDeadline > 0 { parts.append(String(localized: "Als Deadline \(row.shownAsDeadline)")) }
        if row.isDeadlineCalendar { parts.append(String(localized: "Deadline-Kalender")) }
        parts.append(kindText(row.kind))
        return parts.joined(separator: " · ")
    }

    private func kindText(_ kind: CalendarKind) -> String {
        switch kind {
        case .subscription: String(localized: "Abo")
        case .birthday: String(localized: "Geburtstage")
        case .local: String(localized: "lokal")
        case .calDAV: "iCloud/CalDAV"
        case .exchange: "Exchange"
        case .other: String(localized: "sonstiger")
        }
    }
}
