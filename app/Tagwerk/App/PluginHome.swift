import SwiftUI
import TagwerkCore

struct PluginHome: View {
    @Environment(AppEnvironment.self) private var environment
    private func manageModules() {
        environment.openSettings(SettingsTarget(path: SettingsDestination.modules.path, anchor: nil))
    }

    var body: some View {
        NavigationStack(path: Bindable(environment).pluginPath) {
            List {
                if environment.modules.isEnabled(.alarm) {
                    NavigationLink { WakeList() } label: { WakeCard() }
                        .listRowBackground(Color(.secondarySystemGroupedBackground))
                }
                TasksEntrySection(plugins: true)
                Section {
                    Button(action: manageModules) {
                        HStack(spacing: 12) {
                            Image(systemName: "slider.horizontal.3")
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                            AdaptiveValueRow {
                                Text("Module verwalten").foregroundStyle(.primary)
                            } value: {
                                Text("\(environment.modules.enabledCount) von \(AppModule.allCases.count) Modulen aktiv")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("plugins.manageModules")
                }
            }
            .contentMargins(.top, 12, for: .scrollContent)
            // The final tile must scroll above a notice carried over from another tab.
            .undoCapsuleHost(.sheet)
            .navigationTitle("Plugins")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .scrollEdgeEffectStyle(.hard, for: .top)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Module verwalten", systemImage: "slider.horizontal.3", action: manageModules)
                        .labelStyle(.iconOnly)
                        .accessibilityShowsLargeContentViewer()
                        .accessibilityIdentifier("plugins.modulesShortcut")
                }
                ToolbarItem(placement: .topBarTrailing) { SearchButton() }
            }
            .navigationDestination(for: TasksDestination.self) { DestinationPage(destination: $0) }
            .task {
                if environment.modules.isEnabled(.shopping) {
                    await environment.shopping.reload()
                }
            }
        }
    }
}

struct DestinationPage: View {
    @Environment(AppEnvironment.self) private var environment
    let destination: TasksDestination
    var body: some View {
        page.onAppear {
            switch destination {
            case .projectProgressOverview: AppTelemetry.client.record(.projectsOverview)
            case .projectProgress: AppTelemetry.client.record(.projectsDetail)
            case .projectBoard: AppTelemetry.client.record(.projectsBoard)
            case .gitHubInbox where environment.isGitHubActive: AppTelemetry.client.record(.inboxGithub)
            case .gitHubPersonalInbox where environment.isGitHubActive: AppTelemetry.client.record(.inboxPersonal)
            case .jiraInbox where environment.activeJiraInboxSource != nil: AppTelemetry.client.record(.inboxJira)
            default: break
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch destination {
        case .decisions: DecisionsPage()
        case .counter:
            if environment.modules.isEnabled(.counter) { CounterPage() }
        case .studyGoals:
            if environment.modules.isEnabled(.studyGoals) { StudyGoalsPage() }
        case .recall:
            if environment.modules.isEnabled(.recall) { RecallPage() }
        case .books: BooksPage()
        case .shopping: ShoppingListView(model: environment.shopping)
        case .shoppingSettings: ShoppingSettingsView()
        case .shoppingCategories:
            ShoppingCategoriesView(store: environment.shoppingCategories, model: environment.shopping)
        case .notes: NotesFoldersView(store: environment.notes)
        case .notesFolder(let scope): NotesListView(store: environment.notes, scope: scope)
        case .note(let id): NoteEditorView(noteID: id, store: environment.notes)
        case .morningDay(let day): MorningDayView(day: day)
        case .projectProgressOverview: ProjectProgressOverviewView()
        case .undatedInbox: UndatedInboxView()
        case .gitHubInbox:
            if environment.isGitHubActive { GitHubInboxView().id(environment.gitHub.account) }
        case .gitHubPersonalInbox:
            if environment.isGitHubActive { GitHubPersonalInboxView().id(environment.gitHub.account) }
        case .jiraInbox:
            if let source = environment.activeJiraInboxSource {
                JiraInboxView(source: source).id(ObjectIdentifier(source))
            }
        case .projectProgress(let reference): ProjectProgressDetailView(reference: reference)
        case .projectBoard(let reference): ProjectBoardView(reference: reference)
        case .readingPlan: BibleReadingPlanPage()
        case .friends: FriendsListPage()
        case .friend(let id): FriendDetailPage(friendID: id)
        case .finance(let page): FinancePageView(page: page)
        }
    }
}
