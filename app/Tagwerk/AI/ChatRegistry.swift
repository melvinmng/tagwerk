import AIKit
import Foundation
import TagwerkCore

/// One read boundary for all conversational entry points. Writes retain the originating chat's action cards.
@MainActor
final class ChatRegistry: ToolHandler {
    let base: AppTools
    let handler: ToolHandler
    let sharing: ChatSharing
    weak var owner: AssistantModel?
    private struct Delivery {
        let generation: Int
        let areas: [ChatArea]
        let index: Int
        let project: ChatProjectSummary?
    }
    private var deliveries: [String: Delivery] = [:]
    private static let unavailable = #"{"error":"Data not shared. Continue without it. Do not retry."}"#
    private static let expired = #"{"status":"expired"}"#
    private static let invalidSummary = AppTools.error("Invalid scope. Use one metric, at most 31 days or up to five meals in seven days, ending no later than today.")
    private static let unclearProject = AppTools.error("No unique visible project. Ask for the exact name and source, or have the user check the task list and access.")

    init(owner: AssistantModel, handler: ToolHandler) {
        self.owner = owner
        self.handler = handler
        self.base = owner.tools
        self.sharing = owner.sharing
    }

    var definitions: [ToolDefinition] {
        var result = handler.definitions
        let existing = Set(result.map(\.name))
        result += base.definitions.filter { base.kind(of: $0.name) == .read && !existing.contains($0.name) }
        if base.offersNotes, !(handler is NoteChatTools), owner?.noteTools != nil {
            result.append(NoteChatTools.listNotesDefinition)
        }
        if owner?.task != nil {
            result.append(AppTools.tool("current_task", "Details of the selected task including issue discussion when connected.", [:]))
        }
        if case .note = owner?.context, base.offersNotes {
            result.append(AppTools.tool("current_note", "Read the selected note.", [:]))
        }
        result.append(AppTools.tool("current_plan", "Currently loaded schedule, task effort and remaining time.", [:]))
        return result + ChatDayData.definitions + ChatSummaryQuery.definitions
    }

    func kind(of name: String) -> ToolKind {
        if Self.isRead(name) { return .read }
        return handler.kind(of: name)
    }

    static func isRead(_ name: String) -> Bool {
        AppTools.readTools.contains(name) || TaskChatTools.repositoryTools.contains(name)
            || ["current_task", "current_note", "current_plan", "get_goal_data", "list_notes"].contains(name)
            || ChatDayData.definitions.contains { $0.name == name }
            || ChatSummaryQuery.definitions.contains { $0.name == name }
    }

    func showsActivity(_ name: String) -> Bool { handler.showsActivity(name) }

    func storedForm(of call: ToolCall, output: String?) -> (arguments: String, output: String?) {
        if call.name == "list_notes", let notes = owner?.noteTools { return notes.storedForm(of: call, output: output) }
        if ["read_note", "get_goal_data"].contains(call.name) { return handler.storedForm(of: call, output: output) }
        if Self.isRead(call.name) { return ("{}", output.map { _ in Self.expired }) }
        return handler.storedForm(of: call, output: output)
    }

    static func areas(for name: String, args: AppTools.Arguments) -> [ChatArea] {
        switch name {
        case "read_nutrition", "find_food": return [.nutrition]
        case "read_nutrition_period": return [.nutritionReview]
        case "read_top_meals": return [.mealDetails]
        case "read_project_summary": return [.projectSummary]
        case "read_training": return [.training]
        case "read_weight": return [.weight]
        case "read_focus": return [.focus]
        case "read_habits": return [.habits]
        case "read_routines": return [.routines]
        case "get_goal_data": return [.goalPackage]
        case "list_tasks", "get_task", "current_task": return [.tasks]
        case "list_calendars", "list_events": return [.calendar]
        case "plan_period", "current_plan": return [.tasks, .calendar]
        case "list_shopping": return [.shopping]
        case "current_note", "list_notes", "read_note": return [.notes]
        case "list_github_targets", "list_assignees": return [.repository]
        case "list_jira_targets", "search_jira", "read_jira_comments", "read_jira_related", "list_jira_assignees": return [.jira]
        case "search":
            var areas: [ChatArea]
            switch args.string("kind") {
            case "tasks": areas = [.tasks]
            case "events": areas = [.calendar]
            default: areas = [.tasks, .calendar, .shopping, .notes]
            }
            if args.bool("github_online") == true { areas.append(.repository) }
            return areas
        default: return TaskChatTools.repositoryTools.contains(name) ? [.repository] : []
        }
    }

