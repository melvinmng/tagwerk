import SwiftUI
import TagwerkTelemetry

struct PrivacySettingsView: View {
    var body: some View {
        Form {
            NavigationLink(value: SettingsDestination.telemetry) {
                Label("Tagwerk verbessern", systemImage: "chart.bar")
            }
            PrivacyPolicyLink()
        }
        .navigationTitle("Datenschutz")
    }
}

struct PrivacyPolicyLink: View {
    @Environment(\.locale) private var locale

    var body: some View {
        let page = locale.language.languageCode?.identifier == "de" ? "de.html" : "index.html"
        if let url = URL(string: "https://melvinmng.github.io/tagwerk/privacy/\(page)") {
            Link(destination: url) { Label("Datenschutzerklärung", systemImage: "hand.raised") }
        }
    }
}

/// Draft switches never mutate either permission until the user confirms the selection.
struct TelemetryStartView: View {
    let finish: (Bool, Bool) -> Void
    @State private var customizing = false
    @State private var usage = false
    @State private var diagnostics = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Hilf mit, Tagwerk zu verbessern")
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("Deine privaten Inhalte bleiben privat. Die Telemetrie enthält keine Aufgaben- oder Kalendertexte, Notizen, ChatGPT-Inhalte, Gesundheits-, Religions- oder Finanzdaten, Namen, Kontakte oder Zugangsdaten.")
                    .accessibilityIdentifier("telemetry.start.privacy")
                Text("Mit deiner Zustimmung zählt Tagwerk, welche Funktionen du nutzt, auch wenn ein Vorgang abbricht oder scheitert. Für einzelne Vorgänge kommt die grobe Dauer hinzu. Die separate Diagnose meldet feste Fehlergruppen mit grober Dauer.")
                    .accessibilityIdentifier("telemetry.start.purposes")
                Text("Die Nutzungsstatistik zählt Aufrufe und Aktionen in Plan, Aufgaben und Filtern, Kalender, Erinnerungen, Suche, GitHub einschließlich Labels, Jira, Projekten, Fokus und Timer-Einstellungen, Wecker, Einkauf, Assistent, Einrichtung, Plugins, Einstellungen und Datensicherung. Keine Inhalte, Suchbegriffe, Labeldaten, Filterwerte, Sperrlisten, Timerwerte, Modulwahl oder Ereignisse aus Erfassen, Schlaf, Notizen, Religion oder Finanzen.")
                    .accessibilityIdentifier("telemetry.start.coverage")
                Text("Melvin Mannings eigener Tagwerk-Dienst erhält auch Version, Build, kurzlebige Sitzungskennung, Reihenfolge und grobe Zeitabstände. Tailscale verarbeitet Verbindungsdaten. Seltene Handlungen können erkennbar sein.")
                    .accessibilityIdentifier("telemetry.start.recipient")
                Text("Du entscheidest getrennt über Nutzung und Diagnose. Melvin Manning wertet deine freiwillig gesendeten Daten zusammengefasst nach Funktion, Fehlergruppe und App-Build aus, um Tagwerk zu verbessern. Für den Versand beim Wechsel in den Hintergrund entscheidest du neu. Alte Warteschlangen werden gelöscht. Keine Identifizierung, Nutzerprofile oder Werbung.")
                    .accessibilityIdentifier("telemetry.start.aggregation")
                Text("Beim Wechsel in den Hintergrund kann Tagwerk bereits erfasste Meldungen kurz weitersenden. Dabei erfasst es nichts Neues. Scheitert der Versand, versucht es Tagwerk später automatisch erneut, solange deine Freigabe gilt.")
                    .accessibilityIdentifier("telemetry.start.delivery")
                Text("Nur zur Verbesserung der App. Keine Werbung oder Nutzerprofile. Freiwillig, jederzeit unter Einstellungen › Datenschutz › Tagwerk verbessern widerrufbar. Alle Funktionen bleiben verfügbar.")
                    .accessibilityIdentifier("telemetry.start.withdrawal")
                if let origin = AppTelemetry.origin {
                    Text(verbatim: origin).font(.footnote).textSelection(.enabled)
                }
                PrivacyPolicyLink()
                TelemetryDetails(showPolicy: false)
                if customizing {
                    WrappingToggle("Nutzungsstatistik", isOn: $usage)
                        .accessibilityIdentifier("telemetry.start.usage")
                    WrappingToggle("Technische Fehlerdiagnose", isOn: $diagnostics)
                        .accessibilityIdentifier("telemetry.start.diagnostics")
                    action("Auswahl speichern") { finish(usage, diagnostics) }
                } else {
                    action("Beide erlauben") { finish(true, true) }
                    action("Auswahl anpassen") { customizing = true }
                }
                action("Nicht erlauben") { finish(false, false) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding()
        }
        .disabled(phase != .active)
        .onChange(of: phase) { _, value in
            if value == .background {
                usage = false
                diagnostics = false
            }
        }
    }

    private func action(_ label: LocalizedStringKey, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(label).frame(maxWidth: .infinity, minHeight: 44).fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.bordered)
    }
}

