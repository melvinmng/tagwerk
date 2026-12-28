import SwiftUI

/// The consent for the assistant to work with notes (mockup NC5b), shown by the entries in the notes (`NoteAssistantToolbarItems`)
/// while "Notizen mit ChatGPT" is off. "Einverstanden" sets the same setting as the switch under Einstellungen › KI.
/// Built like `NoteConsentSheet`. The wording has to agree with the footer of the switch and with `AIPrivacyView`.
struct NoteAssistantConsentSheet: View {
    /// Names of the folders that are never shared with ChatGPT, as the user sees them (`NoteToolAccess.privateFolderNames`).
    let privateFolderNames: [String]
    let onAgree: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ConsentPage(title: "Notizen mit ChatGPT",
                    agreeTitle: "Einverstanden",
                    onAgree: onAgree, onDecline: onDecline) {
            WrappingTextLabel(text: String(localized: "Damit der Assistent deine Notizen finden, lesen, überarbeiten, anlegen und löschen kann, sendet Tagwerk Notizen an ChatGPT (OpenAI), über das Konto, mit dem du angemeldet bist."))
            DisclosurePoint("paperplane", "**Gesendet wird:** die Titel deiner Notizen, kurze Ausschnitte zu Suchtreffern und der Text der Notizen, um die es im Gespräch geht, mit den Namen ihrer Anhänge.")
            DisclosurePoint("sparkles", "**Gilt überall beim Assistenten:** in diesem Notiz-Chat und für die Suche des Assistenten in allen anderen Gesprächen.")
            DisclosurePoint("lock", "**Nie gesendet werden:** \(NoteToolAccess.listText(privateFolderNames)), gelöschte Notizen und die Anhänge selbst.")
            DisclosurePoint("checkmark.circle", "**Nichts ändert sich ohne dich:** Jede Änderung, jede neue Notiz und jedes Löschen bestätigst du einzeln.")
            DisclosurePoint("hand.tap", "**Nur im Gespräch:** Tagwerk sendet Notizen erst auf deine Anfrage an ChatGPT. Der iCloud-Abgleich ist davon unabhängig. Der Verlauf kann Antworten enthalten, die aus deinen Notizen zitieren.")
            WrappingTextLabel.footnote("Du kannst das in den Einstellungen unter „KI“ widerrufen.")
        }
    }
}