    private func detail(_ name: String, args: AppTools.Arguments, day: PlanDay, area: ChatArea) -> String {
        let date = day.startDate(in: base.planning.calendar).formatted(date: .abbreviated, time: .omitted)
        switch name {
        case "read_nutrition":
            switch args.string("scope") {
            case "goals": return String(localized: "Ernährungsziele und Trinkziel am \(date)")
            case "totals": return String(localized: "Erfasste Nährwerte und Trinkmenge am \(date)")
            default: return String(localized: "Nährwerte, Trinkmenge und Tagesziele am \(date)")
            }
        case "find_food": return String(localized: "Gespeicherte Lebensmittel und ihre Nährwerte")
        case "read_training", "read_weight", "read_focus", "read_habits", "read_routines": return "\(area.title) · \(date)"
        case "list_events":
            let range = [args.string("from"), args.string("to")].compactMap { $0 }.joined(separator: " – ")
            return String(localized: "Termine mit Titel, Kalender und Uhrzeit · \(range)")
        case "get_goal_data":
            guard let package = owner?.goalTools?.session?.package else { return area.title }
            let groups = GoalDataGroup.allCases.filter { package.jsonObject[$0.jsonKey] != nil }.map(\.activityName)
            return groups.joined(separator: ", ")
        case "get_repository_file": return args.string("path") ?? area.title
        case "get_repository_readme": return "README"
        case "search_repository", "search_jira": return args.string("query") ?? area.title
        case "get_issue_comments", "read_jira_comments": return String(localized: "Kommentare zum Vorgang")
        case "list_assignees", "list_jira_assignees": return String(localized: "Zuweisbare Personen")
        case "list_jira_targets", "list_github_targets": return String(localized: "Verfügbare Projekte und Ziele")
        case "list_calendars": return String(localized: "Kalendernamen und Schreibrechte")
        case "list_tasks": return String(localized: "Offene Aufgaben mit Fristen, Aufwand und Priorität")
        case "current_task": return String(localized: "Ausgewählte Aufgabe mit Beschreibung und Issue-Diskussion")
        case "get_task": return String(localized: "Aufgabendetails mit Notizen und Links")
        case "read_note", "current_note": return String(localized: "Vollständiger Text der angefragten Notizen")
        case "list_notes": return String(localized: "Notiztitel und Ordner")
        case "search": return String(localized: "Suchtreffer für „\(args.string("query") ?? "")“")
        case "current_plan", "plan_period": return String(localized: "Tagesplanung mit Auslastung und Zeitblöcken")
        case "list_shopping": return String(localized: "Artikel, Mengen und Kategorien")
        default: return area.title
        }
    }

