import SwiftUI

/// The device default is independent of the draft in the start sheet.
struct FocusProfilePreferenceLink: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let profiles = environment.focus.profiles
        let name = profiles.preferred?.name ?? String(localized: "Ohne Profil")
        NavigationLink {
            FocusProfilePreferenceView(profiles: profiles)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                FormActionLabel("Profil vorwählen", systemImage: "switch.2")
                WrappingTextLabel(text: name, style: .subheadline, color: UIColor(Color.secondaryText))
            }
        }
        .accessibilityLabel("Profil vorwählen")
        .accessibilityValue(Text(verbatim: name))
        .accessibilityIdentifier("focus.profile.preference")
    }
}

private struct FocusProfilePreferenceView: View {
    let profiles: FocusProfileStore
    @State private var saveFailed = false

    var body: some View {
        Form {
            Section {
                if profiles.unreadable {
                    WrappingTextLabel(text: String(localized: "Die Fokusprofile konnten nicht geladen werden. Du kannst ohne Profil starten."))
                } else if profiles.catalog.profiles.isEmpty {
                    WrappingTextLabel(text: String(localized: "Lege zuerst im Startdialog unter „Fokusprofil wählen“ ein Profil an."))
                } else {
                    choice(nil)
                    ForEach(profiles.catalog.profiles) { profile in choice(profile) }
                    if profiles.usesFocusFilter {
                        WrappingTextLabel.footnote("Der iOS-Fokus hat dieses Profil vorgewählt. Wenn du hier ein anderes wählst, bleibt deine Wahl auch danach erhalten.")
                    }
                }
            } footer: {
                WrappingTextLabel.footnote("Die Vorauswahl gilt auf diesem Gerät für neue Starts. Offene Startdialoge und laufende Timer bleiben unverändert.")
            }
            Section {
                WrappingTextLabel(text: String(localized: "Füge im Kontrollzentrum das Steuerelement „Fokusprofil“ hinzu und wähle ein Profil. Mit „Fokus“ startest oder beendest du den Timer."))
            } header: {
                Text("Kontrollzentrum")
            }
            Section {
                WrappingTextLabel(text: String(localized: "In den iOS-Einstellungen kannst du unter „Fokus“ den Fokusfilter von Tagwerk hinzufügen und ein Profil wählen. Wenn der Fokus endet, gilt wieder deine eigene Vorauswahl."))
            } header: {
                Text("iOS-Fokus")
            }
        }
        .navigationTitle("Profil vorwählen")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Die Vorauswahl konnte nicht gespeichert werden.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func choice(_ profile: FocusProfile?) -> some View {
        let name = profile?.name ?? String(localized: "Ohne Profil")
        let selected = profiles.preferred?.id == profile?.id
        return Button {
            do { try profiles.select(.manual(profile?.id)) } catch { saveFailed = true }
        } label: {
            FormActionLabel(verbatim: name, systemImage: selected ? "checkmark.circle.fill" : "circle")
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(profile == nil ? "focus.preference.none" : "focus.preference.item")
    }
}
