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

/// Both surfaces use the same live controls. Continuing setup never changes either choice.
struct TelemetryChoices: View {
    private let client = AppTelemetry.client

    private let inSetup: Bool

    init(inSetup: Bool = false) {
        self.inSetup = inSetup
    }

    var body: some View {
        if inSetup {
            Section {
                DisclosureGroup("Tagwerk verbessern (freiwillig)") { options }
            }
        } else {
            Section {
                options
            } header: {
                Text("Tagwerk verbessern").foregroundStyle(.secondaryText)
            }
        }
    }

    @ViewBuilder
    private var options: some View {
        Text("Beides ist freiwillig. Alle Funktionen bleiben verfügbar. Du kannst jede Freigabe unter Einstellungen › Datenschutz › Tagwerk verbessern jederzeit widerrufen.")
            .fixedSize(horizontal: false, vertical: true)
        choice(client.usage, title: "Nutzungsstatistik",
               detail: "Wie oft Planung, Vorschläge, Aufgaben, Kalender und Synchronisierung gelingen oder abgebrochen werden und wie lange Vorgänge ungefähr dauern.")
        choice(client.diagnostics, title: "Technische Fehlerdiagnose",
               detail: "Nur feste Fehlergruppen und grobe Laufzeiten, um Fehler ohne Absturz zu beheben. Keine Fehlermeldungen oder Protokolle.")
        if !client.available {
            Text("In dieser Version sind Erfassung und Versand ausgeschaltet.").foregroundStyle(.secondaryText)
        } else if client.usage.couldNotSave || client.diagnostics.couldNotSave {
            Text("Freigabe nicht gespeichert. Bitte versuche es später erneut.").foregroundStyle(.orangeText)
        }
        DisclosureGroup("Welche Daten werden geteilt?") {
            Text("Pro Freigabe sendet Tagwerk einzelne Ereignisse an den eigenen Dienst von Melvin Manning. Dazu gehören Version, Build, eine zufällige Sitzungskennung, Reihenfolge und Abstände in 15-Sekunden-Schritten.")
            Text("Die Kennung wechselt im Hintergrund, beim Neustart, nach 15 Minuten Pause, spätestens nach einer Stunde, nach 120 Ereignissen und bei Änderungen der Freigaben. Keine Namen, Gerätekennungen, Inhalte oder Daten aus Gesundheit, Religion und Finanzen.")
            Text("Die Warteschlange verfällt nach spätestens 7 Tagen. Ist die App inaktiv, entfernt sie abgelaufene Einträge beim nächsten Start vor dem Versand. Auf dem Server bleiben Ereignisse höchstens 30 Tage, Tageswerte bis zu 90 Tage und Monatswerte bis zu 24 Monate.")
            Text("Ein Widerruf löscht ausstehende Daten und stoppt weitere Sendungen. Schon gesendete Daten lassen sich dir nicht zuverlässig zuordnen. In kleinen Testgruppen können einzelne Handlungen erkennbar sein. Deshalb bleiben Auswertungen dort gesperrt.")
            PrivacyPolicyLink()
        }
    }

    private func choice(_ lane: TelemetryLane, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { lane.isEnabled }, set: { client.setEnabled(lane.channel, $0) })) {
                Text(title).fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!client.available)
            .accessibilityIdentifier("telemetry." + lane.channel.rawValue)
            Text(detail).font(.subheadline).foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct TelemetrySettingsView: View {
    private let client = AppTelemetry.client

    var body: some View {
        Form {
            TelemetryChoices()
            Section {
                receipt(client.usage, title: "Nutzungsstatistik")
                receipt(client.diagnostics, title: "Technische Fehlerdiagnose")
            } header: {
                Text("Übermittelte Daten").foregroundStyle(.secondaryText)
            } footer: {
                Text("Hier siehst du je Freigabe die letzte bestätigte Sendung für bis zu 15 Minuten. Beim Wechsel in den Hintergrund wird die Anzeige geleert. Apples Absturzdiagnose und TestFlight sind separat.")
                    .foregroundStyle(.secondaryText)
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
                }
            } else {
                Text("Noch keine bestätigte Sendung.").foregroundStyle(.secondaryText)
            }
        }
    }
}
