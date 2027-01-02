import SwiftUI
import TagwerkCore

/// The shopping page: open items in category sections, checking off, the folded "Erledigt" section and the
/// input bar. It has no navigation stack of its own, so it can be pushed or shown in a sheet.
struct ShoppingListView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: ShoppingModel

    @State private var searchText = ""
    @State private var editing: ShoppingItem?
    @State private var showsCompleted = false
    @State private var preparingDeletion: Task<Void, Never>?
    @State private var pendingDeletion: ShoppingModel.DeletionPlan?
    /// The menu count includes completed items older than seven days. A confirmation has its own fixed count.
    @State private var completedTotal = 0
    @State private var showsCategories = false
    /// The line above the input field: feedback after adding or the text of a write error.
    @State private var notice: String?
    /// The item that gets the category typed into the "Neue Kategorie" dialog.
    @State private var newCategoryItem: ShoppingItem?
    @State private var newCategoryName = ""
    @State private var showsSortConsent = false
    @State private var showsRecipe = false
    @State private var showsSharePreview = false
    /// The running request to ChatGPT; cancelling it discards the answer.
    @State private var sorting: Task<Void, Never>?
    /// Identifies the running request, so a cancelled one cannot clear the state of its successor.
    @State private var sortingID: UUID?
    @State private var proposal: SortProposal?
    /// The card, preview and undo of "Artikel übersetzen"; created with the page, because it needs the environment.
    @State private var translation: ShoppingTranslationModel?
    @State private var showsTranslateConsent = false
    @Environment(\.scenePhase) private var scenePhase

    /// The proposal of one request, identifiable for the result sheet.
    private struct SortProposal: Identifiable {
        let id = UUID()
        let draft: ShoppingSortDraft
    }

    init(model: ShoppingModel) {
        self.model = model
    }

    private var categories: [ShoppingCategoryInfo] { environment.shoppingCategories.categories() }

    private var searchTerm: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var siriTipDone: Binding<Bool> {
        let settings = environment.settings
        return Binding(get: { settings.siriTipShoppingDone }, set: { settings.siriTipShoppingDone = $0 })
    }

    var body: some View {
        translationLayer
            .alert("Neue Kategorie", isPresented: newCategoryBinding) {
                TextField("Name", text: $newCategoryName)
                Button("Anlegen", action: createCategory)
                Button("Abbrechen", role: .cancel) {}
            }
            .confirmationDialog(deletionQuestion, isPresented: deletionPresented, titleVisibility: .visible,
                                presenting: pendingDeletion) { plan in
                if plan.scope == .completed {
                    Button("Entfernen", role: .destructive) { confirmDeletion(plan) }
                } else {
                    Button("Liste leeren", role: .destructive) { confirmDeletion(plan) }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { plan in
                Text(Self.remindersNotice(count: plan.count))
            }
            .onChange(of: environment.settings.shoppingListID) {
                cancelDeletion()
                refreshCompletedTotal()
            }
            .task {
                // A reason that arrived while the page was not shown is stale by now.
                model.undoFailure = nil
                if translation == nil {
                    translation = ShoppingTranslationModel(shopping: model, settings: environment.settings,
                                                           translator: environment.shoppingTranslator)
                }
                environment.shoppingCategories.seedIfNeeded()
                await model.reload()
                translation?.refreshOffer()
                completedTotal = await model.allCompletedCount()
            }
    }

    /// The page with the sheets and hooks of "Artikel übersetzen"; split from `body` to keep the modifier chains type-checkable.
    private var translationLayer: some View {
        pageWithSheets
            .sheet(isPresented: $showsTranslateConsent) {
                ShoppingSortConsentSheet(purpose: .translate) {
                    environment.settings.hasShoppingSortConsent = true
                    showsTranslateConsent = false
                    translate()
                } onDecline: {
                    showsTranslateConsent = false
                }
            }
            .sheet(item: Binding(get: { translation?.preview }, set: { if $0 == nil { translation?.discard() } })) { preview in
                if let draft = translation?.draft {
                    ShoppingTranslationResultSheet(preview: preview, language: environment.settings.contentLanguages.shoppingLanguage(),
                                                   draft: draft) { selected in
                        Task {
                            if let line = await translation?.apply(selected) { notice = line }
                        }
                    } onDiscard: {
                        translation?.discard()
                    }
                    .modifier(UITestAppearance())
                }
            }
            .overlay {
                if sorting != nil {
                    busyOverlay(title: "ChatGPT sortiert …", cancel: cancelSorting)
                } else if translation?.isTranslating == true {
                    busyOverlay(title: "ChatGPT übersetzt …") { translation?.cancel() }
                }
            }
            .onDisappear {
                cancelDeletion()
                cancelSorting()
                translation?.cancel()
            }
            .onChange(of: model.openItems.count) { translation?.refreshOffer() }
            .onChange(of: model.state) { translation?.refreshOffer() }
            .onChange(of: environment.settings.contentLanguages.shoppingLanguage()) { translation?.refreshOffer() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    translation?.refreshOffer()
                    refreshCompletedTotal()
                }
            }
            // The menu names the number of completed items, so it follows every check-off and removal.
            .onChange(of: model.completedItems.count) { refreshCompletedTotal() }
            .onChange(of: translation?.undoNoticeID) { old, new in syncUndoNotice(old: old, new: new) }
            .onChange(of: translation?.notice) { _, line in
                guard let line else { return }
                notice = line
                translation?.notice = nil
            }
    }

    private var pageWithSheets: some View {
        content
            .navigationTitle("Einkaufsliste")
            .onAppear { AppTelemetry.client.record(.shoppingOpen) }
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .scrollEdgeEffectStyle(.hard, for: .top)
            .toolbar {
                // Menu actions affect the whole shopping list, so they are available from the full list.
                if model.state == .ready && searchTerm.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { menu }
                }
                AssistantToolbarItems { .tasks }
            }
            .navigationDestination(isPresented: $showsCategories) {
                ShoppingCategoriesView(store: environment.shoppingCategories, model: model)
            }
            .sheet(item: $editing) { item in
                ShoppingItemSheet(model: model, item: item)
            }
            .sheet(isPresented: $showsSortConsent) {
                ShoppingSortConsentSheet {
                    environment.settings.hasShoppingSortConsent = true
                    showsSortConsent = false
                    sort()
                } onDecline: {
                    showsSortConsent = false
                }
            }
            .sheet(isPresented: $showsRecipe) {
                RecipeSheet(model: model) { notice = $0 }
            }
            .sheet(isPresented: $showsSharePreview) {
                ShoppingSharePreview(model: model)
            }
            .sheet(item: $proposal) { proposal in
                ShoppingSortResultSheet(draft: proposal.draft) { selected in
                    ShoppingSorter.apply(selected, categories: environment.shoppingCategories, model: model)
                    self.proposal = nil
                } onDiscard: {
                    self.proposal = nil
                }
                .modifier(UITestAppearance())
            }
    }

    // MARK: States

    @ViewBuilder private var content: some View {
        switch model.state {
        case .ready:
            list
                // The capsule ("N Artikel übersetzt", and any other notice while this page is on top) sits above the input bar
                // instead of floating over it; a host inside the bar's inset is placed above the bar.
                .undoCapsuleHost(.sheet)
                // "Rückgängig" of a check-off that could not reopen the item (it was removed meanwhile) says why above the input bar.
                .onChange(of: model.undoFailure) { _, text in
                    guard let text else { return }
                    notice = text
                    model.undoFailure = nil
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    ShoppingInputBar(model: model, notice: $notice)
                }
                .adaptiveListSearch(text: $searchText, prompt: Text("Artikel suchen"))
        case .accessDenied:
            ContentUnavailableView {
                Label("Kein Zugriff auf Erinnerungen", systemImage: "lock")
            } description: {
                Text("Erlaube Tagwerk in den iOS-Einstellungen den vollen Zugriff auf Erinnerungen.")
            } actions: {
                Button("Einstellungen öffnen") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        case .listMissing:
            ContentUnavailableView {
                Label("Liste verschwunden", systemImage: "questionmark.folder")
            } description: {
                Text("Die bisherige Liste gibt es nicht mehr.")
            } actions: {
                Button("Andere Liste wählen") { environment.pluginPath.append(.shoppingSettings) }
            }
        case .noList:
            ContentUnavailableView {
                Label("Keine Einkaufsliste", systemImage: "cart")
            } description: {
                Text("Wähle eine Erinnerungsliste als Einkaufsliste.")
            } actions: {
                Button("Liste wählen") { environment.pluginPath.append(.shoppingSettings) }
            }
        }
    }

    private enum ListAnchor: Hashable { case translationOffer }

    private var list: some View {
        ScrollViewReader { reader in
            shoppingSections
                .onChange(of: translation?.offer?.language) { _, language in
                    if language != nil && searchTerm.isEmpty {
                        reader.scrollTo(ListAnchor.translationOffer, anchor: .top)
                    }
                }
        }
    }

    private var shoppingSections: some View {
        List {
            let term = searchTerm
            if term.isEmpty {
                groupedSections
            } else {
                searchResults(for: term)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .listStyle(.insetGrouped)
        .refreshable {
            await model.reload()
            completedTotal = await model.allCompletedCount()
        }
    }

    @ViewBuilder private func searchResults(for term: String) -> some View {
        let open = model.openItems.filter { $0.name.localizedStandardContains(term) }
        let completed = model.completedItems.filter { $0.name.localizedStandardContains(term) }
        if open.isEmpty && completed.isEmpty {
            ContentUnavailableView("Keine Artikel gefunden", systemImage: "magnifyingglass")
        } else {
            if !open.isEmpty {
                Section("Offen") {
                    ForEach(open) { row($0).groupedListRow() }
                }
            }
            if !completed.isEmpty {
                Section("Erledigt") {
                    ForEach(completed) { row($0).groupedListRow() }
                }
            }
        }
    }

    @ViewBuilder private var groupedSections: some View {
        if let translation, let offer = translation.offer, translation.preview == nil {
            Section {
                ShoppingTranslationCard(offer: offer, isSignedIn: environment.ai.isSignedIn, onTranslate: startTranslating,
                                        onKeep: { translation.keepAsIs() })
                    .id(ListAnchor.translationOffer)
            }
        }
        Section {
            // SI3: shown once; renders nothing, and takes no height, when the shortcuts are not registered.
            if SiriTipPolicy.isVisible(done: environment.settings.siriTipShoppingDone) {
                SiriTip(intent: AddShoppingArticleIntent(), isDone: siriTipDone)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .environment(\.defaultMinListRowHeight, 0)
            }
            if model.openItems.isEmpty && model.completedItems.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "basket.fill")
                            .font(.title3)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundStyle(.teal)
                            .accessibilityHidden(true)
                        WrappingTextLabel(text: String(localized: "Was fehlt noch?"), style: .headline)
                            .accessibilityAddTraits(.isHeader)
                    }
                    WrappingTextLabel(text: String(localized: "Artikel eingeben und auf Plus tippen."),
                                      style: .subheadline, color: UIColor(Color.secondaryText))
                    WrappingTextLabel(text: String(localized: "\(model.listTitle ?? "") · Erinnerungen"),
                                      style: .footnote, color: UIColor(Color.secondaryText), identifier: "shopping.source")
                }
                .listRowInsets(EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 18))
            } else {
                WrappingTextLabel(text: String(localized: "\(model.openItems.count) offen · Liste „\(model.listTitle ?? "")“ in Erinnerungen"),
                                  style: .subheadline, color: UIColor(Color.secondaryText), identifier: "shopping.source")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
        }
        ForEach(model.sections) { section in
            Section {
                ForEach(section.items) { row($0).groupedListRow() }
            } header: {
                sectionHeader(section)
            }
        }
        if !model.completedItems.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $showsCompleted) {
                    ForEach(model.completedItems) { row($0).groupedListRow() }
                } label: {
                    Text("Erledigt · \(model.completedItems.count)").foregroundStyle(.secondaryText)
                }
            }
        }
    }

    private func sectionHeader(_ section: ShoppingSection) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            WrappingTextLabel(text: model.sectionTitle(for: section.categoryID), style: .subheadline,
                              color: UIColor(Color.secondaryText), bold: true)
                .accessibilityAddTraits(.isHeader)
            if section.categoryID == nil, environment.ai.isSignedIn {
                Button { startSorting() } label: {
                    Label("Sortieren", systemImage: "sparkles")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.assistantAccent)
                        .fixedSize(horizontal: true, vertical: true)
                        .textCase(nil)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("✦ Sortieren")
            }
        }
    }

    // MARK: Rows

    private func row(_ item: ShoppingItem) -> some View {
        HStack(spacing: 12) {
            Button {
                toggle(item)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(item.isCompleted ? Color.secondaryText : Color.accentColor)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            VStack(alignment: .leading, spacing: 2) {
                if item.isCompleted {
                    Text(item.name)
                        .strikethrough()
                        .foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    WrappingTextLabel(text: item.name)
                }
                if let quantity = item.quantity {
                    WrappingTextLabel(text: quantity, style: .subheadline, color: UIColor(Color.secondaryText))
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = item }
        .contextMenu { rowMenu(item) }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { delete(item) } label: { Label("Löschen", systemImage: "trash") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ShoppingInput.accessibilityLabel(item))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: item.isCompleted ? Text("Wieder öffnen") : Text("Abhaken")) { toggle(item) }
        .accessibilityAction(named: Text("Bearbeiten")) { editing = item }
        .accessibilityAction(named: Text("Löschen")) { delete(item) }
    }

    @ViewBuilder private func rowMenu(_ item: ShoppingItem) -> some View {
        let current = model.categoryID(of: item)
        Menu("Kategorie") {
            ForEach(categories) { category in
                Button {
                    model.setCategory(category.id, forItemID: item.id)
                } label: {
                    if category.id == current { Label(category.name, systemImage: "checkmark") } else { Text(category.name) }
                }
            }
            Button {
                model.setCategory(nil, forItemID: item.id)
            } label: {
                let other = environment.shoppingCategories.otherName()
                if current == nil { Label(other, systemImage: "checkmark") } else { Text(other) }
            }
            Divider()
            Button("Neue Kategorie …") {
                newCategoryName = ""
                newCategoryItem = item
            }
        }
        Button { editing = item } label: { Label("Bearbeiten", systemImage: "pencil") }
        Button(role: .destructive) { delete(item) } label: { Label("Löschen", systemImage: "trash") }
    }

    // MARK: Menu

    /// The menu "⋯" in three groups: adding and sharing, ordering, tidying up. The tidying entries carry the number of items they touch,
    /// and only "Liste leeren", the one with the larger damage, is red.
    private var menu: some View {
        let busy = sorting != nil || translation?.isTranslating == true
        let completedCount = Self.completedCount(total: completedTotal, shown: model.completedItems.count)
        let listCount = model.openItems.count + completedCount
        let listID = environment.settings.shoppingListID
        return Menu {
            Section {
                Button { showsRecipe = true } label: {
                    Label("Rezept hinzufügen …", systemImage: "fork.knife")
                    if !environment.ai.isSignedIn { Text("Anmeldung unter Einstellungen › KI") }
                }
                .disabled(!environment.ai.isSignedIn)
                Button { showsSharePreview = true } label: {
                    Label("Offene Artikel teilen …", systemImage: "square.and.arrow.up")
                }
                .disabled(!model.canShareOpenItems)
            }
            Section {
                let canUseLocal = !environment.ai.isSignedIn && environment.ai.hasLocalFallback
                let canSortOrTranslate = environment.ai.isSignedIn || canUseLocal
                Button(action: startSorting) {
                    Label(canUseLocal ? String(localized: "Lokal sortieren") : String(localized: "Mit ChatGPT sortieren"),
                          systemImage: canUseLocal ? "cpu" : "sparkles")
                    if canUseLocal {
                        Text("Lokal auf dem Gerät")
                    } else if !environment.ai.isSignedIn {
                        Text("Anmeldung unter Einstellungen › KI")
                    }
                }
                .disabled(!canSortOrTranslate || busy)
                Button(action: startTranslating) {
                    Label("Artikel übersetzen …", systemImage: "globe")
                    if environment.ai.isSignedIn {
                        Text(Self.translateSubtitle(environment.settings.contentLanguages.shoppingLanguage()))
                    } else if canUseLocal {
                        Text(Self.localTranslateSubtitle(environment.settings.contentLanguages.shoppingLanguage()))
                    } else {
                        Text("Anmeldung unter Einstellungen › KI")
                    }
                }
                .disabled(!canSortOrTranslate || model.openItems.isEmpty || busy)
                Button { showsCategories = true } label: { Label("Kategorien verwalten", systemImage: "list.bullet.indent") }
            }
            Section {
                Button { askDeletion(.completed, in: listID) } label: {
                    Label(Self.removeCompletedTitle(count: completedCount), systemImage: "checkmark.circle")
                }
                .disabled(completedCount == 0 || preparingDeletion != nil)
                .accessibilityIdentifier(AccessibilityID.Shopping.removeCompleted)
                Button(role: .destructive) { askDeletion(.entireList, in: listID) } label: {
                    Label(Self.clearListTitle(count: listCount), systemImage: "trash")
                }
                .disabled(listCount == 0 || preparingDeletion != nil)
                .accessibilityIdentifier(AccessibilityID.Shopping.clearList)
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Mehr")
    }

    // MARK: Clearing

    /// "Erledigte entfernen (5)": the menu entry. Without completed items there is no number; the entry is greyed out.
    static func removeCompletedTitle(count: Int) -> String {
        count > 0 ? String(localized: "Erledigte entfernen (\(count))") : String(localized: "Erledigte entfernen")
    }

    /// "Liste leeren (17) …": the menu entry; the dots announce the confirmation.
    static func clearListTitle(count: Int) -> String {
        count > 0 ? String(localized: "Liste leeren (\(count)) …") : String(localized: "Liste leeren …")
    }

    /// How many completed items the menu names: the total of the whole list, or the section "Erledigt" if that is larger (a
    /// check-off shows in the section before the total is read again).
    static func completedCount(total: Int, shown: Int) -> Int { max(total, shown) }

    /// "12 erledigte Artikel entfernen?"
    static func removeCompletedQuestion(count: Int) -> String {
        count == 1 ? String(localized: "1 erledigten Artikel entfernen?") : String(localized: "\(count) erledigte Artikel entfernen?")
    }

    /// "Gesamte Liste leeren? 20 Artikel werden gelöscht."
    static func clearListQuestion(count: Int) -> String {
        count == 1 ? String(localized: "Gesamte Liste leeren? 1 Artikel wird gelöscht.")
            : String(localized: "Gesamte Liste leeren? \(count) Artikel werden gelöscht.")
    }

    static func remindersNotice(count: Int) -> String {
        count == 1 ? String(localized: "Der Artikel verschwindet auch aus Apple Erinnerungen.")
            : String(localized: "Sie verschwinden auch aus Apple Erinnerungen.")
    }

    static func deletionNotice(_ report: ShoppingModel.DeletionReport) -> String? {
        guard report.skipped > 0 || report.failed > 0 else { return nil }
        return String(localized: "\(report.deleted) gelöscht, \(report.skipped) übersprungen, \(report.failed) fehlgeschlagen.")
    }

    private func refreshCompletedTotal() {
        Task { completedTotal = await model.allCompletedCount() }
    }

    private var deletionPresented: Binding<Bool> {
        Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
    }

    private var deletionQuestion: String {
        guard let plan = pendingDeletion else { return "" }
        return plan.scope == .completed ? Self.removeCompletedQuestion(count: plan.count) : Self.clearListQuestion(count: plan.count)
    }

    private func askDeletion(_ scope: ShoppingModel.DeletionScope, in listID: String?) {
        guard let listID, preparingDeletion == nil, pendingDeletion == nil else { return }
        preparingDeletion = Task {
            let plan = await model.prepareDeletion(scope, in: listID)
            guard !Task.isCancelled else { return }
            preparingDeletion = nil
            guard let plan else {
                notice = String(localized: "Die ursprüngliche Einkaufsliste ist nicht mehr ausgewählt oder verfügbar.")
                return
            }
            completedTotal = plan.completedCount
            guard plan.count > 0 else {
                notice = scope == .completed ? String(localized: "Es gibt keine erledigten Artikel.")
                    : String(localized: "Die Liste ist schon leer.")
                return
            }
            pendingDeletion = plan
        }
    }

    private func cancelDeletion() {
        preparingDeletion?.cancel()
        preparingDeletion = nil
        pendingDeletion = nil
    }

    private func confirmDeletion(_ plan: ShoppingModel.DeletionPlan) {
        Task {
            let report = await model.remove(plan, undo: environment.undo, didRestore: refreshCompletedTotal)
            if let message = Self.deletionNotice(report) { notice = message }
            completedTotal = await model.allCompletedCount()
        }
    }

    // MARK: Actions

    private func toggle(_ item: ShoppingItem) {
        AppTelemetry.client.record(.shoppingCheck)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        perform {
            if item.isCompleted { try await model.reopen(id: item.id) } else { try await model.checkOff(id: item.id) }
        }
    }

    private func delete(_ item: ShoppingItem) {
        perform { try await model.delete(id: item.id, undo: environment.undo) }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await operation()
            } catch {
                notice = TaskListModel.message(for: error)
            }
        }
    }

    private var newCategoryBinding: Binding<Bool> {
        Binding(get: { newCategoryItem != nil }, set: { if !$0 { newCategoryItem = nil } })
    }

    /// Creates the typed category at the end and puts the item into it at once.
    private func createCategory() {
        guard let item = newCategoryItem else { return }
        do {
            let category = try environment.shoppingCategories.add(name: newCategoryName)
            model.setCategory(category.id, forItemID: item.id)
        } catch let error as ShoppingCategoryRules.NameError {
            notice = ShoppingCategoriesView.message(for: error)
        } catch {
            notice = TaskListModel.message(for: error)
        }
    }

    // MARK: Sorting with ChatGPT

    private func busyOverlay(title: LocalizedStringKey, cancel: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            ProgressView(title)
            Button("Abbrechen", action: cancel)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    /// The first tap asks for consent; nothing is sent before the user agreed.
    private func startSorting() {
        let canUseLocal = !environment.ai.isSignedIn && environment.ai.hasLocalFallback
        guard (environment.ai.isSignedIn || canUseLocal), sorting == nil, translation?.isTranslating != true else { return }
        if canUseLocal || environment.settings.hasShoppingSortConsent { sort() } else { showsSortConsent = true }
    }

    private func sort() {
        let categories = categories
        let otherName = environment.shoppingCategories.otherName()
        let request = ShoppingSorter.request(sections: model.sections, assignments: environment.shoppingCategories.assignments(),
                                             categories: categories, otherName: otherName)
        guard !request.itemNames.isEmpty else {
            notice = String(localized: "Es gibt keine Artikel zum Sortieren.")
            return
        }
        let current = ShoppingSorter.currentCategories(sections: model.sections, categories: categories, otherName: otherName)
        let id = UUID()
        AppTelemetry.client.record(.shoppingSort)
        sortingID = id
        sorting = Task {
            defer { if sortingID == id { sorting = nil } }
            do {
                let result = try await environment.shoppingSorter.sort(request, current: current)
                // A cancelled request must not show a late answer.
                guard !Task.isCancelled else { return }
                // The follow-up sends the same names again and checks every answer against them.
                let sorter = environment.shoppingSorter
                let draft = ShoppingSortDraft(proposal: result, request: request, current: current) { request, current, proposal, pinned, focus, comment in
                    try await sorter.revise(request, current: current, proposal: proposal, pinned: pinned, focus: focus, comment: comment)
                }
                proposal = SortProposal(draft: draft)
            } catch let failure as ShoppingSorter.Failure {
                if !Task.isCancelled { notice = failure.message }
            } catch {
                // Cancelled by the user: nothing to report.
            }
        }
    }

    // MARK: Translating with ChatGPT

    /// "ins Englische, mit ChatGPT"
    static func translateSubtitle(_ language: VoiceLanguage) -> String {
        language == .english ? String(localized: "ins Englische, mit ChatGPT") : String(localized: "ins Deutsche, mit ChatGPT")
    }

    /// "ins Englische, lokal auf dem Gerät"
    static func localTranslateSubtitle(_ language: VoiceLanguage) -> String {
        language == .english
            ? String(localized: "ins Englische, lokal auf dem Gerät")
            : String(localized: "ins Deutsche, lokal auf dem Gerät")
    }

    /// "N Artikel übersetzt" with "Rückgängig" is a notice of the central `UndoCenter`: it stays on the topmost surface and its timer
    /// survives leaving this page. The model keeps the state the undo needs; the view hands the notice over when a rename happened and
    /// withdraws it when the state is cleared (undone).
    private func syncUndoNotice(old: UUID?, new: UUID?) {
        guard let new, let translation, !translation.undo.isEmpty else {
            if let old { environment.undo.dismiss(old) }
            return
        }
        let caption: LocalizedStringResource = environment.settings.contentLanguages.shoppingLanguage() == .english ? "Englisch" : "Deutsch"
        var notice = UndoCenter.Notice(id: new, title: String(localized: "\(translation.undo.count) Artikel übersetzt"),
                                       action: { [weak center = environment.undo] in
            Task {
                guard let line = await translation.undoLast(new), let center else { return }
                // The shopping page may have closed. Keep any newer action available.
                guard center.notice == nil else {
                    translation.notice = line
                    return
                }
                var result = UndoCenter.Notice(title: line, action: {})
                result.caption = "Übersetzung"
                result.symbol = "exclamationmark.triangle"
                result.showsAction = false
                result.titleLineLimit = nil
                center.show(result)
            }
        })
        notice.caption = caption
        notice.actionHint = "Stellt die alten Namen wieder her"
        notice.duration = 8
        notice.onExpire = { translation.capsuleExpired(new) }
        environment.undo.show(notice)
    }

    /// The first tap asks for the consent; nothing is sent before the user agreed.
    private func startTranslating() {
        let canUseLocal = !environment.ai.isSignedIn && environment.ai.hasLocalFallback
        guard (environment.ai.isSignedIn || canUseLocal), sorting == nil, translation?.isTranslating != true else { return }
        if canUseLocal || environment.settings.hasShoppingSortConsent { translate() } else { showsTranslateConsent = true }
    }

    private func translate() {
        AppTelemetry.client.record(.shoppingTranslate)
        Task { await translation?.translate() }
    }

    private func cancelSorting() {
        sorting?.cancel()
        sorting = nil
        sortingID = nil
    }
}

/// Keep the text under review stable. A changed list requires a fresh preview.
private struct ShoppingSharePreview: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let model: ShoppingModel
    @State private var preview: ShoppingShareText?

    var body: some View {
        let currentText = model.shareText
        NavigationStack {
            ScrollView {
                if let preview, preview == currentText {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(verbatim: preview.text)
                            .accessibilityIdentifier("shopping.sharePreview")
                        if preview.omittedQuantity {
                            Text("Mehrzeilige Notizen und unklare Mengenangaben werden ausgelassen.")
                                .font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                } else {
                    ProgressView().padding()
                }
            }
            .navigationTitle("Vorschau")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                }
                if let preview, preview == currentText {
                    ToolbarItem(placement: .confirmationAction) {
                        ShareLink(item: preview.text) { Label("Teilen", systemImage: "square.and.arrow.up") }
                            .labelStyle(.iconOnly)
                            .accessibilityLabel("Teilen")
                            .accessibilityShowsLargeContentViewer()
                    }
                }
            }
        }
        .formSheetPresentation()
        .task {
            await model.reload()
            guard !Task.isCancelled else { return }
            guard let text = model.shareText else { dismiss(); return }
            preview = text
        }
        .onChange(of: currentText) { _, text in
            if let preview, text != preview { dismiss() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { dismiss() }
        }
    }
}
