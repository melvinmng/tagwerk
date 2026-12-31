import AIKit
import SwiftUI

/// "Einstellungen › KI" (mockups K3, O1, P1–P4): ChatGPT account, model choice and privacy notice.
/// The model list loads when this page opens, at most once a day, or with "Liste aktualisieren".
struct AISettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var signIn: ChatGPTSignInModel?
    @State private var isLoadingModels = false
    @State private var modelError: String?

    private var ai: AIEnvironment { environment.ai }

    var body: some View {
        Form {
            accountSection
            localModelSection
            NavigationLink("Chat-Freigaben") { ChatSharingSettings(sharing: ai.sharing) }
            Section {
                Toggle("Mails von ChatGPT zusammenfassen", isOn: Bindable(environment.settings).mailSummaryConsent)
            } header: {
                Text("Freigaben").foregroundStyle(.secondaryText)
            } footer: {
                Text("Aus einer geteilten Mail macht Tagwerk auf dein Tippen einen Aufgabenvorschlag. Gesendet werden nur Betreff, Absendername und Text.")
                    .foregroundStyle(.secondaryText)
            }
            Section {
                Toggle("Notizen mit ChatGPT", isOn: Bindable(environment.settings).noteAssistantConsent)
            } footer: {
                Text("Auf deine Anfrage kann der Assistent Notizen suchen, lesen und bearbeiten. Jede Änderung bestätigst du einzeln. Antworten im Verlauf können Notizen zitieren. Tagwerk sendet Tagebuch mit Gott, Bible Study und Dream Log nie an ChatGPT. Das gilt auch bei aktivem iCloud-Abgleich.")
                    .foregroundStyle(.secondaryText)
            }
            Section {
                NavigationLink("Datenschutzhinweis") { AIPrivacyView() }
            }
            if ai.isSignedIn { modelSection }
            if ai.isSignedIn, let model = ai.currentModel, !model.reasoningLevels.isEmpty { reasoningSection(model) }
            if ai.isSignedIn { planningSection }
            if ai.isSignedIn { PlanningRulesSection() }
            #if DEBUG
            if ai.isSignedIn { ChatGPTCaptureSection() }
            #endif
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("KI")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if signIn == nil { signIn = ChatGPTSignInModel(ai: ai) }
            await ai.refreshAccount()
            // No call on opening (§8.4): the cached list shows, "Liste aktualisieren" loads a new one.
        }
    }

    // MARK: Account

    private var accountSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ChatGPT")
                    if ai.isSignedIn, let email = ai.accountEmail {
                        Text(email).font(.footnote).foregroundStyle(.secondaryText)
                    }
                }
                Spacer()
                Text(ai.isSignedIn ? "angemeldet" : "nicht angemeldet")
                    .foregroundStyle(ai.isSignedIn ? Color.greenText : Color.secondaryText)
            }
            if ai.isSignedIn {
                Button("Abmelden", role: .destructive) {
                    Task { await ai.signOut() }
                }
            } else {
                if let request = ai.pendingTokenDeletion {
                    let warning = String(localized: "Du bist auf diesem iPhone abgemeldet. Im Schlüsselbund können noch ChatGPT-Anmeldedaten gespeichert sein.")
                    Text(verbatim: warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.orangeText)
                        .accessibilityIdentifier("chatGPT.deletionWarning")
                        .onAppear { AccessibilityNotification.Announcement(warning).post() }
                    Button("ChatGPT-Anmeldedaten erneut löschen") {
                        Task {
                            await ai.retryTokenDeletion(request)
                            if ai.pendingTokenDeletion == request {
                                AccessibilityNotification.Announcement(warning).post()
                            }
                        }
                    }
                }
                ChatGPTPlanNotice()
                if let message = signIn?.message { AIStatusRow(message: message) }
                if signIn?.isSigningIn == true {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Anmeldung läuft …").foregroundStyle(.secondaryText)
                    }
                } else {
                    Button("Mit ChatGPT anmelden") {
                        Task {
                            if await signIn?.signIn() == true { await loadModels(force: false) }
                        }
                    }
                }
            }
        } header: {
            Text("Konto")
                .foregroundStyle(.secondaryText)
        } footer: {
            if !ai.isSignedIn {
                Text("\(AIStatusMessage.privacyNotice)\n\nDie Anmeldung öffnet eine Seite von ChatGPT und kehrt danach von selbst zu Tagwerk zurück. Planen mit KI und der Assistent brauchen sie; alles andere läuft ohne.").foregroundStyle(.secondaryText)
            }
        }
    }

    // MARK: Local Apple Model Fallback

    private var localModelSection: some View {
        @Bindable var ai = ai
        return Section {
            LabeledContent("Status") {
                Text(ai.appleModelAvailability.statusText)
                    .foregroundStyle(ai.appleModelAvailability == .available ? Color.greenText : Color.secondaryText)
            }
            Toggle("Apple-Modell als Fallback nutzen", isOn: $ai.appleModelFallbackEnabled)
                .disabled(ai.appleModelAvailability != .available)
        } header: {
            Text("Lokales Apple-Modell (auf dem Gerät)").foregroundStyle(.secondaryText)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(ai.appleModelAvailability.detailText)
                    .foregroundStyle(.secondaryText)
                Text("Mit diesem Schalter kannst du Brain Dumps gliedern, Mails zusammenfassen und die Tagesübersicht erklären lassen. Wähle dafür die lokale Aktion. Sie sendet nichts an ChatGPT, auch bei Fehlern.")
                    .foregroundStyle(.secondaryText)
                Text("Andere unterstützte Texthilfen können bei fehlender Verbindung auf das Apple-Modell ausweichen. Fotos, Weblinks und ChatGPT-Planung benötigen eine eigene Freigabe.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    // MARK: Model

    private var modelSection: some View {
        @Bindable var ai = ai
        return Section {
            Picker("Modell", selection: $ai.selectedModelSlug) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatisch")
                    Text("Tagwerk nimmt das Standardmodell deines Abos").font(.footnote).foregroundStyle(.secondaryText)
                }
                .tag(String?.none)
                ForEach(ai.models) { model in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.displayName)
                        Text(model.slug).font(.footnote).foregroundStyle(.secondaryText)
                    }
                    .tag(String?.some(model.slug))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if isLoadingModels && ai.models.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Modelle werden geladen …").foregroundStyle(.secondaryText)
                }
            }
            if let modelError {
                AIStatusRow(message: AIStatusMessage(text: modelError, isWarning: true))
            }
            Button("Liste aktualisieren") { Task { await loadModels(force: true) } }
                .disabled(isLoadingModels)
        } header: {
            HStack {
                Text("Modell").foregroundStyle(.secondaryText)
                Spacer()
                if let note = listNote { Text(note).foregroundStyle(.secondaryText).textCase(nil) }
            }
        } footer: {
            Text("Gilt für Planen und Assistent. Ist das gewählte Modell nicht mehr verfügbar, wechselt Tagwerk auf „Automatisch“ und sagt es beim nächsten Aufruf.")
                .foregroundStyle(.secondaryText)
        }
    }

    // MARK: Planning (proposal 2026-11-18, §6)

    private var planningSection: some View {
        @Bindable var settings = environment.settings
        return Section {
            Toggle("Vorarbeiten, wenn Luft ist", isOn: $settings.aiWorkAhead)
            Picker("Längere Tage vorschlagen", selection: $settings.aiLongerDays) {
                Text("Nie").tag(AIPlanner.LongerDays.never.rawValue)
                Text("Bei Fristen und P1").tag(AIPlanner.LongerDays.forDeadlines.rawValue)
                Text("Nur im Notfall").tag(AIPlanner.LongerDays.emergencyOnly.rawValue)
            }
            NavigationLink { VoiceSettingsView() } label: {
                LabeledContent("Spracheingabe und Vorlesen") {
                    Text(verbatim: VoiceAvailability.summary(inputEnabled: environment.settings.voiceInputEnabled,
                        readAloud: environment.settings.voiceReadAloud))
                        .foregroundStyle(.secondaryText)
                }
            }
            NavigationLink("Diagnose") { PlanningDiagnosticsView() }
            if ai.isSignedIn {
                NavigationLink("Sprachdienste prüfen") { VoiceDiagnosticsView(client: ai.client) }
            }
        } header: {
            Text("Planen mit KI")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Längere Tage erscheinen immer nur als Vorschlag; erst dein ✓ ändert die Arbeitszeit des Tages.")
                .foregroundStyle(.secondaryText)
        }
    }

    // MARK: Reasoning

    /// "Denkaufwand": only the levels the chosen model offers; "Automatisch" leaves the model's default.
    private func reasoningSection(_ model: AIModel) -> some View {
        @Bindable var ai = ai
        let automatic = model.defaultReasoning.map { String(localized: "Standard: \(AIEnvironment.reasoningName($0).lowercased())") }
            ?? String(localized: "Standard des Modells")
        return Section {
            Picker("Denkaufwand", selection: $ai.selectedReasoning) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatisch")
                    Text(automatic).font(.footnote).foregroundStyle(.secondaryText)
                }
                .tag(String?.none)
                ForEach(model.reasoningLevels, id: \.self) { level in
                    Text(AIEnvironment.reasoningName(level)).tag(String?.some(level))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("Denkaufwand")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Gilt für Planen und Assistent. Höher denkt länger und gründlicher, braucht aber mehr Zeit und Kontingent.")
                .foregroundStyle(.secondaryText)
        }
    }

    private var listNote: String? {
        if isLoadingModels { return ai.models.isEmpty ? String(localized: "Liste wird geladen …") : String(localized: "wird aktualisiert …") }
        guard let fetchedAt = ai.modelsFetchedAt, !ai.models.isEmpty else { return nil }
        return String(localized: "Liste von ChatGPT · \(Self.relative(fetchedAt))")
    }

    private func loadModels(force: Bool) async {
        isLoadingModels = true
        modelError = nil
        defer { isLoadingModels = false }
        do {
            try await ai.loadModels(force: force)
        } catch let error as ChatGPTError {
            if error == .notSignedIn {
                await ai.refreshAccount()
                signIn?.message = .expired
                return
            }
            modelError = ai.models.isEmpty
                ? String(localized: "Die Modellliste konnte nicht geladen werden. \(error.userMessage)")
                : String(localized: "Die Liste konnte nicht aktualisiert werden. \(error.userMessage)")
        } catch {
            modelError = String(localized: "Die Modellliste konnte nicht geladen werden.")
        }
    }

    /// "heute 09:12", "gestern 09:12" or "16.11. 09:12".
    static func relative(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "heute \(time)") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "gestern \(time)")
        }
        let day = date.formatted(.dateTime.day().month(.twoDigits))
        return "\(day) \(time)"
    }
}

