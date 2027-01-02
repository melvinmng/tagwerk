import SwiftUI
import GitHubKit
import TagwerkCore

/// Keep the same subviews while Dynamic Type moves the priority from the title to
/// the end of the details. This lets UIKit update its font on the original label.
private struct TaskRowLayout: Layout {
    let stacked: Bool
    let hasPriority: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal, subviews, in: nil)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(proposal, subviews, in: bounds)
    }

    private func arrange(_ proposal: ProposedViewSize, _ views: Subviews, in bounds: CGRect?) -> CGSize {
        guard let title = views.first else { return .zero }
        let badge = hasPriority && !stacked ? views.last : nil
        let badgeSize = badge?.sizeThatFits(.unspecified) ?? .zero
        let reserved = badgeSize.width == 0 ? 0 : badgeSize.width + 12
        let proposedWidth = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let titleWidth = proposedWidth.map { max(0, $0 - reserved) }
        let titleProposal = ProposedViewSize(width: titleWidth, height: nil)
        let heading = title.sizeThatFits(titleProposal)
        let width = proposedWidth ?? heading.width + reserved
        let detailProposal = ProposedViewSize(width: width, height: nil)
        let items = views.dropFirst().dropLast(badge == nil ? 0 : 1)
        let flow = WrappingRowLayout(spacing: 8).rows(width: width, sizes: items.map { $0.sizeThatFits(detailProposal) })
        let top = max(heading.height, badgeSize.height) + (stacked ? 6 : 2)
        if let bounds {
            title.place(at: bounds.origin, proposal: titleProposal)
            badge?.place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: .unspecified)
            for (item, point) in zip(items, flow.origins) {
                item.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + top + point.y),
                           proposal: detailProposal)
            }
        }
        return CGSize(width: width, height: top + flow.size.height)
    }
}

/// One task in the list: completion circle, title, due date, container and priority.
struct TaskRow: View {
    let item: TaskItem
    let section: TaskSection
    let now: Date
    let calendar: Calendar
    var isReadOnly = false
    var isSelecting = false
    /// Repeating task (reminder or local): marked with ↻ (design §13.8).
    var isRecurring = false
    /// Own reminders, only while they differ from the default (plan g1, ER4b).
    var reminderMark: ReminderMark?
    /// The waiting mark of the task ("Warte auf"); `nil` without one.
    var waiting: WaitingBadge?
    /// The badge stands in place of the due date (the sections "Nachfassen" and "Warte auf"); otherwise it follows the details.
    var waitingLeads = false
    /// The named accessibility actions of "Warte auf" (entries of the menu); `nil` offers none.
    var waitingActions: WaitingRowActions?
    /// Only the task list supplies this link. Search provides its own menu and VoiceOver actions.
    var issueLink: TaskIssueLink?
    /// Title with highlighted passages (search); replaces the plain title, the issue number stays in front.
    var titleText: AttributedString?
    let onOpen: () -> Void
    let onComplete: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var stacked: Bool { typeSize >= .xxLarge }

    private var rowLayout: AnyLayout {
        if isSelecting {
            return AnyLayout(AdaptiveValueLayout(typeSize: typeSize, stackedAlignment: .trailing))
        }
        return AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    }

