import SwiftUI
import GitHubKit
import TagwerkCore

/// Keep the same subviews while Dynamic Type moves the priority from the title to
/// the end of the details. This lets UIKit update its font on the original label.
private struct TaskRowLayout: Layout {
    let stacked: Bool
    let hasPriority: Bool
    let inset: CGFloat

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
        let leading: CGFloat = stacked ? 0 : inset
        let detailWidth = max(0, width - leading)
        let detailProposal = ProposedViewSize(width: detailWidth, height: nil)
        let items = views.dropFirst().dropLast(badge == nil ? 0 : 1)
        let flow = WrappingRowLayout(spacing: 8).rows(width: detailWidth, sizes: items.map { $0.sizeThatFits(detailProposal) })
        let top = max(heading.height, badgeSize.height) + (stacked ? 6 : 2)
        if let bounds {
            title.place(at: bounds.origin, proposal: titleProposal)
            badge?.place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: .unspecified)
            for (item, point) in zip(items, flow.origins) {
                item.place(at: CGPoint(x: bounds.minX + leading + point.x, y: bounds.minY + top + point.y),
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
    /// Title with highlighted passages (search); replaces the plain title, the issue number stays in front.
    var titleText: AttributedString?
    let onComplete: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var stacked: Bool { typeSize >= .xxLarge }

    var body: some View {
        let completionWidth: CGFloat = stacked ? 32 : 24
        let gap: CGFloat = 12
        TaskRowLayout(stacked: stacked, hasPriority: item.priority != nil, inset: completionWidth + gap) {
            HStack(alignment: .top, spacing: gap) {
                Button(action: onComplete) {
                    Image(systemName: isReadOnly ? "circle.dashed" : "circle")
                        .font(.title3)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.secondaryText)
                        .opacity(isReadOnly ? 0.45 : 1)
                        .touchTargetLabel()
                }
                .buttonStyle(.plain)
                .fixedSize()
                .touchTargetInset(horizontal: (44 - completionWidth) / 2, vertical: stacked ? 0 : 9)
                .accessibilityLabel(isReadOnly ? "Nur lesbar, GitHub offline" : "Erledigt")

                titleLine
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            details
            priorityMark
        }
        .frame(minHeight: 44, alignment: .top)
        .contentShape(Rectangle())
        // One element per row (screen reader, Voice Control, audit): the circle, due date, priority and list were
        // separate elements. The circle stays a button for touch; "Erledigt" is an action of the row.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TaskRowText.accessibilityLabel(item: item, isRecurring: isRecurring, now: now, calendar: calendar,
                                                           reminderMark: reminderMark, waiting: waiting?.spoken))
        .accessibilityAddTraits(.isButton)
        // The first button is the completion circle. The row itself must open the
        // task even if the title and metadata grow to several lines.
        .accessibilityActivationPoint(.center)
        .accessibilityAction(named: Text(isReadOnly ? "Nur lesbar, GitHub offline" : "Erledigt"), onComplete)
        .waitingRowActions(waitingActions)
        .accessibilityIdentifier(AccessibilityID.Tasks.row(item.title))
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
                WrappingTextLabel(text: item.container.name, style: .caption1, color: UIColor(Color.secondaryText), compact: true)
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
        guard item.id.source == .github, let number = item.url?.lastPathComponent, Int(number) != nil else { return "" }
        return "#\(number) "
    }

    /// GitHub issues show their number, as in "#42 Login-Fehler beheben".
    private var displayTitle: String {
        guard item.id.source == .github, let number = item.url?.lastPathComponent, Int(number) != nil else { return item.title }
        return "#\(number) \(item.title)"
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
        if let due = item.due {
            let dueText = DueText.text(due, now: now, calendar: calendar, locale: locale)
            parts.append(String(localized: "fällig \(dueText)"))
        }
        if isRecurring { parts.append(String(localized: "wiederkehrend")) }
        if let priority = item.priority { parts.append(String(localized: "Priorität \(priority.rawValue)")) }
        parts.append(item.container.name)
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