    func run(_ call: ToolCall) async -> String {
        guard definitions.contains(where: { $0.name == call.name }),
              let object = try? JSONSerialization.jsonObject(with: call.arguments) as? [String: Any],
              let owner else { return Self.unavailable }
        let args = AppTools.Arguments(object)
        guard sharing.active, !Task.isCancelled else { return Self.unavailable }
        if kind(of: call.name) == .write && call.name != "plan_period" { return await handler.run(call) }
        var areas = Self.areas(for: call.name, args: args)
        if call.name == "current_task", owner.task?.id.source == .github { areas.append(.repository) }
        guard !areas.isEmpty else { return Self.unavailable }
        let summary: ChatSummaryQuery?
        if ChatSummaryQuery.definitions.contains(where: { $0.name == call.name }) {
            guard let query = ChatSummaryQuery(name: call.name, args: args, today: base.planning.today,
                                               calendar: base.planning.calendar) else {
                return call.name == "read_project_summary" ? Self.unclearProject : Self.invalidSummary
            }
            if case .project(let selection) = query, !sharing.mentionsProject(selection.name) { return Self.unclearProject }
            summary = query
        } else {
            summary = nil
        }
        let day: PlanDay
        if let date = args.string("day") {
            guard let parsed = AIPlanner.planDay(date), AIPlanner.dayString(parsed) == date else { return AppTools.error("Invalid day.") }
            day = parsed
        } else { day = base.planning.today }
        if areas.contains(.calendar), !owner.calendarReadable() {
            return AppTools.error("Calendar permission missing. Enable full calendar access for Tagwerk in iOS Settings.")
        }
        if areas.contains(.notes), !base.notesAllowed {
            return AppTools.error("Enable Notes with ChatGPT in Settings or search tasks or events only.")
        }
        guard !Self.containsCredential(String(decoding: call.arguments, as: UTF8.self)) else { return Self.unavailable }
        let generation = sharing.generation
        for area in areas {
            let disclosure = summary?.detail ?? detail(call.name, args: args, day: day, area: area)
            guard await sharing.authorize(area, detail: disclosure),
                  generation == sharing.generation else { return Self.unavailable }
        }
        if areas.contains(.notes) {
            guard await owner.authorizeNoteRead(), base.notesAllowed, sharing.generation == generation else {
                sharing.denyForCurrentQuestion(.notes)
                return AppTools.error("Unlock the note in Notes and authenticate for this read. Private folders are never sent to ChatGPT.")
            }
        }
        guard !Task.isCancelled, sharing.active else { return Self.unavailable }
        var project: ChatProjectSummary?
        let result: String
        switch summary {
        case .nutrition(let period, let metric, let mode):
            guard let data = owner.dayData else { return Self.unavailable }
            result = data.nutritionSummary(period, metric: metric, mode: mode, calendar: base.planning.calendar)
        case .meals(let period, let metric, let limit):
            guard let data = owner.dayData else { return Self.unavailable }
            result = ChatNutritionSummary.topMeals(data.intake.meals(in: period.interval), metric: metric,
                                                    limit: limit, calendar: base.planning.calendar)
        case .project(let query):
            guard let snapshot = base.projectSummary(query) else { return Self.unclearProject }
            project = snapshot
            result = snapshot.json
        case nil:
            if call.name == "plan_period" { return await handler.run(call) }
            result = await read(call, args: args, day: day, owner: owner)
        }
        guard generation == sharing.generation, !Task.isCancelled else { return Self.unavailable }
        guard !Self.containsCredential(result) else {
            return AppTools.error("Possible credentials found. Remove them locally or ask for a narrower result.")
        }
        deliveries[call.id] = Delivery(generation: generation, areas: areas, index: owner.conversation?.history.count ?? 0,
                                       project: project)
        return result
    }

    private func read(_ call: ToolCall, args: AppTools.Arguments, day: PlanDay, owner: AssistantModel) async -> String {
        let result: String
        switch call.name {
        case "current_task":
            guard let task = owner.task else { return Self.unavailable }
            let reference = task.id.source == .github ? owner.issueReference(task.id) : nil
            let context = await IssueContext.load(task: task, reference: reference, reader: reference == nil ? nil : owner.reader)
            result = AppTools.json(["task": context])
        case "current_plan": result = AppTools.json(["plan": owner.planContext()])
        case "current_note":
            guard case .note(let id) = owner.context else { return Self.unavailable }
            result = (try? base.readNote(AppTools.Arguments(["note_ids": [NoteToolAccess.key(for: id)]])))
                ?? AppTools.error("Open and unlock the note in Notes. Private notes cannot be shared.")
        case "list_notes":
            guard let notes = owner.noteTools else { return Self.unavailable }
            // The notes handler may still refer to the last single-note chat.
            let reader = NoteChatTools(base: base, access: notes.access, hasConsent: { [base] in base.notesAllowed })
            result = await reader.run(call)
        default:
            if ChatDayData.definitions.contains(where: { $0.name == call.name }) {
                guard let data = owner.dayData else { return AppTools.error("Local records unavailable.") }
                result = data.read(call.name, args: args, day: day, calendar: base.planning.calendar)
            } else if AppTools.readTools.contains(call.name) {
                result = await base.run(call)
            } else {
                result = await handler.run(call)
            }
        }
        return result
    }

