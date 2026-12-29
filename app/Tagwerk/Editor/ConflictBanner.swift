import SwiftUI

/// Conflict card (mockup 2A): what changed at the source, where it overlaps with the user's edits,
/// and what each button does.
struct ConflictBanner: View {
    let sourceName: String
    let changes: [ConflictChange]
    let onReload: () -> Void
    let onSaveAnyway: () -> Void
    var hasUnsentComment = false
    var canSave = true
    @AccessibilityFocusState private var headerFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.orangeText).accessibilityHidden(true)
                WrappingTextLabel(text: String(localized: "Auf \(sourceName) geändert"), style: .headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($headerFocused)
            }
            WrappingTextLabel(text: changes.isEmpty ? String(localized: "Seit dem Öffnen wurde die Aufgabe geändert.")
                               : String(localized: "Seit dem Öffnen wurden \(changes.count) Felder geändert."),
                              style: .subheadline, color: UIColor(Color.secondaryText))

            ForEach(changes) { change in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if change.mine != nil {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(.orangeText).accessibilityHidden(true)
                        }
                        WrappingTextLabel(text: change.field, style: .headline)
                    }
                    if let mine = change.mine {
                        version(sourceName, value: change.after)
                        version(String(localized: "Dein Entwurf"), value: mine, draft: true)
                        DisclosureGroup {
                            WrappingTextLabel(text: change.before, style: .subheadline)
                        } label: {
                            WrappingTextLabel(text: String(localized: "Ursprünglicher Wert"), style: .subheadline)
                                .frame(minHeight: 44)
                        }
                    } else {
                        Text(change.before).font(.subheadline).strikethrough().foregroundStyle(.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        WrappingTextLabel(text: change.after, style: .subheadline, bold: true)
                    }
                }
                .padding(12)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .contain)
            }

            if changes.contains(where: { $0.mine != nil }) {
                WrappingTextLabel(text: String(localized: "Deine Werte ersetzen die markierten Felder auf \(sourceName)."),
                                  style: .subheadline, color: UIColor(Color.orangeText))
                Button(action: onSaveAnyway) {
                    actionTitle("Meine Werte übernehmen")
                }
                .secondaryFormAction()
                .disabled(!canSave)
            } else {
                WrappingTextLabel.footnote("Nur deine Änderungen werden gesichert.")
                Button(action: onSaveAnyway) {
                    actionTitle("Änderungen sichern", prominent: true)
                }
                .primaryFormAction()
                .disabled(!canSave)
            }
            VStack(alignment: .leading, spacing: 6) {
                if hasUnsentComment {
                    WrappingTextLabel.footnote("Neu laden verwirft deine Aufgabenänderungen. Dein Kommentar bleibt erhalten.")
                } else {
                    WrappingTextLabel.footnote("Neu laden verwirft deinen Entwurf.")
                }
                Button(action: onReload) {
                    actionTitle("Neu laden")
                }
                .secondaryFormAction()
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.orange.opacity(0.45)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Konflikt")
        .onAppear { headerFocused = true }
    }

    private func version(_ origin: String, value: String, draft: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            WrappingTextLabel(text: origin, style: .caption1, color: UIColor(Color.secondaryText))
            WrappingTextLabel(text: value, style: .subheadline, bold: draft)
        }
        .accessibilityElement(children: .combine)
    }

    private func actionTitle(_ title: LocalizedStringResource, prominent: Bool = false) -> some View {
        WrappingTextLabel(text: String(localized: title), color: prominent ? .systemBackground : .label, bold: true,
                          alignment: .center)
            .frame(maxWidth: .infinity, minHeight: 32)
            .accessibilityLabel(Text(title))
    }
}