/// "Datenschutzhinweis" (mockup Q1).
struct AIPrivacyView: View {
    var body: some View {
        Form {
            Section {
                WrappingTextLabel(text: AIStatusMessage.privacyNotice)
                WrappingTextLabel(text: String(localized: "Im Chat wählst du pro Bereich, ob du Daten ablehnst, einmal oder immer teilst. Das gilt auch für lokale Tageswerte, Ziele, Gewohnheiten, Routinen und Fokuszeiten. Unter Einstellungen › KI › Chat-Freigaben kannst du die Erlaubnis widerrufen. Tagwerk sendet diese Daten nur für deine Anfragen. Bereits übermittelte Daten lassen sich nicht zurückholen."))
            } header: {
                Text("Daten und Freigaben").foregroundStyle(.secondaryText)
            }
            Section {
                WrappingTextLabel(text: String(localized: "Wenn du auf „Mit KI planen“ tippst, sendet Tagwerk die Aufgaben für deinen Plan an ChatGPT. Aus deinen bisherigen Messungen kann Tagwerk für jede Aufgabe eine Dauer in Minuten schätzen und mitsenden. Die Messungen selbst und die Labels gehen dabei nicht an ChatGPT. Die Schätzung kannst du unter Einstellungen › Fokus-Timer ausschalten."))
            } header: {
                Text("Aufgaben und Planung").foregroundStyle(.secondaryText)
            }
            Section {
                WrappingTextLabel(text: String(localized: "Für eine Zusammenfassung mit ChatGPT wird nur der Text des gewählten Abschnitts oder Kapitels verwendet. Ohne Anmeldung kannst du auf unterstützten Geräten lokal zusammenfassen. Die Zusammenfassung wird nicht im Chat gespeichert."))
            } header: {
                Text("Bücher").foregroundStyle(.secondaryText)
            }
            Section {
                WrappingTextLabel(text: String(localized: "Für eine geteilte Mail sendet Tagwerk nur dann Betreff, Absendername und Text (höchstens 12 000 Zeichen) an ChatGPT, wenn du in der Einstellung „Mails von ChatGPT zusammenfassen“ zugestimmt hast und auf „Mit ChatGPT zusammenfassen“ tippst. Anhänge, Adressen, Empfänger und der Link zur Mail gehören nicht zur Zusammenfassung. Fragst du später den Assistenten nach der Aufgabe, kann deren Notiz mit dem Link an ChatGPT gehen, wie bei jeder Aufgabe. Der Eingang für geteilte Inhalte liegt nur auf diesem iPhone und gehört nicht zur Datensicherung."))
            } header: {
                Text("Geteilte Mails").foregroundStyle(.secondaryText)
            }
            Section {
                WrappingTextLabel(text: String(localized: "Für ein Rezept sendet Tagwerk auf dein Tippen den Rezepttext, das Foto oder den gelesenen Text einer Seite an ChatGPT, bei „Rezept hinzufügen“ dazu die Namen deiner Kategorien, wenn du in der Einkaufsliste zugestimmt hast. Wählst du eine Notiz ohne Zutaten und Zubereitung als Quelle, geht ihr Text an ChatGPT; eine Notiz mit beiden Abschnitten liest Tagwerk auf dem iPhone. Übersetzt du eine Rezept-Notiz, geht ihr Text zeilenweise an ChatGPT; Überschriften, Anhänge und die Quelle bleiben auf dem iPhone. Private Notizen (Tagebuch, Bible Study, Dream Log) stehen dafür nie zur Auswahl."))
            } header: {
                Text("Rezepte").foregroundStyle(.secondaryText)
            }
            Section {
                WrappingTextLabel(text: String(localized: "Für Titel, Suchtreffer und Texte ist zusätzlich „Notizen mit ChatGPT“ nötig. Anhänge, gelöschte Notizen, Tagebuch mit Gott, Bible Study und Dream Log werden nicht geteilt. Öffne geschützte Notizen zuerst in Notizen. Jeder Abruf erfordert eine neue Geräteprüfung. Ab diesem Abruf wird das Gespräch nicht weiter gespeichert. Sonst können Antworten im Verlauf Inhalte zitieren."))
            } header: {
                Text("Notizen").foregroundStyle(.secondaryText)
            }
            Section {
                WrappingTextLabel(text: String(localized: "Für die Zielplanung gehen Angaben über deinen Körper und deine Ernährung nur dann an ChatGPT, wenn du in den Einstellungen unter „Erfassen“ „Ziele mit ChatGPT planen“ eingeschaltet hast und im Chat „Ziele planen“ vor dem Gespräch ausgewählt hast, was mitgeht: Größe, Alter, Geschlecht, Gewicht, Durchschnittswerte der letzten Wochen und deine geltenden Ziele. Einzelne Mahlzeiten, Fotos, Notizen, Aufgaben und Termine gehören nie dazu. Dieses Datenpaket gilt nur für das laufende Gespräch und wird nicht im Verlauf gespeichert; der Verlauf hält fest, welche Gruppen gelesen wurden. Deine Nachrichten und die Antworten des Assistenten bleiben im Verlauf und können Zahlen daraus nennen, etwa dein Gewicht oder Durchschnittswerte. Tagwerk gibt keine medizinische Beratung."))
            } header: {
                Text("Zielplanung").foregroundStyle(.secondaryText)
            }
            Section {
                WrappingTextLabel(text: String(localized: "„Abmelden“ beendet deine ChatGPT-Sitzung in Tagwerk. Falls Anmeldedaten im Schlüsselbund bleiben, kannst du das Löschen unter Einstellungen › KI erneut versuchen."))
            } header: {
                Text("Abmelden").foregroundStyle(.secondaryText)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Datenschutzhinweis")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "Planungsvorgaben" (mockup VR1): at most five short sentences that go as text into every planning and
/// conversation. Tagwerk does not check whether the result keeps them.
struct PlanningRulesSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var draft: String?
    @State private var editingIndex: Int?
    @State private var removalID: UUID?

    var body: some View {
        let rules = environment.settings.aiPlanningRules
        Section {
            ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
                Button {
                    if let removalID { environment.undo.dismiss(removalID) }
                    editingIndex = index
                    draft = rule
                } label: {
                    Text(rule)
                }
                .tint(.primary)
            }
            .onDelete { offsets in
                guard let index = offsets.first else { return }
                let settings = environment.settings
                removalID = environment.undo.removeRows(offsets, from: Binding(get: { settings.aiPlanningRules },
                                                                    set: { settings.aiPlanningRules = $0 }),
                                            limit: AppSettings.maximumPlanningRules, title: rules[index])
            }
            if rules.count < AppSettings.maximumPlanningRules {
                Button {
                    if let removalID { environment.undo.dismiss(removalID) }
                    editingIndex = nil
                    draft = ""
                } label: {
                    Label("Vorgabe hinzufügen", systemImage: "plus")
                }
            }
        } header: {
            Text("Planungsvorgaben · \(rules.count) von \(AppSettings.maximumPlanningRules)")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Vorgaben gehen bei jeder Planung als Text an ChatGPT. Tagwerk prüft nicht, ob das Ergebnis sie einhält. Feste Zeiten für alles gehören in die Arbeitszeit.")
                .foregroundStyle(.secondaryText)
        }
        .alert(editingIndex == nil ? "Neue Vorgabe" : "Vorgabe", isPresented: Binding(get: { draft != nil }, set: { if !$0 { draft = nil } })) {
            TextField("z. B. Mails nicht nach 18 Uhr einplanen", text: Binding(get: { draft ?? "" }, set: { draft = $0 }))
            Button("Sichern") { save() }
                .disabled((draft ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Abbrechen", role: .cancel) { draft = nil }
        } message: {
            Text("Nenne, woran die KI die Aufgaben erkennt, z. B. eine Liste oder ein Repo.")
        }
    }

    private func save() {
        let sentence = (draft ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        draft = nil
        guard !sentence.isEmpty else { return }
        var rules = environment.settings.aiPlanningRules
        if let index = editingIndex, rules.indices.contains(index) {
            rules[index] = sentence
        } else {
            rules.append(sentence)
        }
        environment.settings.aiPlanningRules = rules
    }
}
