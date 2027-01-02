import Foundation
import Observation
import SwiftUI
import TagwerkCore

/// The brain dump of the morning start and the evening wrap-up (phase 7 design §7.6) and the dream log of the morning
/// start: one note per day and kind in the shared `NoteRecord` store. Text is saved while typing (debounced) and when the sheet closes, before anything could be sent.
@MainActor
@Observable
final class NoteFieldModel {
    var text: String
    var selection: TextSelection?
    private(set) var noteID: UUID?
    private(set) var wasDictated: Bool
    /// The lock hides the note of this day (NL3a): its text is not loaded, the field shows the lock screen, and nothing is written
    /// (`persist`), because the empty text of a hidden note must never replace the stored one. `updateConcealment()` follows the lock.
    private(set) var isConcealed = false

    let kind: NoteKind
    let day: PlanDay
    @ObservationIgnored private let store: NoteStore
    @ObservationIgnored private let isConcealedNote: @MainActor (NoteRecord) -> Bool
    @ObservationIgnored private let isSignedIn: () -> Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let sleep: (Duration) async -> Void
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    /// What the store holds (trimmed), so an unchanged text is not written again.
    @ObservationIgnored private var savedText: String
    /// Text behind the cursor while a recording runs, and the text before the recording.
    @ObservationIgnored private var dictationTail = ""
    @ObservationIgnored private var dictationBase = ""
    @ObservationIgnored private var wasDictatedBeforeRecording = false

