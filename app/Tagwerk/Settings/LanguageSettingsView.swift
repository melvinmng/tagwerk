import SwiftUI
import TagwerkCore

/// Texts of the language settings that tests can check without a view.
enum LanguageSettingsText {
    /// The value of the row "Sprachen": the name of the dictation language ("Wie die App" shows the app language).
    static func summary(_ languages: ContentLanguages, locale: Locale = .current) -> String {
        name(languages.dictationLanguage(at: nil, locale: locale))
    }

    static func selectionName(_ value: String) -> String {
        switch value {
        case ContentLanguages.likeRecipes: String(localized: "Wie Rezepte")
        case ContentLanguages.spoken: String(localized: "Wie gesprochen")
        default: VoiceLanguage(rawValue: value).map(name) ?? String(localized: "Wie die App")
        }
    }

    static func name(_ language: VoiceLanguage) -> String {
        language == .german ? String(localized: "Deutsch") : String(localized: "English")
    }
}

/// Einstellungen › Sprachen (mockup SP1b): the app language, the four content languages and the way to the voice settings.
struct LanguageSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var settings = environment.settings
        let appLanguage = LanguageSettingsText.name(.from(locale: .current))
        let voiceChoices = VoiceChatLanguage.choices.map(\.rawValue)
        let recipeChoices = [RecipeLanguage.automatic] + RecipeLanguage.choices.map(\.rawValue)
        Form {
            Section {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    AdaptiveValueRow {
                        WrappingTextLabel(text: String(localized: "App-Sprache"))
                    } value: {
                        HStack(spacing: 8) {
                            WrappingTextLabel(text: appLanguage, color: UIColor(Color.secondaryText), compact: true)
                            Image(systemName: "arrow.up.forward")
                                .font(.footnote.weight(.medium))
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .foregroundStyle(.secondaryText)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("App-Sprache")
                .accessibilityValue(appLanguage)
                .accessibilityAddTraits(.isLink)
            } footer: {
                WrappingTextLabel.footnote("Die Sprache der Oberfläche stellst du in den iOS-Einstellungen ein.")
            }

            Section {
                FormChoiceRow(title: "Diktat", selection: $settings.voiceRecognitionLanguage,
                              options: [VoiceChatLanguage.automatic] + voiceChoices, name: LanguageSettingsText.selectionName)
                FormChoiceRow(title: "Rezepte", selection: $settings.recipeLanguage,
                              options: recipeChoices, name: LanguageSettingsText.selectionName)
                FormChoiceRow(title: "Einkaufsliste", selection: $settings.shoppingLanguage,
                              options: [ContentLanguages.likeRecipes] + recipeChoices, name: LanguageSettingsText.selectionName)
                FormChoiceRow(title: "Sprachchat-Antwort", selection: answerLanguage,
                              options: [ContentLanguages.spoken] + voiceChoices, name: LanguageSettingsText.selectionName)
            } header: {
                Text("Inhalte")
                    .foregroundStyle(.secondaryText)
            } footer: {
                WrappingTextLabel.footnote("Beim Diktieren und in der Einkaufsliste wechselst du die Sprache auch direkt am Feld. Rezepte übersetzt ChatGPT in die gewählte Sprache; die Artikel der Einkaufsliste entstehen in der Sprache der Einkaufsliste.")
            }

            Section {
                NavigationLink("Spracheingabe und Vorlesen") { VoiceSettingsView() }
            } header: {
                Text("Stimme")
                    .foregroundStyle(.secondaryText)
            } footer: {
                WrappingTextLabel.footnote("Mikrofon, Sprachpakete, Stimmen, Tempo und Sprechmodus.")
            }
        }
        .navigationTitle("Sprachen")
    }

    /// The answer language is stored as `nil` until the takeover ran; the picker shows "Wie gesprochen" for it.
    private var answerLanguage: Binding<String> {
        Binding(get: { environment.settings.voiceAnswerLanguage ?? ContentLanguages.spoken },
                set: { environment.settings.voiceAnswerLanguage = $0 })
    }
}
