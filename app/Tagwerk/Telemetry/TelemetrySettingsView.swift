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
        WrappingTextLabel(text: String(localized: "Beides ist freiwillig. Alle Funktionen bleiben verfügbar. Du kannst jede Freigabe unter Einstellungen › Datenschutz › Tagwerk verbessern jederzeit widerrufen."))
        choice(client.usage, title: "Nutzungsstatistik",
               detail: "Wie oft Planung, Vorschläge, Aufgaben, Kalender und Synchronisierung gelingen oder abgebrochen werden und wie lange Vorgänge ungefähr dauern.")
        choice(client.diagnostics, title: "Technische Fehlerdiagnose",
               detail: "Nur feste Fehlergruppen und grobe Laufzeiten, um Fehler ohne Absturz zu beheben. Keine Fehlermeldungen oder Protokolle.")
        if !client.available {
            WrappingTextLabel(text: String(localized: "In dieser Version sind Erfassung und Versand ausgeschaltet."),
                              color: UIColor(Color.secondaryText))
        } else if client.usage.couldNotSave || client.diagnostics.couldNotSave {
            WrappingTextLabel(text: String(localized: "Freigabe nicht gespeichert. Bitte versuche es später erneut."),
                              color: UIColor(Color.orangeText))
        }
        DisclosureGroup("Welche Daten werden geteilt?") {
            WrappingTextLabel(text: String(localized: "Pro Freigabe sendet Tagwerk einzelne Ereignisse an den eigenen Dienst von Melvin Manning. Dazu gehören Version, Build, eine zufällige Sitzungskennung, Reihenfolge und Abstände in 15-Sekunden-Schritten."))
            WrappingTextLabel(text: String(localized: "Die Kennung wechselt im Hintergrund, beim Neustart, nach 15 Minuten Pause, spätestens nach einer Stunde, nach 120 Ereignissen und bei Änderungen der Freigaben. Keine Namen, Gerätekennungen, Inhalte oder Daten aus Gesundheit, Religion und Finanzen."))
            WrappingTextLabel(text: String(localized: "Die Warteschlange verfällt nach spätestens 7 Tagen. Ist die App inaktiv, entfernt sie abgelaufene Einträge beim nächsten Start vor dem Versand. Auf dem Server bleiben Ereignisse höchstens 30 Tage, Tageswerte bis zu 90 Tage und Monatswerte bis zu 24 Monate."))
            WrappingTextLabel(text: String(localized: "Ein Widerruf löscht ausstehende Daten und stoppt weitere Sendungen. Schon gesendete Daten lassen sich dir nicht zuverlässig zuordnen. In kleinen Testgruppen können einzelne Handlungen erkennbar sein. Deshalb bleiben Auswertungen dort gesperrt."))
            PrivacyPolicyLink()
        }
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
            TelemetryChoices()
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
