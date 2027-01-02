import Foundation
import TagwerkCore

/// Pages pushed onto the navigation stack of the "Aufgaben" tab (phase 5).
enum TasksDestination: Hashable {
    case decisions
    case books
    case counter
    case learning
    case learningFolders
    case learningFolder(UUID)
    case studyGoals
    case recall
    case shopping
    case shoppingSettings
    case shoppingCategories
    case notes
    case notesFolder(NotesScope)
    case note(UUID)
    /// A day of "Tagesstart" that only has gratitude and no note.
    case morningDay(PlanDay)
    /// The overview of all projects (#332).
    case projectProgressOverview
    case gitHubInbox
    case gitHubPersonalInbox
    case undatedInbox
    case jiraInbox

    /// Discard descendants together with a revoked link, including any open note editor.
    func closesLearningRoute(disabling module: AppModule, learningEnabled: Bool) -> Bool {
        switch self {
        case .learning: !learningEnabled
        case .learningFolders, .learningFolder: module == .notes || !learningEnabled
        case .studyGoals: module == .studyGoals
        case .recall: module == .recall
        default: false
        }
    }

    static func inboxes(github: Bool, jira: Bool) -> [Self] {
        var entries: [Self] = []
        if github { entries.append(.gitHubInbox) }
        if jira { entries.append(.jiraInbox) }
        return entries
    }

    /// The page of one project (#332); also the target of the project hits of the global search.
    case projectProgress(ProjectProgressReference)
    /// The board of one project (#355), opened from the row "Board" on its page.
    case projectBoard(ProjectProgressReference)
    /// The overview of the Bible reading plan (#239), opened from the row "Leseplan" in the Bible Study folder.
    case readingPlan
    /// The list of the friends with their lamp (#427), opened from the row "Freunde".
    case friends
    /// The page of one friend.
    case friend(UUID)
    /// A page of the finance area (the overview, later its other pages); the shell of `FinancePageView` guards all of them with the lock.
    case finance(FinancePage)
}
