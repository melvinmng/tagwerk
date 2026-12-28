import SwiftUI

/// The one-time consent before the first meal estimate (mockup E3a, main design §7).
struct MealConsentSheet: View {
    /// What the user is about to do; the consent is the same for both, the text names the one that was tapped.
    enum Purpose { case estimate, label }

    var purpose: Purpose = .estimate
    let onAgree: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ConsentPage(title: purpose == .estimate ? "Mit ChatGPT schätzen" : "Etikett mit ChatGPT lesen",
                    agreeTitle: purpose == .estimate ? "Einverstanden und schätzen" : "Einverstanden und Etikett lesen",
                    onAgree: onAgree, onDecline: onDecline) {
            WrappingTextLabel(text: String(localized: "Zum Schätzen sendet Tagwerk deine Beschreibung und, wenn du eines aufnimmst, das Foto der Mahlzeit an ChatGPT (OpenAI), über das Konto, mit dem du angemeldet bist. Zum Lesen eines Etiketts sendet Tagwerk das Foto der Nährwerttabelle."))
            DisclosurePoint("paperplane", "**Gesendet wird** nur der Text und das Foto dieser Mahlzeit, beim Etikett nur das Foto der Nährwerttabelle. Fotos gehen verkleinert und ohne Ortsangabe raus.")
            DisclosurePoint("heart.slash", "**Nicht gesendet werden** Daten aus Health, deine Ziele und frühere Einträge.")
            DisclosurePoint("hand.tap", "**Nur auf dein Tippen:** Tagwerk sendet die Angaben erst an ChatGPT, wenn du „Schätzen“ wählst oder ein Etikett fotografierst oder auswählst.")
            ConsentFollowUpPoint()
            WrappingTextLabel.footnote("Wie OpenAI die gesendeten Daten behandelt, richtet sich nach den Einstellungen deines ChatGPT-Kontos.")
            WrappingTextLabel.footnote("Du kannst das in den Einstellungen unter „Erfassen“ widerrufen.")
        }
    }
}