    private func stillVisible(_ project: ChatProjectSummary?) -> Bool {
        guard let project else { return true }
        return base.projectSummary(project.query) == project
    }

    /// The local history is never the authority for a transfer. Each payload can be inserted into only one outgoing request.
    func requestInput(_ history: [InputItem]) throws -> [InputItem] {
        guard sharing.active, !Task.isCancelled else { throw CancellationError() }
        defer { deliveries.removeAll() }
        var result: [InputItem] = []
        var readIDs = Set<String>()
        // Old replies and arguments may quote earlier data. Exclude completed data-bearing turns, including legacy history.
        let lastUser = history.lastIndex { if case .user = $0 { true } else { false } } ?? history.startIndex
        let previous = history[..<lastUser]
        let lastRead = previous.lastIndex { item in
            if case .functionCall(_, let name, _) = item { return Self.isRead(name) }
            return false
        }
        let start = lastRead.flatMap { read in
            history[read...].firstIndex { if case .user = $0 { true } else { false } }
        } ?? history.startIndex
        for index in history.indices.dropFirst(start) {
            let item = history[index]
            switch item {
            case .functionCall(let id, let name, let arguments):
                if Self.isRead(name) { readIDs.insert(id) }
                result.append(.functionCall(callID: id, name: name, arguments: Self.containsCredential(arguments) ? "{}" : arguments))
            case .functionOutput(let id, let output) where readIDs.contains(id):
                if let delivery = deliveries[id], delivery.index == index, delivery.generation == sharing.generation,
                   delivery.areas.allSatisfy({ sharing.permitsRead($0) }), stillVisible(delivery.project),
                   !delivery.areas.contains(.notes) || base.notesAllowed,
                   !delivery.areas.contains(.calendar) || owner?.calendarReadable() == true,
                   !delivery.areas.contains(.goalPackage) || owner?.hasGoalConsent() == true {
                    deliveries[id] = nil
                    result.append(item)
                } else {
                    let safe = Self.localErrors.contains(output) ? output : Self.expired
                    result.append(.functionOutput(callID: id, output: safe))
                }
            case .functionOutput(let id, let output):
                // Action results can contain task titles, links, or unrelated fields. Only return the status.
                let status: String
                if output == Conversation.declinedOutput { status = output }
                else if let object = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
                        object["status"] as? String == "revision_requested", !Self.containsCredential(output) { status = output }
                else if output.contains("\"error\"") { status = AppTools.error("Action failed. See the card in Tagwerk.") }
                else { status = #"{"ok":true}"# }
                result.append(.functionOutput(callID: id, output: status))
            case .assistant(let text), .user(let text):
                if !Self.containsCredential(text) { result.append(item) }
            case .userImage, .userImages: break
            }
        }
        return result
    }

    private static let localErrors: Set<String> = [
        unavailable, invalidSummary, unclearProject, AppTools.error("Invalid day."),
        AppTools.error("Calendar permission missing. Enable full calendar access for Tagwerk in iOS Settings."),
        AppTools.error("Enable Notes with ChatGPT in Settings or search tasks or events only."),
        AppTools.error("Unlock the note in Notes and authenticate for this read. Private folders are never sent to ChatGPT."),
        AppTools.error("Possible credentials found. Remove them locally or ask for a narrower result.")
    ]

    static func containsCredential(_ text: String) -> Bool {
        let pattern = #"(?i)(passwort|password|kennwort|private[ _-]?key|secret[ _-]?key|[?&](key|token|sig)=|eyJ[a-z0-9_-]+\.eyJ|api[ _-]?key|access[ _-]?token|refresh[ _-]?token|client[ _-]?secret|authorization|bearer\s+|-----BEGIN .*PRIVATE KEY|github_pat_|gh[pousr]_|sk-[a-zA-Z0-9_-]{16,}|://[^/\s]+:[^/\s]+@)"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}
