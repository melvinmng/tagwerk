import SwiftUI
import TagwerkCore
import UIKit

extension FriendLampSections {
    /// The sort name puts the family name first. Match each term separately so the displayed order works too.
    func matchingNames(_ query: String) -> Self {
        let terms = SearchText.fold(query).split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return self }
        func matches(_ entry: FriendLampEntry) -> Bool {
            let name = SearchText.fold(entry.input.sortName)
            return terms.allSatisfy { name.contains($0) }
        }
        return Self(now: now.filter(matches), soon: soon.filter(matches), fine: fine.filter(matches),
                    open: open.filter(matches), paused: paused.filter(matches))
    }

    var isEmpty: Bool { now.isEmpty && soon.isEmpty && fine.isEmpty && open.isEmpty && paused.isEmpty }
}

/// The friends list keeps the lamp order and lifts the three-person limit in "Jetzt melden" while filtering by name.
struct FriendsListPage: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var suggestions: [FriendEventSuggestion] = []
    @State private var displayedScope: FriendCalendarSuggestions.Scope?
    @State private var showsSuggestions = false
    @State private var showsAllNow = false
    @State private var searchText = ""
    @State private var showsPicker = false
    /// The choice of the picker, held until the picker sheet is gone: a sheet that is presented in the update that dismisses another
    /// one is dropped by SwiftUI.
    @State private var choiceAfterPicker: PickedContacts?
    @State private var importDraft: FriendImportDraft?
    @State private var contactTarget: FriendContactTarget?
    @State private var showsAddSheet = false

    var body: some View {
        let model = environment.friends
        let scope = suggestionScope
        Group {
            if model.hasFriends {
                list(model)
            } else {
                emptyState
            }
        }
        .task(id: SuggestionRefresh(scope: scope, isActive: scenePhase == .active,
                                    calendarRevision: environment.storeChangesHandled, friendRevision: environment.friendsStore.revision)) {
            guard scenePhase == .active else { return }
            let loaded = await calendarSuggestions.load(in: scope)
            if !Task.isCancelled {
                suggestions = loaded
                displayedScope = scope
            }
        }
        .navigationTitle("Freunde")
        .opaqueNavigationBar()
        .scrollEdgeEffectStyle(.hard, for: .top)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Aus Kontakten auswählen …", systemImage: "person.crop.circle.badge.plus", action: chooseFromContacts)
                        .accessibilityIdentifier(AccessibilityID.Friends.addFromContacts)
                    Button("Person ohne Kontakt anlegen", systemImage: "person.badge.plus") { showsAddSheet = true }
                        .accessibilityIdentifier(AccessibilityID.Friends.addWithoutContact)
                } label: {
                    Label("Hinzufügen", systemImage: "plus")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.addMenu)
            }
        }
        .sheet(isPresented: $showsPicker, onDismiss: presentChoice) {
            ContactSearchSheet(onFinish: finishPicking) {
                ContactPickerView(onFinish: finishPicking)
            }
            .modifier(UITestAppearance())
        }
        .sheet(isPresented: $showsAddSheet) {
            FriendAddSheet(onSave: { given, family, circle in
                environment.friends.addPerson(givenName: given, familyName: family, circle: circle)
                showsAddSheet = false
            }, onCancel: { showsAddSheet = false })
        }
        .sheet(item: $contactTarget) { target in
            FriendContactSheet(friendID: target.id, today: environment.friends.today)
                .modifier(UITestAppearance())
        }
        .sheet(item: $importDraft) { draft in
            FriendImportSheet(picked: draft.picked, onConfirm: { circle in confirmImport(draft, circle: circle) },
                              onCancel: { importDraft = nil })
        }
    }

    // MARK: List

    private func list(_ model: FriendsModel) -> some View {
        let search = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sections = model.sections.matchingNames(search)
        let nowLimit = search.isEmpty && !showsAllNow ? FriendLamp.visibleNowLimit : sections.now.count
        let visibleNow = sections.now.prefix(nowLimit)
        let hiddenCount = sections.now.count - visibleNow.count
        return List {
            if search.isEmpty { calendarSection }
            if !sections.now.isEmpty {
                Section {
                    ForEach(visibleNow) { row($0, model: model) }
                    if hiddenCount > 0 {
                        Button { withAnimation { showsAllNow = true } } label: {
                            let label = hiddenCount == 1 ? String(localized: "1 weitere Person zeigen")
                                : String(localized: "\(hiddenCount) weitere Personen zeigen")
                            FormActionLabel(verbatim: label, systemImage: "chevron.down")
                        }
                        .accessibilityIdentifier(AccessibilityID.Friends.showMore)
                    }
                } header: {
                    sectionHeading("Jetzt melden")
                }
            }
            section("Bald", sections.soon, model: model)
            section("Alles gut", sections.fine, model: model)
            section("Noch offen", sections.open, model: model)
            section("Pausiert", sections.paused, model: model)
        }
        .overlay {
            if !search.isEmpty && sections.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .adaptiveListSearch(text: $searchText, prompt: Text("Freunde durchsuchen"))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }

    private struct SuggestionRefresh: Hashable {
        let scope: FriendCalendarSuggestions.Scope
        let isActive: Bool
        let calendarRevision: Int
        let friendRevision: Int
    }

    private var suggestionScope: FriendCalendarSuggestions.Scope {
        let settings = environment.settings
        return .init(isEnabled: settings.friendCalendarSuggestionsEnabled,
                     hasCalendarAccess: environment.gateway.calendarAccessState == .fullAccess,
                     selectedCalendarIDs: settings.selectedCalendarIDs.map(Set.init), planCalendarID: settings.planCalendarID)
    }

    private var calendarSuggestions: FriendCalendarSuggestions {
        FriendCalendarSuggestions(store: environment.friendsStore, eventSearcher: environment.eventSearcher)
    }

    @ViewBuilder private var calendarSection: some View {
        if suggestionScope.canRead, displayedScope == suggestionScope, !suggestions.isEmpty {
            let friends = environment.friendsStore.friends()
            let names = suggestions.prefix(2).compactMap { suggestion in
                friends.first { $0.id == suggestion.friendID }?.displayName
            }
            Section {
                let reviewTitle = String(localized: "Treffen prüfen · \(suggestions.count)")
                Button { showsSuggestions.toggle() } label: {
                    HStack(spacing: 10) {
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: "calendar").foregroundStyle(.tint).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            WrappingTextLabel(text: reviewTitle, style: .headline)
                            if !showsSuggestions && !names.isEmpty {
                                WrappingTextLabel(text: names.joined(separator: " · "), style: .subheadline,
                                                  color: UIColor(Color.secondaryText))
                            }
                        }
                        Image(systemName: showsSuggestions ? "chevron.up" : "chevron.down")
                            .font(.caption.bold()).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("friends.reviewMeetings")
                .accessibilityValue(showsSuggestions ? Text("Geöffnet") : Text("Geschlossen"))
                if showsSuggestions {
                    ForEach(suggestions) { suggestion in
                        if let friend = friends.first(where: { $0.id == suggestion.friendID }) {
                            let givenName = FriendsModel.firstName(of: friend)
                            let sharesName = friends.contains {
                                $0.id != friend.id && FriendsModel.firstName(of: $0)
                                    .compare(givenName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                            }
                            calendarRow(suggestion, name: sharesName ? friend.displayName : givenName)
                        }
                    }
                    FriendCalendarExplanation()
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } header: {
                sectionHeading("Aus deinem Kalender")
            }
        }
    }

    private func calendarRow(_ suggestion: FriendEventSuggestion, name: String) -> some View {
        let calendar = environment.friendsStore.calendar
        let date = suggestion.start.formatted(
            Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated)
        )
        return VStack(alignment: .leading, spacing: 8) {
            Text("Am \(date) \(name) getroffen?")
                .font(.headline)
                .accessibilityIdentifier(AccessibilityID.Friends.calendarQuestion)
            if !suggestion.title.isEmpty {
                WrappingTextLabel(text: suggestion.title, style: .subheadline)
            }
            Button {
                _ = calendarSuggestions.accept(suggestion)
                suggestions.removeAll { $0.friendID == suggestion.friendID && $0.day == suggestion.day }
            } label: {
                Text("Als Treffen übernehmen")
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
                    .padding(8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(AccessibilityID.Friends.calendarAccept)
            Button {
                calendarSuggestions.decline(suggestion)
                suggestions.removeAll { $0.id == suggestion.id }
            } label: {
                Text("Nein")
                    .font(.body)
                    .foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(AccessibilityID.Friends.calendarDecline)
        }
    }

    private func sectionHeading(_ title: LocalizedStringResource) -> some View {
        WrappingTextLabel(text: String(localized: title), style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func section(_ title: LocalizedStringResource, _ entries: [FriendLampEntry], model: FriendsModel) -> some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries) { row($0, model: model) }
            } header: {
                sectionHeading(title)
            }
        }
    }

    @ViewBuilder private func row(_ entry: FriendLampEntry, model: FriendsModel) -> some View {
        if let data = model.rowData(for: entry) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    environment.pluginPath.append(.friend(data.id))
                } label: {
                    FriendRow(data: data)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(data.accessibilityLabel)
                .accessibilityValue(data.history)
                .accessibilityIdentifier(AccessibilityID.Friends.row(data.firstName))
                if data.level == .open {
                    // Nothing is dated yet: the button says what to do, next to the swipe.
                    Button { model.markSeenToday(data.id) } label: {
                        Label("Heute gesehen", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier(AccessibilityID.Friends.seenToday(data.firstName))
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button { model.markSeenToday(data.id) } label: {
                    Label("Heute gesehen", systemImage: "checkmark.circle")
                }
                .tint(.accentColor)
                Button { contactTarget = FriendContactTarget(id: data.id) } label: {
                    Label("Kontakt festhalten …", systemImage: "square.and.pencil")
                }
                .tint(.indigo)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if data.canSnooze {
                    Button { model.postpone(data.id) } label: { Label("Später", systemImage: "clock.arrow.circlepath") }
                        .tint(.orange)
                }
                Button { model.setPaused(data.id, !data.isPaused) } label: {
                    data.isPaused ? Label("Fortsetzen", systemImage: "play.circle") : Label("Pausieren", systemImage: "pause.circle")
                }
                .tint(.gray)
            }
            .contextMenu {
                Button("Heute gesehen", systemImage: "checkmark.circle") { model.markSeenToday(data.id) }
                Button("Kontakt festhalten …", systemImage: "square.and.pencil") { contactTarget = FriendContactTarget(id: data.id) }
                if data.canSnooze {
                    Button("Später (1 Woche)", systemImage: "clock.arrow.circlepath") { model.postpone(data.id) }
                }
                if data.isPaused {
                    Button("Fortsetzen", systemImage: "play.circle") { model.setPaused(data.id, false) }
                } else {
                    Button("Pausieren", systemImage: "pause.circle") { model.setPaused(data.id, true) }
                }
            }
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "person.2").font(.largeTitle).foregroundStyle(.secondaryText).accessibilityHidden(true)
                Text("Noch keine Freunde").font(.title3.weight(.semibold))
                Text("Wähle Menschen aus deinen Kontakten aus und halte fest, wann du sie zuletzt gesehen hast. Eine Ampel zeigt dir, bei wem es Zeit wäre, dich zu melden.")
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .multilineTextAlignment(.center)
                Button("Aus Kontakten auswählen …", systemImage: "person.crop.circle.badge.plus", action: chooseFromContacts)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier(AccessibilityID.Friends.emptyAddFromContacts)
                Button("Person ohne Kontakt anlegen", systemImage: "person.badge.plus") { showsAddSheet = true }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
    }

    // MARK: Taking people over

    private func chooseFromContacts() {
        showsPicker = true
    }

    private func finishPicking(_ picked: PickedContacts?) {
        choiceAfterPicker = picked
        showsPicker = false
    }

    private func presentChoice() {
        guard let choice = choiceAfterPicker else { return }
        choiceAfterPicker = nil
        if choice.contacts.isEmpty {
            // Everything chosen had no name: nothing to confirm, but the person should hear why nothing happened.
            showImportNotice(FriendImportReport(added: 0, updated: 0, skipped: choice.withoutName))
        } else {
            importDraft = FriendImportDraft(picked: choice)
        }
    }

    private func confirmImport(_ draft: FriendImportDraft, circle: FriendCircle) {
        var report = environment.friendsStore.importContacts(draft.picked.contacts, circle: circle)
        report.skipped += draft.picked.withoutName
        importDraft = nil
        showImportNotice(report)
    }

    private func showImportNotice(_ report: FriendImportReport) {
        let title = FriendText.importSummary(report)
        var notice = UndoCenter.Notice(title: title, action: {})
        notice.caption = "Freunde"
        notice.symbol = "person.2.fill"
        notice.showsAction = false
        notice.announcement = title
        environment.undo.show(notice)
    }
}

private struct FriendCalendarExplanation: View {
    @Environment(\.locale) private var locale

    var body: some View {
        WrappingTextLabel(
            text: String(localized: "Tagwerk gleicht die Namen deiner Freunde auf diesem Gerät mit Terminen der letzten 14 Tage ab.", locale: locale),
            color: UIColor(named: "TextSecondary") ?? .secondaryLabel,
            identifier: AccessibilityID.Friends.calendarExplanation)
    }
}
