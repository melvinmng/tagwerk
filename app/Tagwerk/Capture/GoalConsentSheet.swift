import SwiftUI

/// The one-time consent for the goal planning with ChatGPT (decision PV1b, mockup PV1b). It has its own purpose, its own promise and its
/// own switch; the promises of the meal and note sheets ("Nicht gesendet werden Daten aus Health, deine Ziele …") stay literally true,
/// because this consent covers only the chat "Ziele planen" and only the data package the user selects before every conversation.
struct GoalConsentSheet: View {
    let onAgree: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ConsentPage(title: "Ziele mit ChatGPT planen",
                    agreeTitle: "Einverstanden und weiter",
                    onAgree: onAgree, onDecline: onDecline, agreeID: AccessibilityID.GoalPlanning.consentAgree) {
            WrappingTextLabel(text: String(localized: "Zum Planen deiner Ziele sendet Tagwerk Angaben über deinen Körper und deine Ernährung an ChatGPT (OpenAI), über das Konto, mit dem du angemeldet bist."))
            DisclosurePoint("paperplane", "**Gesendet werden** nur die Angaben, die du vor jedem Gespräch auswählst: Größe, Alter, Geschlecht, Gewicht, Durchschnittswerte der letzten Wochen und deine geltenden Ziele. Durchschnittswerte enthalten auch Einträge anderer Apps aus Health, wenn du sie mitzählen lässt.")
            DisclosurePoint("heart.slash", "**Nicht gesendet werden** einzelne Mahlzeiten, Fotos, Notizen, Aufgaben und Termine.")
            DisclosurePoint("hand.tap", "**Nur auf dein Tippen:** Erst mit „Ziele planen“ sendet Tagwerk deine Auswahl an ChatGPT.")
            DisclosurePoint("cross.case", "**Keine medizinische Beratung:** Vorschläge sind Schätzungen. Bei Erkrankungen, Schwangerschaft oder Essstörungen sprich mit einer Ärztin oder einem Arzt.")
            WrappingTextLabel.footnote("Wie OpenAI die gesendeten Daten behandelt, richtet sich nach den Einstellungen deines ChatGPT-Kontos.")
            WrappingTextLabel.footnote("Du kannst das in den Einstellungen unter „Erfassen“ widerrufen. Ein Widerruf beendet auch ein laufendes Gespräch.")
        }
    }
}
