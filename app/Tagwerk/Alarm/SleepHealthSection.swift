import HealthBridge
import SwiftUI

struct SleepHealthSection: View {
    let sync: SleepHealthSync
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section {
            WrappingToggle("Schlaf aus Health lesen", isOn: binding(.read))
                .accessibilityIdentifier("sleep.health.read")
            WrappingTextLabel.footnote("Der Wochenrückblick zeigt auch Schlafphasen der Apple Watch. Health-Daten bleiben nur in der Ansicht.")
            WrappingToggle("Neue Bettzeiten in Health sichern", isOn: binding(.write))
                .accessibilityIdentifier("sleep.health.write")
            WrappingTextLabel.footnote("Nur hier beendete Timer samt lokalen Änderungen und Löschungen. Importierte Zeiten bleiben ausgenommen. Beim Ausschalten bleiben bisherige Einträge in Health.")
            if sync.requestFailed {
                WrappingTextLabel.footnote("Health konnte die Anfrage nicht abschließen. Versuche es erneut.")
            }
            if sync.writeDenied {
                WrappingTextLabel.footnote("Schreibzugriff fehlt. Prüfe in Health die Freigabe für Schlaf und schalte das Sichern erneut ein.")
            } else if sync.writeFailed {
                WrappingTextLabel.footnote("Health konnte die Bettzeiten nicht aktualisieren.")
                Button("Erneut versuchen") { Task { await sync.flush() } }
            }
        } header: {
            Text("Apple Health")
        }
        .disabled(sync.requesting != nil)
        .task(id: phase) { if phase == .active { await sync.refreshWriteAccess() } }
    }

    private func binding(_ permission: SleepPermission) -> Binding<Bool> {
        Binding(get: { permission == .read ? sync.reads : sync.writes }, set: { enabled in
            if enabled { Task { await sync.enable(permission) } }
            else { sync.disable(permission) }
        })
    }
}