    init(store: NoteStore, kind: NoteKind, day: PlanDay, debounce: Duration = .milliseconds(500),
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         isSignedIn: @escaping () -> Bool = { false }, now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk,
         isConcealed: @escaping @MainActor (NoteRecord) -> Bool = { _ in false }) {
        precondition(kind == .morning || kind == .evening || kind == .dream)
        self.isSignedIn = isSignedIn
        self.now = now
        self.calendar = calendar
        self.store = store
        self.isConcealedNote = isConcealed
        self.kind = kind
        self.day = day
        self.debounce = debounce
        self.sleep = sleep
        let note = store.note(kind: kind, dayKey: day.dayKey)
        let hidden = note.map(isConcealed) ?? false
        self.isConcealed = hidden
        text = hidden ? "" : note?.text ?? ""
        noteID = note?.id
        wasDictated = note?.wasDictated ?? false
        savedText = note?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: Lock

    /// Follows the lock: when it closes, the typed text is saved first and then taken out of the field; when it opens, the stored
    /// text is loaded. Call when the sheet appears and when the lock session or the protection changes.
    func updateConcealment() {
        let note = store.note(kind: kind, dayKey: day.dayKey)
        let hidden = note.map(isConcealedNote) ?? false
        guard hidden != isConcealed else { return }
        if hidden {
            flush()
            isConcealed = true
            text = ""
            selection = nil
        } else {
            isConcealed = false
            text = note?.text ?? ""
            selection = nil
            savedText = note?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            wasDictated = note?.wasDictated ?? false
        }
    }

    // MARK: Saving

    /// Call after each change of `text`; saves after the debounce.
    func textChanged() {
        pendingSave?.cancel()
        let sleep = self.sleep, debounce = self.debounce
        pendingSave = Task { [weak self] in
            await sleep(debounce)
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    /// Saves at once; called when the sheet closes.
    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        persist()
    }

    /// Waits for the scheduled save; tests use it instead of timing.
    func waitForSave() async { await pendingSave?.value }

    private func persist() {
        // A hidden note has no text in the field: saving that would delete the stored note (`saveThought` removes an empty one).
        guard !isConcealed else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != savedText else { return }
        let record = store.saveThought(text, kind: kind, dayKey: day.dayKey, wasDictated: wasDictated)
        noteID = record?.id
        savedText = record == nil ? "" : trimmed
    }

    // MARK: Dictation

    /// The text before the cursor (the whole text without a selection); dictation continues after it.
    func draftBeforeCursor() -> String {
        let cursor = cursorIndex()
        dictationTail = String(text[cursor...])
        dictationBase = String(text[..<cursor])
        wasDictatedBeforeRecording = wasDictated
        return dictationBase
    }

    /// The recognizer's current draft (text before the cursor plus what was said); the text behind the cursor is put
    /// back after it, so speaking in the middle of a note does not swallow the rest.
    func writeDictation(_ draft: String) {
        let tail = dictationTail
        if tail.isEmpty {
            text = draft
        } else if draft.isEmpty {
            text = tail
        } else {
            let separator = tail.first?.isNewline == true ? "" : " "
            text = draft.trimmingCharacters(in: .whitespaces) + separator + tail
        }
        // A cancelled recording writes the original draft back: the note was not dictated then.
        wasDictated = draft == dictationBase ? wasDictatedBeforeRecording : true
        textChanged()
    }

    private func cursorIndex() -> String.Index {
        guard let selection, case .selection(let range) = selection.indices,
              range.lowerBound <= text.endIndex else { return text.endIndex }
        return range.lowerBound
    }

    // MARK: Guiding questions

    /// "Leitfragen einfügen" is offered until the first question is in the text, in either language (the questions stay
    /// as they were inserted when the app language changes later).
    var offersGuidingQuestions: Bool {
        kind != .dream && !isConcealed && !VoiceLanguage.allCases.contains { NoteTemplate.containsGuidingQuestions(text, locale: $0.locale) }
    }

    /// Appends the eight questions in the app language; the text stays an ordinary note.
    func insertGuidingQuestions(locale: Locale = .current) {
        text = NoteTemplate.appendingGuidingQuestions(to: text, locale: locale)
        selection = nil
        textChanged()
    }

    // MARK: Suggestions

    /// "Vorschläge holen" is offered with a ChatGPT sign-in, text, and only for the day the sheet belongs to now: the
    /// context of the request starts today and does not fit an older note (evening notes count until 03:59 for the day
    /// before, rule 10).
    var canSuggest: Bool {
        kind.allowsSuggestions && isSignedIn() && taskTitle != nil && day == RoutineSchedule.routineDay(at: now(), calendar: calendar)
            && !isLockedNote
    }

    /// The note of this day is locked: it never goes to ChatGPT, so "Vorschläge holen" is not offered.
    private var isLockedNote: Bool {
        noteID.flatMap { store.note(id: $0) }.map(store.isPrivate) ?? false
    }

    // MARK: The card "Willst du etwas ändern?"

    /// What is under the footer of the card: the sentence about sending the note, or the hint to sign in.
    enum ChangeCardFooter: Equatable { case none, signInHint, privacy }

    /// The card below the brain dump (RO5b): only for the thought notes and only once the field holds text. It always offers
    /// "Als Aufgabe anlegen"; "Vorschläge holen" only where `canSuggest` allows it (so a locked note never gets it), and the
    /// footer says what that button sends (`privacy`) or, without a ChatGPT sign-in, where to sign in.
    struct ChangeCard: Equatable {
        var offersSuggestions: Bool
        var footer: ChangeCardFooter
    }

    var changeCard: ChangeCard? {
        guard kind.allowsSuggestions, taskTitle != nil else { return nil }
        if canSuggest { return ChangeCard(offersSuggestions: true, footer: .privacy) }
        return ChangeCard(offersSuggestions: false, footer: isSignedIn() ? .none : .signInHint)
    }

    // MARK: Tasks from the note

    /// The first non-empty line, for "Als Aufgabe anlegen"; `nil` for an empty note.
    var taskTitle: String? {
        let title = NoteText.title(text)
        return title.isEmpty ? nil : title
    }

    /// A task was created by hand from this note ("2 Aufgaben daraus").
    func taskCreated() {
        flush()
        if let noteID { store.addDerivedAction(noteID) }
    }
}

/// The section "Brain Dump" of both sheets (a multi-line field with a microphone and "Als Aufgabe anlegen") or, for the
/// dream log of the morning start, a plain field with a microphone that is never sent anywhere.
struct NoteField: View {
    let model: NoteFieldModel
    /// The state the sheets of this field need; owned by the sheet around the form (see `NoteFieldSession`).
    @Bindable var session: NoteFieldSession
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var flushID = UUID()
    @FocusState private var followUpFocused: Bool
    @FocusState private var writing: Bool
    private var compact: Bool { (isDreamLog || model.kind == .morning) && !writing }

    private var isDreamLog: Bool { model.kind == .dream }
    private var voice: VoiceInputModel? { session.voice }
    private var suggestions: NoteSuggestionModel? { session.suggestions }

    /// Title, folder symbol and folder role of the field (RO4): the brain dump of both sheets wears the symbol and colour
    /// of the folder "Brain Dump", the dream log those of "Dream Log", so field and folder are recognised as the same thing.
    static func headerLabel(for kind: NoteKind) -> (title: LocalizedStringKey, symbol: String, role: NoteFolderRole) {
        kind == .dream
            ? ("Dream Log", NotesFoldersView.symbol(for: .dreamLog), .dreamLog)
            : ("Brain Dump", NotesFoldersView.symbol(for: .brainDump), .brainDump)
    }

    /// The collapsed morning field shares its line with the microphone.
    private var placeholder: LocalizedStringKey {
        if compact && typeSize >= .xxLarge { return isDreamLog ? "Dein Traum" : "Gedanken" }
        if isDreamLog { return "Was hast du geträumt?" }
        return compact ? "Deine Gedanken" : "Schreib auf, was in deinen Kopf kommt. Sortier deine Gedanken."
    }

    var body: some View {
        Section {
            // One row, so the lifecycle and the sheet below attach once and not to every row of the section.
            VStack(alignment: .leading, spacing: 8) {
                if let voice { VoiceNoticeRow(voice: voice) }
                if let voice, voice.isRecording {
                    // The arrow stays off: dictation only fills the field, nothing is sent from here.
                    VoiceRecordingBar(voice: voice, canSend: false)
                } else if model.isConcealed {
                    // The text is not in the model while the lock is closed; a gate in front of the one place that shows it.
                    LockedContentView(kind: .note) { _ = await environment.noteLock.unlock(reason: NoteLock.reason) }
                        .frame(height: 220)
                } else {
                    editorRow
                }
            }
            .onChange(of: environment.noteLock.isUnlocked) { _, _ in model.updateConcealment() }
            .onChange(of: environment.noteLock.protection) { _, _ in model.updateConcealment() }
            // A hidden note asks once when the sheet shows it; a failed or cancelled check leaves the lock screen standing.
            .task(id: model.isConcealed) {
                guard model.isConcealed, scenePhase == .active else { return }
                _ = await environment.noteLock.unlock(reason: NoteLock.reason)
            }
            .onChange(of: model.text) { _, _ in
                model.textChanged()
                // Cards belong to the text they came from.
                if let suggestions, suggestions.phase != .idle { suggestions.reset() }
            }
            .onAppear {
                model.updateConcealment()
                environment.notes.registerFlush(id: flushID) { model.flush() }
                prepareVoice()
            }
            // A row of a form can scroll out of sight without the sheet closing, so only the text is saved here.
            .onDisappear {
                environment.notes.unregisterFlush(id: flushID)
                model.flush()
            }
        } header: {
            let header = Self.headerLabel(for: model.kind)
            let layout = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                FolderSectionHeader(title: header.title, symbol: header.symbol, role: header.role)
                if model.offersGuidingQuestions {
                    if typeSize < .xxLarge { Spacer(minLength: 0) }
                    Button("Leitfragen einfügen") { model.insertGuidingQuestions() }
                        .textCase(nil)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } footer: {
            if isDreamLog {
                WrappingTextLabel.footnote("Wird bei aktiviertem iCloud-Abgleich synchronisiert. Geht nie an ChatGPT.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let card = model.changeCard { changeCard(card) }
        if !isDreamLog, let suggestions { suggestionSection(suggestions) }
    }

    /// The field with its microphone. The one place that shows the text of the note, so a gate in front of it (a locked note)
    /// is a single condition here.
    private var editorRow: some View {
            HStack(alignment: .top, spacing: 4) {
                // A multi-line text field with a prompt: the placeholder is part of the field. A text laid over a `TextEditor` as its
                // placeholder is a second element for VoiceOver and for the accessibility audit, which reports it as clipped and as
                // not scaling with the text size; `accessibilityHidden` did not remove it from the tree.
                TextField(isDreamLog ? "Was hast du geträumt?" : "Brain Dump", text: Bindable(model).text,
                          selection: Bindable(model).selection, prompt: Text(placeholder).foregroundStyle(.secondaryText),
                          axis: .vertical)
                    .focused($writing)
                    .lineLimit((compact ? 1 : 5)...)
                    .keyboardDoneButton()
                    .frame(minHeight: compact ? 44 : 110, alignment: .topLeading)
                    .accessibilityLabel(isDreamLog ? "Was hast du geträumt?" : "Brain Dump")
                if environment.settings.voiceInputEnabled, let voice {
                    VoiceMicrophoneButton(voice: voice, isEnabled: true,
                                          language: environment.settings.dictationLanguage(at: .notes))
                }
            }
    }

    // MARK: Suggestions

    /// The card of RO5b: the question as its heading, the two actions, and below it what "Vorschläge holen" sends. Same in the
    /// morning start and the evening wrap-up; the dream log never gets it.
    @ViewBuilder
    private func changeCard(_ card: NoteFieldModel.ChangeCard) -> some View {
        Section {
            Text("Vielleicht hat dir der Brain Dump Klarheit gegeben.").foregroundStyle(.secondaryText)
            LocalHelperButton(source: .brainDump(model))
            if card.offersSuggestions {
                Button {
                    if environment.settings.noteSuggestionConsent { fetchSuggestions() } else { session.asksConsent = true }
                } label: {
                    Label("Vorschläge holen", systemImage: "sparkles")
                }
                .disabled(suggestions?.phase == .loading)
            }
            Button { session.creatingTask = true } label: { Label("Als Aufgabe anlegen", systemImage: "plus.circle") }
        } header: {
            Text("Willst du etwas ändern?")
                .foregroundStyle(.secondaryText)
        } footer: {
            switch card.footer {
            case .privacy:
                Text("„Vorschläge holen“ sendet diese Notiz mit deinen Aufgaben und Terminen der nächsten 7 Tage an ChatGPT. Nichts wird ohne deine Bestätigung geändert.").foregroundStyle(.secondaryText)
            case .signInHint:
                Text("Melde dich unter Einstellungen › KI bei ChatGPT an, um Vorschläge zu holen.").foregroundStyle(.secondaryText)
            case .none:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func suggestionSection(_ suggestions: NoteSuggestionModel) -> some View {
        switch suggestions.phase {
        case .idle:
            EmptyView()
        case .loading:
            Section { HStack(spacing: 8) { ProgressView(); Text("Vorschläge werden geholt …").foregroundStyle(.secondaryText) } }
        case .empty:
            Section { Text("Keine Vorschläge aus dieser Notiz.").foregroundStyle(.secondaryText) }
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
                Button("Erneut versuchen", action: fetchSuggestions)
            }
        case .loaded:
            Section {
                ForEach(suggestions.cards) { card in
                    ActionCardView(card: card.text, status: card.status, time: card.time,
                                   onConfirm: {
                                       if let draft = card.jiraDraft, let source = suggestions.jiraSource {
                                           session.jiraReview = .init(draft: draft, source: source)
                                       } else {
                                           Task { await suggestions.confirm(card.id) }
                                       }
                                   },
                                   onDecline: { suggestions.decline(card.id) },
                                   canConfirm: !card.needsTarget && (card.jiraDraft == nil || suggestions.jiraSource != nil),
                                   accessory: targetRow(card, in: suggestions),
                                   onAdjust: card.status == .pending && card.text.canAdjust ? { session.adjustingCardID = card.id } : nil)
                }
                // Cards that wait for a target are not part of it (review focus 10).
                if suggestions.confirmableCount > 1 {
                    Button { Task { await suggestions.confirmAll() } } label: {
                        Text("Alle bestätigen (\(suggestions.confirmableCount))").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let notice = suggestions.singleConfirmationNotice {
                    Text(notice).font(.footnote).foregroundStyle(.secondaryText)
                }
            } header: {
                Text("\(suggestions.cards.count) Vorschläge aus der Notiz")
                    .foregroundStyle(.secondaryText)
            }
            if suggestions.openCount > 0 { followUpSection(suggestions) }
        }
    }

    /// The line to write to ChatGPT about the open cards (task C2): a second request with the note, the open cards as they are
    /// now and the message. Only with the consent of the suggestions and a ChatGPT sign-in; without them the cards can still be
    /// adjusted by hand.
    private func followUpSection(_ suggestions: NoteSuggestionModel) -> some View {
        let availability = FollowUpAvailability.state(hasConsent: environment.settings.noteSuggestionConsent,
                                                      isSignedIn: environment.ai.isSignedIn, isOffline: false)
        return Section {
            FollowUpBar(availability: availability, state: suggestions.followUpState, place: .notes,
                        quickReplies: NoteSuggestionModel.quickReplies, placeholder: "Zu den Vorschlägen etwas sagen …",
                        footer: "Senden gibt diese Notiz, die offenen Vorschläge mit deinen Änderungen und deine Nachricht an ChatGPT.",
                        isFocused: $followUpFocused, onSend: { reviseSuggestions($0) },
                        onRetry: { reviseSuggestions(suggestions.followUpLastMessage) }) {
                if !suggestions.followUpReply.isEmpty {
                    FollowUpAnswerRow(reply: suggestions.followUpReply, mark: nil,
                                      onUndo: suggestions.canUndoRevision ? { suggestions.undoRevision() } : nil)
                }
            }
        } header: {
            if availability != .hidden { AssistantDiscussionHeading() }
        }
    }

    /// Saves the note first, so the text that is sent is the text that is stored.
    private func reviseSuggestions(_ message: String) {
        guard let suggestions else { return }
        model.flush()
        guard let noteID = model.noteID else { return }
        let text = model.text
        let kind = model.kind
        Task { await suggestions.revise(noteID: noteID, text: text, kind: kind, comment: message) }
    }

    /// The row below an issue card: the target as a button while the card is open, as plain text afterwards.
    private func targetRow(_ card: NoteSuggestionModel.Card, in suggestions: NoteSuggestionModel) -> AnyView? {
        guard let summary = suggestions.targetSummary(of: card) else { return nil }
        guard card.status == .pending else {
            return card.target == nil ? nil : AnyView(Text(summary).font(.caption).foregroundStyle(.secondaryText))
        }
        let value = suggestions.targetValue(of: card)
        return AnyView(
            Button { session.targetCardID = card.id } label: {
                HStack(spacing: 4) {
                    Text(summary).font(.subheadline)
                    Image(systemName: "chevron.right").imageScale(.small)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(card.needsTarget ? Color.orangeText : Color.accentColor)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ziel")
            .accessibilityValue(value ?? String(localized: "Nicht gewählt"))
            .accessibilityHint("Öffnet die Auswahl"))
    }

    /// Saves the note first, so the text that is sent is the text that is stored.
    private func fetchSuggestions() { session.fetchSuggestions(for: model) }

    private func prepareVoice() {
        // The dream log has no suggestions, so it needs no model that could send anything.
        if suggestions == nil, !isDreamLog { session.suggestions = environment.makeNoteSuggestionModel() }
        guard voice == nil else { return }
        let input = VoiceInputFactory.make(environment, place: .notes)
        input.readDraft = { model.draftBeforeCursor() }
        input.writeDraft = { model.writeDictation($0) }
        input.onSend = { _ in }
        session.voice = input
    }
}

/// What the sheets of a `NoteField` need to present and to clean up: the voice input, the suggestions and the flags of the four
/// sheets (new task, consent, target of a card, adjusting a card). A `NoteField` is a few rows of a `Form`, and a row that scrolls
/// out of sight is taken down by the list, together with the sheets and the observers attached to it. So the owner of the form
/// (`MorningSheet`, `EveningSheet`) holds this object and attaches `noteFieldSheets` outside of the form, where they stay mounted.
@MainActor @Observable
final class NoteFieldSession {
    struct JiraReview: Identifiable {
        let draft: JiraNoteDraft
        let source: JiraTaskProvider
        var id: String { draft.id }
    }

    var jiraReview: JiraReview?
    var voice: VoiceInputModel?
    var suggestions: NoteSuggestionModel?
    var creatingTask = false
    var asksConsent = false
    /// The issue card whose target is being chosen.
    var targetCardID: String?
    /// The card whose sheet "Vorschlag anpassen" is open.
    var adjustingCardID: String?

    /// Saves the note first, so the text that is sent is the text that is stored.
    func fetchSuggestions(for model: NoteFieldModel) {
        guard let suggestions else { return }
        model.flush()
        guard let noteID = model.noteID else { return }
        let text = model.text
        let kind = model.kind
        Task { await suggestions.fetch(noteID: noteID, text: text, kind: kind) }
    }

    /// The sheet that holds the field closed: a recording ends, open cards expire and no answer may arrive for it later.
    func sheetClosed(model: NoteFieldModel) {
        voice?.cancel()
        jiraReview = nil
        model.flush()
        suggestions?.reset()
    }
}

extension View {
    /// The sheets of a `NoteField` and the clean-up when the sheet around it closes. Attach it to a view that stays mounted, not to
    /// a row of the form: a sheet on a row that has scrolled away does not present, and the clean-up would not run.
    func noteFieldSheets(model: NoteFieldModel, session: NoteFieldSession) -> some View {
        modifier(NoteFieldSheets(model: model, session: session))
    }
}

private struct NoteFieldSheets: ViewModifier {
    let model: NoteFieldModel
    @Bindable var session: NoteFieldSession
    @Environment(AppEnvironment.self) private var environment

    func body(content: Content) -> some View {
        content
            .onChange(of: environment.routines.sheet) { _, sheet in
                guard sheet == nil else { return }
                session.sheetClosed(model: model)
            }
            .sheet(isPresented: $session.creatingTask) {
                NewTaskSheet(model: environment.taskList, prefilledTitle: model.taskTitle, onCreated: { model.taskCreated() })
            }
            .sheet(item: $session.jiraReview) { review in
                NewTaskSheet(model: environment.taskList, prefilledTitle: review.draft.title,
                             onCreated: { session.suggestions?.jiraCreated(review.draft) },
                             prefilledNotes: review.draft.notes, prefilledDue: review.draft.due, jiraReviewSource: review.source)
            }
            .sheet(item: Binding(get: { session.targetCardID.map(TargetRequest.init) }, set: { session.targetCardID = $0?.id })) { request in
                if let suggestions = session.suggestions, let sheet = suggestions.targetSheetModel(for: request.id) {
                    IssueTargetSheet(model: sheet) { repository, projectIDs, assignees in
                        suggestions.setTarget(request.id, repository: repository, projectIDs: projectIDs, assignees: assignees)
                    }
                }
            }
            .sheet(item: Binding(get: { session.adjustingCardID.map(TargetRequest.init) }, set: { session.adjustingCardID = $0?.id })) { request in
                if let suggestions = session.suggestions, let card = suggestions.cards.first(where: { $0.id == request.id }) {
                    ProposalAdjustSheet(assistant: suggestions, call: card.call)
                }
            }
            .sheet(isPresented: $session.asksConsent) {
                NoteConsentSheet(
                    onAgree: {
                        environment.settings.noteSuggestionConsent = true
                        session.asksConsent = false
                        session.fetchSuggestions(for: model)
                    },
                    onDecline: { session.asksConsent = false })
            }
    }
}

/// The heading of a section of the routine sheets that writes into a notes folder: the symbol of the folder in its own
/// named colour, then the title (RO4). The symbol is decoration; the title carries the meaning.
struct FolderSectionHeader: View {
    let title: LocalizedStringKey
    let symbol: String
    let role: NoteFolderRole

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(NoteFolderTint.color(for: role))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
            Text(title).foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension NoteFieldModel {
    /// Wait for the ordinary autosave. A missing, changed or protected record fails closed,
    /// even if the user has temporarily unlocked the note for editing.
    var localBrainDump: String? {
        guard kind.allowsSuggestions, !isConcealed, let noteID,
              case .present(let note) = store.noteState(id: noteID),
              note.kind == kind, note.dayKey == day.dayKey, note.deletedAt == nil,
              !note.isLocked, !store.isPrivate(note),
              note.text == text.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return note.text
    }
}