private struct TelemetryDetails: View {
    var showPolicy = true

    var body: some View {
        DisclosureGroup {
            WrappingTextLabel(text: String(localized: "Pro Freigabe sendet Tagwerk einzelne Ereignisse an den eigenen Dienst von Melvin Manning. Dazu gehören Version, Build, eine zufällige Sitzungskennung, Reihenfolge und Abstände in 15-Sekunden-Schritten."))
            WrappingTextLabel(text: String(localized: "Die Kennung wechselt im Hintergrund, beim Neustart, nach 15 Minuten Pause, spätestens nach einer Stunde, nach 120 Ereignissen und bei Änderungen der Freigaben. Keine Namen, Gerätekennungen, Inhalte oder Daten aus Gesundheit, Religion und Finanzen."))
            WrappingTextLabel(text: String(localized: "Die Warteschlange verfällt nach spätestens 7 Tagen. Ist die App inaktiv, entfernt sie abgelaufene Einträge beim nächsten Start vor dem Versand. Auf dem Server bleiben Ereignisse höchstens 30 Tage, Tageswerte bis zu 90 Tage und Monatswerte bis zu 24 Monate."))
            WrappingTextLabel(text: String(localized: "Ein Widerruf löscht ausstehende Daten und stoppt weitere Sendungen. Schon gesendete Daten lassen sich dir nicht zuverlässig zuordnen."))
            Text("Beispiel für die Nutzungsstatistik").font(.headline)
            Text(verbatim: #"{"build":42,"channel":"usage","events":[{"kind":"task_cancelled","offset":0,"seq":1}],"schema":2,"session":"11111111-2222-4333-8444-555555555555","version":"1.0"}"#)
                .font(.system(.caption, design: .monospaced))
            Text("Beispiel für die Fehlerdiagnose").font(.headline)
            Text(verbatim: #"{"build":42,"channel":"diagnostics","events":[{"duration":"lt1000","kind":"sync_offline","offset":0,"seq":1}],"schema":1,"session":"AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE","version":"1.0"}"#)
                .font(.system(.caption, design: .monospaced))
            if showPolicy { PrivacyPolicyLink() }
        } label: {
            WrappingTextLabel(text: String(localized: "Welche Daten werden geteilt?"))
        }
    }
}

/// Both entry points use the same full-width form. Continuing setup never changes either choice.
private struct TelemetryChoices: View {
    private let client = AppTelemetry.client

    var body: some View {
        WrappingTextLabel(text: String(localized: "Beides ist freiwillig. Alle Funktionen bleiben verfügbar. Du kannst jede Freigabe unter Einstellungen › Datenschutz › Tagwerk verbessern jederzeit widerrufen."))
        if client.available, let origin = AppTelemetry.origin {
            Text("Melvin Manning erhält über Tailscale nur die freigegebenen Meldungen. Der öffentliche HTTPS-Eingang verarbeitet Verbindungsdaten.")
            Text(verbatim: origin).font(.footnote).textSelection(.enabled)
        }
        WrappingTextLabel(text: String(localized: "Du entscheidest getrennt über Nutzung und Diagnose. Melvin Manning wertet deine freiwillig gesendeten Daten zusammengefasst nach Funktion, Fehlergruppe und App-Build aus, um Tagwerk zu verbessern. Für den Versand beim Wechsel in den Hintergrund entscheidest du neu. Alte Warteschlangen werden gelöscht. Keine Identifizierung, Nutzerprofile oder Werbung."))
        WrappingTextLabel(text: String(localized: "Beim Wechsel in den Hintergrund kann Tagwerk bereits erfasste Meldungen kurz weitersenden. Dabei erfasst es nichts Neues. Scheitert der Versand, versucht es Tagwerk später automatisch erneut, solange deine Freigabe gilt."))
        choice(client.usage, title: "Nutzungsstatistik",
               detail: "Die Nutzungsstatistik zählt Aufrufe und Aktionen in Plan, Aufgaben und Filtern, Kalender, Erinnerungen, Suche, GitHub einschließlich Labels, Jira, Projekten, Fokus und Timer-Einstellungen, Wecker, Einkauf, Assistent, Einrichtung, Plugins, Einstellungen und Datensicherung. Keine Inhalte, Suchbegriffe, Labeldaten, Filterwerte, Sperrlisten, Timerwerte, Modulwahl oder Ereignisse aus Erfassen, Schlaf, Notizen, Religion oder Finanzen.")
        choice(client.diagnostics, title: "Technische Fehlerdiagnose",
               detail: "Nur feste Fehlergruppen und grobe Laufzeiten, um Fehler ohne Absturz zu beheben. Keine Fehlermeldungen oder Protokolle.")
        if !client.available {
            WrappingTextLabel(text: String(localized: "In dieser Version sind Erfassung und Versand ausgeschaltet."),
                              color: UIColor(Color.secondaryText))
        } else if client.usage.couldNotSave || client.diagnostics.couldNotSave {
            WrappingTextLabel(text: String(localized: "Freigabe nicht gespeichert. Bitte versuche es später erneut."),
                              color: UIColor(Color.orangeText))
        }
        TelemetryDetails()
    }

    private func choice(_ lane: TelemetryLane, title: LocalizedStringResource, detail: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WrappingToggle(title, isOn: Binding(get: { lane.isEnabled }, set: { client.setEnabled(lane.channel, $0) }))
                .disabled(!client.available)
                .accessibilityIdentifier("telemetry." + lane.channel.rawValue)
            WrappingTextLabel(text: String(localized: detail), style: .subheadline, color: UIColor(Color.secondaryText))
        }
    }
}

struct TelemetrySettingsView: View {
    private let client = AppTelemetry.client

