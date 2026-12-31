import SwiftUI

/// Einstellungen › Benachrichtigungen › Ruhezeiten › Bei iOS-Fokus zurückhalten (plan g1, RH1b): how to add the Focus
/// filter of Tagwerk and the rule it follows. iOS offers no public link into the Focus settings, so the page only names
/// the way.
struct FocusFilterGuideView: View {
    var body: some View {
        Form {
            Section {
                step(1, "Öffne die iOS-Einstellungen und tippe auf „Fokus“.")
                step(2, "Wähle einen Fokus, zum Beispiel „Arbeiten“.")
                step(3, "Tippe unter „Fokusfilter“ auf „Filter hinzufügen“ und wähle „Tagwerk“.")
                step(4, "Schalte „Aufgaben und Deadlines zurückhalten“ ein.")
                step(5, "Optional kannst du für die Dauer des Fokus ein Fokusprofil vorwählen. Das geht auch ohne das Zurückhalten von Mitteilungen.")
            } header: {
                WrappingTextLabel(text: String(localized: "So richtest du ihn ein"), style: .headline, color: UIColor(Color.secondaryText))
            }
            Section {
                WrappingTextLabel(text: String(localized: "Bei aktivierter Option hält Tagwerk während des Fokus Mitteilungen zu Aufgaben und Deadline-Terminen zurück. Sie kommen, sobald der Fokus endet. Meldet iOS das Ende nicht, kommen sie spätestens nach 4 Stunden. Fällt dieser Zeitpunkt in die Ruhezeit, kommen sie an deren Ende. Nichts entfällt."))
            } header: {
                WrappingTextLabel(text: String(localized: "Was passiert"), style: .headline, color: UIColor(Color.secondaryText))
            }
        }
        .navigationTitle("Fokus-Filter")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: LocalizedStringResource) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(number)")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.tint)
                .frame(minWidth: 26, minHeight: 26)
                .padding(2)
                .background(Color.accentColor.opacity(0.10), in: Circle())
            WrappingTextLabel(text: String(localized: text))
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(number). \(String(localized: text))"))
    }
}
