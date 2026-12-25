import SwiftUI

/// A login is only started by the affirmative action. Declining never opens a web session.
struct PlanConsent: ViewModifier {
    @Binding var presented: Bool
    let connect: @MainActor () async -> Bool
    @AppStorage("planWelcomeShown") private var welcomed = false
    @State private var showWelcome = false

    func body(content: Content) -> some View {
        content
            .alert("Daten mit OpenAI teilen?", isPresented: $presented) {
                Button("Abbrechen", role: .cancel) {}
                Button("Zustimmen und anmelden") {
                    Task { @MainActor in
                        if await connect(), !welcomed { showWelcome = true }
                    }
                }
            } message: {
                Text("Tagwerk sendet für KI-Funktionen Nachrichten, Aufgaben, Kalenderdaten und Einkaufslisten an OpenAI. GitHub-Inhalte und Benutzernamen können dazugehören. Teile nur Daten, die du weitergeben darfst. Du kannst die Freigabe durch Abmelden beenden.")
            }
            .alert("Dein ChatGPT-Tarif", isPresented: $showWelcome) {
                Button("OK") { welcomed = true }
            } message: {
                Text("KI-Anfragen in Tagwerk nutzen deinen ChatGPT-Tarif. In den ChatGPT-Einstellungen kannst du deinen Verbrauch verwalten.")
            }
    }
}

struct PlanUsageLink: View {
    var body: some View {
        Link("ChatGPT-Tarif · Nutzung verwalten", destination: URL(string: "https://chatgpt.com/settings/usage")!)
    }
}