    var body: some View {
        Form {
            Section { TelemetryChoices() }
            Section {
                receipt(client.usage, title: "Nutzungsstatistik")
                receipt(client.diagnostics, title: "Technische Fehlerdiagnose")
            } header: {
                Text("Übermittelte Daten").foregroundStyle(.secondaryText)
            } footer: {
                WrappingTextLabel.footnote("Hier siehst du je Freigabe die letzte bestätigte Sendung für bis zu 15 Minuten. Beim Wechsel in den Hintergrund wird die Anzeige geleert. Apples Absturzdiagnose und TestFlight sind separat.")
            }
        }
        .navigationTitle("Tagwerk verbessern")
    }

    private func receipt(_ lane: TelemetryLane, title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text("In der Warteschlange: \(lane.pendingCount)").foregroundStyle(.secondaryText)
                .accessibilityIdentifier("telemetry.pending." + lane.channel.rawValue)
            if let body = lane.lastReceipt {
                DisclosureGroup("Letzte Sendung anzeigen") {
                    Text(verbatim: body).font(.system(.caption, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .accessibilityIdentifier("telemetry.receipt." + lane.channel.rawValue)
                }
            } else {
                Text("Noch keine bestätigte Sendung.").foregroundStyle(.secondaryText)
            }
        }
    }
}