    var body: some View {
        // In edit mode the list already draws a selection circle on the leading edge.
        // Keep the separate completion action on the other side of the title.
        rowLayout {
            if !isSelecting {
                completionButton.touchTargetInset(horizontal: stacked ? 6 : 10, vertical: stacked ? 0 : 9)
            }

            Button(action: onOpen) {
                TaskRowLayout(stacked: stacked, hasPriority: item.priority != nil) {
                    titleLine
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: stacked ? 44 : 26, alignment: .topLeading)
                    details
                    priorityMark
                }
                .frame(minHeight: 44, alignment: .top)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(TaskRowText.accessibilityLabel(item: item, isRecurring: isRecurring, now: now, calendar: calendar,
                                                               reminderMark: reminderMark, waiting: waiting?.spoken))
            .accessibilityAction(named: completionActionName, completionAction)
            .waitingRowActions(waitingActions)
            .accessibilityActions {
                if let issueLink { TaskIssueLinkButtons(link: issueLink) }
            }
            .accessibilityIdentifier(AccessibilityID.Tasks.row(item.title))
            .accessibilitySortPriority(1)

            if isSelecting { completionButton }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
    }

    private var completionActionName: Text {
        if isReadOnly { return item.id.source == .jira ? Text("Nur lesbar, Jira offline") : Text("Nur lesbar, GitHub offline") }
        if !item.canToggleCompletion { return item.id.source == .github ? Text("Issue öffnen") : Text("Jira-Workflow anzeigen") }
        return isSelecting ? Text("Erledigen") : Text("Erledigt")
    }

    private var completionAction: () -> Void {
        isSelecting || item.canToggleCompletion ? onComplete : onOpen
    }

    private var completionLabel: Text {
        if isReadOnly || !item.canToggleCompletion { return completionActionName }
        return isSelecting ? Text("„\(item.title)“ erledigen") : Text("„\(item.title)“ abhaken")
    }

    private var completionButton: some View {
        Button(action: completionAction) {
            if isSelecting {
                Group {
                    if !isReadOnly && item.canToggleCompletion {
                        Text("Erledigen")
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    } else {
                        Image(systemName: isReadOnly ? "icloud.slash" : "arrow.triangle.branch")
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isReadOnly ? Color.secondaryText : Color.accentColor)
                .frame(minWidth: 32, minHeight: 32)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                .touchTargetLabel()
            } else {
                Image(systemName: isReadOnly ? "circle.dashed" : item.canToggleCompletion ? "circle" : "arrow.triangle.branch")
                    .font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(.secondaryText)
                    .opacity(isReadOnly ? 0.45 : 1)
                    .touchTargetLabel()
            }
        }
        .fixedSize()
        .accessibilityLabel(completionLabel)
        .accessibilityIdentifier(AccessibilityID.Tasks.completion(item.title))
    }

    @ViewBuilder private var details: some View {
        Group {
            if let waiting, waitingLeads { WaitingBadgeLabel(badge: waiting) }
            if let due = item.due, !(waiting != nil && waitingLeads) {
                HStack(spacing: 4) {
                    if isRecurring { recurrenceMark }
                    WrappingTextLabel(text: DueText.text(due, now: now, calendar: calendar), style: .caption1,
                                      color: UIColor(dueColor), compact: true)
                }
            } else if isRecurring {
                recurrenceMark
            }
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(hex: item.container.colorHex) ?? .accentColor)
                    .frame(width: 7, height: 7)
                WrappingTextLabel(text: item.id.source == .github ? "GitHub · " + item.container.name : item.container.name,
                                  style: .caption1, color: UIColor(Color.secondaryText), compact: true)
            }
            if let status = item.statuses.first?.current, item.id.source == .jira {
                Text(verbatim: status)
            }
            if item.isUnassignedGitHubIssue {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                        .imageScale(.small).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityHidden(true)
                    WrappingTextLabel(text: String(localized: "Unzugewiesen"), style: .caption1,
                                      color: UIColor(Color.orangeText), compact: true)
                }
                .foregroundStyle(.orangeText)
            }
            if let progress {
                Label(TaskRowText.statusText(progress), systemImage: "circle.lefthalf.filled")
                    .labelStyle(.titleAndIcon).imageScale(.small)
            }
            if let reminderMark {
                switch reminderMark {
                case .custom(let count):
                    Label("\(count)", systemImage: "bell.fill").labelStyle(.titleAndIcon).imageScale(.small)
                case .none:
                    Image(systemName: "bell.slash").imageScale(.small)
                }
            }
            if let waiting, !waitingLeads { WaitingBadgeLabel(badge: waiting) }
        }
        .font(.caption)
        .foregroundStyle(.secondaryText)
    }

    private var recurrenceMark: some View {
        Image(systemName: "arrow.trianglehead.2.clockwise").accessibilityLabel("wiederkehrend")
    }

    @ViewBuilder private var priorityMark: some View {
        if let priority = item.priority {
            WrappingTextLabel(text: priority.label, style: .caption1, compact: true, digitWeight: .semibold)
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
        }
    }

    @ViewBuilder private var titleLine: some View {
        if let titleText {
            Text("\(issuePrefix)\(titleText)")
        } else {
            WrappingTextLabel(text: displayTitle)
        }
    }

    /// "#42 " for GitHub issues, otherwise empty.
    private var issuePrefix: String {
        if let key = item.jiraKey { return key + " " }
        guard item.id.source == .github, let number = item.url?.lastPathComponent, Int(number) != nil else { return "" }
        return "#\(number) "
    }

    /// GitHub issues show their number, as in "#42 Login-Fehler beheben".
    private var displayTitle: String {
        issuePrefix + item.title
    }

    /// GitHub issues in work show the stage of their project (GH4c).
    private var progress: GitHubMapping.ProgressStatus? {
        item.id.source == .github ? GitHubMapping.progressStatus(of: item.statuses) : nil
    }

    private var dueColor: Color {
        switch section {
        case .overdue: .redText
        case .today: .orangeText
        default: .secondaryText
        }
    }
}

/// The spoken text of a task row: title, due date, repeat, priority, list, project status and own reminders, in this order.
enum TaskRowText {
    static func accessibilityLabel(item: TaskItem, isRecurring: Bool, now: Date, calendar: Calendar,
                                   reminderMark: ReminderMark? = nil, waiting: String? = nil, locale: Locale = .current) -> String {
        var parts = [item.title]
        if let key = item.jiraKey { parts += [key] + item.statuses.compactMap(\.current) }
        if let due = item.due {
            let dueText = DueText.text(due, now: now, calendar: calendar, locale: locale)
            parts.append(String(localized: "fällig \(dueText)"))
        }
        if isRecurring { parts.append(String(localized: "wiederkehrend")) }
        if let priority = item.priority { parts.append(String(localized: "Priorität \(priority.rawValue)")) }
        parts.append(item.container.name)
        if item.isUnassignedGitHubIssue { parts.append(String(localized: "Unzugewiesen")) }
        if item.id.source == .github, let progress = GitHubMapping.progressStatus(of: item.statuses) {
            switch progress {
            case .stage(let name): parts.append(String(localized: "Status \(name)"))
            case .several: parts.append(statusText(progress))
            }
        }
        if let reminderMark { parts.append(reminderText(reminderMark)) }
        if let waiting { parts.append(waiting) }
        return parts.joined(separator: ", ")
    }

    /// "3 eigene Erinnerungen", "1 eigene Erinnerung" or "keine Erinnerungen".
    static func reminderText(_ mark: ReminderMark) -> String {
        switch mark {
        case .custom(let count): count == 1 ? String(localized: "1 eigene Erinnerung") : String(localized: "\(count) eigene Erinnerungen")
        case .none: String(localized: "keine Erinnerungen")
        }
    }

    /// The stage in work, or the count of different stages: "In Progress", "2 Status".
    static func statusText(_ status: GitHubMapping.ProgressStatus) -> String {
        switch status {
        case .stage(let name): name
        case .several(let count): String(localized: "\(count) Status")
        }
    }
}
