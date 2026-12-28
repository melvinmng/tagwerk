import SwiftUI

/// The one-time consent before the first mail summary (pattern of `MealConsentSheet`).
struct MailSummaryConsentSheet: View {
    let onAgree: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ConsentPage(title: "Mail zusammenfassen",
                    agreeTitle: "Einverstanden und zusammenfassen",
                    onAgree: onAgree, onDecline: onDecline) {
            WrappingTextLabel(text: String(localized: "Für die Zusammenfassung sendet Tagwerk Betreff, Absendername und Text der Mail an ChatGPT (OpenAI), nur wenn du auf „Mit ChatGPT zusammenfassen“ tippst. Anhänge, Adressen und Empfänger werden nie gesendet."))
            DisclosurePoint("paperplane", "**Gesendet wird** der Betreff, der Name des Absenders und der Text der Mail, höchstens 12 000 Zeichen.")
            DisclosurePoint("eye.slash", "**Nicht gesendet werden** Anhänge, E-Mail-Adressen (auch im Text), Empfänger und der Link zur Mail.")
            DisclosurePoint("hand.tap", "**Nur auf dein Tippen:** Erst mit „Mit ChatGPT zusammenfassen“ sendet Tagwerk diese Angaben an ChatGPT. Die Vorschläge übernimmst du erst, wenn du sie bestätigst.")
            ConsentFollowUpPoint()
            WrappingTextLabel.footnote("Wie OpenAI die gesendeten Daten behandelt, richtet sich nach den Einstellungen deines ChatGPT-Kontos.")
            WrappingTextLabel.footnote("Du kannst das in den Einstellungen unter „KI“ widerrufen.")
        }
    }
}
