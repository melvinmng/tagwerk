import SwiftUI

/// Conflict card (mockup 2A): what changed at the source, where it overlaps with the user's edits,
/// and what each button does.
struct ConflictBanner: View {
    let sourceName: String
    let changes: [ConflictChange]
    let onReload: () -> Void
    let onSaveAnyway: () -> Void
    @AccessibilityFocusState private var headerFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auf \(sourceName) geändert").font(.headline)
                    Text(changes.isEmpty ? String(localized: "Seit dem Öffnen wurde die Aufgabe geändert.")
                                         : String(localized: "Seit dem Öffnen wurden \(changes.count) Felder geändert."))
                        .font(.subheadline).foregroundStyle(.secondaryText)
                }
            } icon: {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.orange)
            }
            .accessibilityFocused($headerFocused)

            ForEach(changes) { change in
                VStack(alignment: .leading, spacing: 2) {
                    if let mine = change.mine {
                        Label(change.field, systemImage: "exclamationmark.triangle").font(.headline)
                        Text(sourceName).font(.caption).foregroundStyle(.secondaryText)
                        Text(change.after)
                        Text("Dein Entwurf").font(.caption).foregroundStyle(.secondaryText)
                        Text(mine).bold()
                        DisclosureGroup("Ursprünglicher Wert") { Text(change.before) }
                    } else {
                        LabeledContent(change.field, value: change.after)
                        Text(change.before).strikethrough().foregroundStyle(.secondaryText)
                    }
                }
                .font(.subheadline)
                .accessibilityElement(children: .contain)
            }

            if changes.contains(where: { $0.mine != nil }) {
                Label("Deine Werte ersetzen die markierten Felder auf \(sourceName).", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orangeText).font(.subheadline)
                Button("Meine Werte übernehmen", action: onSaveAnyway).buttonStyle(.bordered)
            } else {
                Text("Nur deine Änderungen werden gesichert.").font(.footnote)
                Button("Änderungen sichern", action: onSaveAnyway).buttonStyle(.borderedProminent)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Neu laden verwirft deinen Entwurf.").font(.footnote).foregroundStyle(.secondaryText)
                Button("Neu laden", action: onReload).buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.orange.opacity(0.45)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Konflikt")
        .onAppear { headerFocused = true }
    }
}
