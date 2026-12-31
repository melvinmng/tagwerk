#if DEBUG && targetEnvironment(simulator)
import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct JiraWorkflowTests {
    private let network = JiraFixture()
    private var site: JiraSite { DemoJira.site }

    @Test func adfKeepsBlankParagraphsAndProtectsStructuredDescriptions() throws {
        let text = "Einleitung\n\nAbsatz 2\n"
        #expect(JiraDocument.plainText(JiraDocument.make(text)) == text)
        #expect(JiraDocument.canEdit(JiraDocument.make(text)))
        let link: JiraJSON = .object(["type": .string("text"), "text": .string("Link"),
                                      "marks": .array([.object(["type": .string("link")])])])
        let description: JiraJSON = .object(["type": .string("doc"), "content": .array([
            .object(["type": .string("paragraph"), "content": .array([link])])
        ])])
        let original = DemoJira.Service.issue(changes: ["description": description])
        let record = try JiraRecord(original, site: site)
        #expect(record.richText)
        #expect(record.notes == "Link")
        #expect(!record.item(site: site, priorities: []).editableFields.contains(.notes))
        var edit = TaskEdit()
        edit.notes = .set("Plain text")
        #expect(throws: JiraFailure.readOnly) { try JiraWrite.edit(edit, current: record, site: site, priorities: []) }
        edit.notes = .unchanged
        edit.title = .set("Neue Überschrift")
        let plan = try JiraWrite.edit(edit, current: record, site: site, priorities: [])
        #expect(plan.fields == ["summary": .string("Neue Überschrift")])
    }

    @Test func dateDraftWritesTheNativeFieldAndOnlyAcceptsItsReadback() async throws {
        let source = DemoJira.provider(transport: network)
        let items = try await source.openTasks()
        let item = try #require(items.first)
        let editor = TaskEditorModel(item: item, provider: source, inboxIntent: .dueDate)
        await editor.prepareJira()
        #expect(editor.draft.due != nil)
        let due = DueDate(year: 2027, month: 1, day: 8)
        editor.draft.due = due
        let saved = await editor.save()
        #expect(saved && editor.saved?.due == due)
        let calls = await network.writes()
        #expect(calls.count == 1 && calls.first?.body["fields"]["duedate"] == .string("2027-01-08"))
        var clear = TaskEdit()
        clear.due = .set(nil)
        let result = try await source.apply(clear, to: item.id, expectedVersion: editor.saved?.version)
        #expect(result.due == nil)
    }

    @Test func dateDraftDoesNotFollowAChangedAssignment() async throws {
        let source = DemoJira.provider(transport: network)
        let items = try await source.openTasks()
        var stale = try #require(items.first)
        stale.assignees = ["previous-account"]
        let editor = TaskEditorModel(item: stale, provider: source, inboxIntent: .dueDate)
        await editor.prepareJira()
        #expect(editor.errorMessage != nil)
        #expect(editor.draft.due == nil)
        let calls = await network.writes()
        #expect(calls.isEmpty)
    }

    @Test func ignoredDateAndRevokedSchedulePermissionKeepTheUndatedIssue() async throws {
        let source = DemoJira.provider(transport: network)
        let items = try await source.openTasks()
        let item = try #require(items.first)
        var edit = TaskEdit()
        edit.due = .set(DueDate(year: 2027, month: 1, day: 8))
        try await network.respond("/mypermissions", .object(["permissions": .object([
            "EDIT_ISSUES": .object(["havePermission": .bool(true)])
        ])]))
        await #expect(throws: TaskWriteError.failed(JiraFailure.readOnly.message)) {
            try await source.apply(edit, to: item.id, expectedVersion: item.version)
        }
        let denied = await network.writes()
        #expect(denied.isEmpty)
        try await network.respond("/issue/42", method: "PUT")
        await #expect(throws: TaskWriteError.failed(JiraFailure.unknownWrite.message)) {
            try await source.apply(edit, to: item.id, expectedVersion: item.version)
        }
        #expect(source.cachedTasks == items)
    }

    @Test func permissionsRestrictOnlyTheAffectedFieldsAndTransitions() throws {
        var record = try JiraRecord(DemoJira.Service.issue(), site: site)
        record.permissions = ["EDIT_ISSUES"]
        let item = record.item(site: site, priorities: [])
        #expect(item.editableFields.contains(.title))
        #expect(!item.editableFields.contains(.due))
        #expect(!item.editableFields.contains(.status))
        #expect(!item.editableFields.contains(.assignees))
        #expect(!item.canToggleCompletion)
        var edit = TaskEdit()
        edit.due = .set(DueDate(year: 2027, month: 1, day: 1))
        #expect(throws: JiraFailure.readOnly) { try JiraWrite.edit(edit, current: record, site: site, priorities: []) }
        record.permissions = ["TRANSITION_ISSUES"]
        let workflowOnly = record.item(site: site, priorities: [])
        #expect(workflowOnly.editableFields == [.status])
        #expect(workflowOnly.canToggleCompletion)
        edit = TaskEdit()
        edit.isCompleted = .set(true)
        let plan = try JiraWrite.edit(edit, current: record, site: site, priorities: [])
        #expect(plan.transition?.id == "21")
    }

    @Test func duplicateDestinationsRequireExplicitChoiceAndRequiredScreensStopBeforeAPut() async throws {
        let source = DemoJira.provider(transport: network)
        let items = try await source.openTasks()
        let original = try #require(items.first)
        let first = try #require(DemoJira.Service.actions(done: false).values?.first)
        let second = first.replacing("id", with: .string("22")).replacing("name", with: .string("Abbrechen"))
        let choices = JiraTransition.available([first, second], expanded: true)
        #expect(Set(choices.map(\.label)).count == 2)
        #expect(throws: JiraFailure.multipleTransitions) { try JiraTransition.unique(choices) }
        var record = try JiraRecord(DemoJira.Service.issue(), site: site)
        record.transitions = choices
        #expect(!record.item(site: site, priorities: []).canToggleCompletion)
        var explicit = TaskEdit()
        explicit.statusChanges[record.project.id] = choices[1].label
        let plan = try JiraWrite.edit(explicit, current: record, site: site, priorities: [])
        #expect(plan.transition?.id == "22")
        let columns = [JiraBoard.Column(name: "Erledigt", statuses: ["2"])]
        let fact = JiraBoard.fact(record, site: site, columns: columns, priorities: [], loaded: [])
        #expect(fact.allowedColumnIDs == [])
        let form = first.replacing("hasScreen", with: .bool(true))
            .replacing("fields", with: .object(["resolution": .object(["required": .bool(true)])]))
        try await network.respond("/transitions", .object(["transitions": .array([form])]))
        var change = TaskEdit()
        change.title = .set("Geänderter Titel")
        change.isCompleted = .set(true)
        await #expect(throws: TaskWriteError.failed(JiraFailure.transitionForm.message)) {
            try await source.apply(change, to: original.id, expectedVersion: original.version)
        }
        let writes = await network.writes()
        #expect(writes.isEmpty)
    }

    @Test func transitionWithRequiredDefaultStillWorksAndNeverChoosesAnUnavailableStep() throws {
        let first = try #require(DemoJira.Service.actions(done: false).values?.first)
        let action = first.replacing("hasScreen", with: .bool(true))
            .replacing("fields", with: .object(["resolution": .object(["required": .bool(true), "hasDefaultValue": .bool(true)])]))
        let disabled = first.replacing("id", with: .string("22")).replacing("isAvailable", with: .bool(false))
        #expect(JiraTransition.available([action], expanded: false).first?.needsForm == true)
        let expanded = JiraTransition.available([action, disabled], expanded: true)
        #expect(try JiraTransition.unique(expanded).id == "21")
        #expect(throws: JiraFailure.noTransition) { try JiraTransition.unique([]) }
    }

    @Test func requiredCreateFieldsAndNullEditsCannotBeSilentlyDropped() throws {
        let required = JiraJSON.object(["required": .bool(true), "operations": .array([.string("set")]), "name": .string("Kunde")])
        var fields = DemoJira.Service.metadata
        fields["customfield_298"] = required
        let meta = JiraFields(fields)
        #expect(meta.unsupported == ["Kunde"])
        let record = try JiraRecord(DemoJira.Service.issue(), site: site)
        let type = JiraChoice(id: "1", name: "Aufgabe")
        var draft = TaskDraft(title: "Bericht", containerID: record.project.id)
        #expect(throws: JiraFailure.required(["Kunde"])) {
            try JiraWrite.create(draft, project: record.project, type: type, meta: meta, account: DemoJira.account, priorities: [])
        }
        fields["customfield_298"] = required.replacing("hasDefaultValue", with: .bool(true))
        #expect(try JiraWrite.create(draft, project: record.project, type: type, meta: JiraFields(fields),
                                     account: DemoJira.account, priorities: [])["customfield_298"] == nil)
        draft.due = DueDate(year: 2026, month: 12, day: 23, hour: 10, minute: 0)
        #expect(throws: JiraFailure.invalidInput) {
            try JiraWrite.create(draft, project: record.project, type: type, meta: meta, account: DemoJira.account, priorities: [])
        }
        #expect(throws: JiraFailure.required(["Kunde"])) { try meta.validate(["customfield_298": .null], creating: false) }
    }

    @Test func requiredResolutionUsesTheSelectedIDAndOnlyTheTransitionEndpoint() async throws {
        let source = DemoJira.provider(transport: network)
        let items = try await source.openTasks()
        let before = try #require(items.first)
        let action = try #require(DemoJira.Service.actions(done: false).values?.first)
        let resolution: JiraJSON = .object([
            "name": .string("Abschlussgrund"), "required": .bool(true), "operations": .array([.string("set")]),
            "schema": .object(["type": .string("resolution")]),
            "allowedValues": .array([
                .object(["id": .string("1"), "name": .string("Erledigt")]),
                .object(["id": .string("2"), "name": .string("Duplikat")])
            ])
        ])
        let fields = JiraJSON.object(["resolution": resolution])
        let expanded = action.replacing("hasScreen", with: .bool(true)).replacing("fields", with: fields)
        let response = JiraJSON.object(["transitions": .array([expanded])])
        try await network.respond("/transitions", response)
        try await network.respond("/transitions", response)
        let editor = TaskEditorModel(item: before, provider: source)
        await editor.prepareJira()
        let step = try #require(source.record(for: before.id)?.transitions.first)
        #expect(step.needsForm && step.supportsEditor)
        #expect(!editor.original.canToggleCompletion)
        editor.chooseJiraAction(step)
        #expect(!editor.jiraInputsComplete)
        editor.jiraInputs["resolution"] = "2"
        #expect(editor.jiraInputsComplete)
        editor.chooseJiraAction(nil)
        #expect(editor.jiraInputs.isEmpty && !editor.hasChanges)
        editor.chooseJiraAction(step)
        editor.jiraInputs["resolution"] = "1"
        #expect(await editor.save())
        #expect(editor.saved?.isCompleted == true)
        let actions = await network.writes()
        #expect(actions.count == 1)
        let request = try #require(actions.first)
        #expect(request.path.hasSuffix("/transitions") && request.method == "POST")
        #expect(request.body["fields"]["resolution"]["id"].text == "1")
        #expect(request.body["transition"]["id"].text == "21")
    }

    @Test func requiredCustomFieldsRejectStaleChoicesAndNeverPassThroughRawJSON() throws {
        func required(_ type: String, _ custom: String, _ name: String) -> JiraJSON {
            .object(["required": .bool(true), "operations": .array([.string("set")]), "name": .string(name),
                     "schema": .object(["type": .string(type), "custom": .string("example:" + custom)])])
        }
        let choice = required("option", "select", "Bereich").replacing("allowedValues", with: .array([
            .object(["id": .string("9"), "value": .string("Nord")])
        ]))
        var fields = DemoJira.Service.metadata
        fields["customfield_10"] = choice
        fields["customfield_11"] = required("number", "float", "Wert")
        fields["customfield_12"] = required("string", "textarea", "Erläuterung")
        fields["customfield_13"] = required("date", "datepicker", "Stichtag")
        let meta = JiraFields(fields)
        #expect(meta.unsupported.isEmpty)
        let record = try JiraRecord(DemoJira.Service.issue(), site: site)
        let type = try #require(JiraAPI.choice(DemoJira.Service.type))
        var draft = TaskDraft(title: "Bericht", containerID: record.project.id)
        draft.creationFields = ["customfield_10": "9", "customfield_11": "2,5", "customfield_12": "Absatz\nText",
                                "customfield_13": "2027-01-19"]
        let values = try JiraWrite.create(draft, project: record.project, type: type, meta: meta, account: DemoJira.account, priorities: [])
        #expect(values["customfield_10"]?["id"].text == "9")
        #expect(values["customfield_11"] == .decimal(2.5))
        #expect(JiraDocument.plainText(values["customfield_12"] ?? .null) == "Absatz\nText")
        #expect(values["customfield_13"] == .string("2027-01-19"))
        draft.creationFields["assignee"] = "other"
        #expect(throws: JiraFailure.changed) { try JiraRequiredField.encode(draft.creationFields, for: meta.additional) }
        draft.creationFields["assignee"] = nil
        draft.creationFields["customfield_10"] = "99"
        #expect(throws: JiraFailure.changed) { try JiraRequiredField.encode(draft.creationFields, for: meta.additional) }
        draft.creationFields["customfield_10"] = "9"
        draft.creationFields["customfield_11"] = "NaN"
        #expect(throws: JiraFailure.invalidInput) { try JiraRequiredField.encode(draft.creationFields, for: meta.additional) }
    }

    @Test func priorityRankNeverOverwritesAnAmbiguousNativePriority() throws {
        let scale = (0..<8).map { JiraChoice(id: String($0), name: "Stufe \($0)") }
        #expect(JiraRecord.rank("0", in: scale) == .p1)
        #expect(JiraRecord.rank("7", in: scale) == .p5)
        #expect(JiraRecord.rank("99", in: scale) == nil)
        var current = try JiraRecord(DemoJira.Service.issue(), site: site)
        current.fields = JiraFields(["priority": .object(["operations": .array([.string("set")])])])
        var edit = TaskEdit()
        edit.priority = .set(.p2)
        #expect(throws: JiraFailure.invalidInput) { try JiraWrite.edit(edit, current: current, site: site, priorities: scale) }
        edit.priorityID = .set("2")
        let native = try JiraWrite.edit(edit, current: current, site: site, priorities: scale)
        #expect(native.fields["priority"]?["id"].text == "2")
    }

    @Test func successfulEditAndFailedTransitionAreReportedAsPartialAndNeverReplayed() async throws {
        let source = DemoJira.provider(transport: network)
        let tasks = try await source.openTasks()
        let task = try #require(tasks.first)
        try await network.respond("/transitions", method: "POST", status: 403)
        var edit = TaskEdit()
        edit.title = .set("Gespeichert")
        edit.isCompleted = .set(true)
        await #expect(throws: TaskWriteError.failed(JiraFailure.partialWrite.message)) {
            try await source.apply(edit, to: task.id, expectedVersion: task.version)
        }
        let readBack = try await source.task(id: task.id)
        #expect(readBack?.title == "Gespeichert")
        #expect(readBack?.isCompleted == false)
        let writes = await network.writes()
        #expect(writes.map(\.method) == ["PUT", "POST"])
    }

    @Test func successfulResponseWithoutTheTargetStatusDoesNotReportCompletionOrRepeatTheMove() async throws {
        let source = DemoJira.provider(transport: network)
        let tasks = try await source.openTasks()
        let task = try #require(tasks.first)
        try await network.respond("/transitions", method: "POST", status: 204)
        var edit = TaskEdit()
        edit.isCompleted = .set(true)
        await #expect(throws: TaskWriteError.failed(JiraFailure.unknownWrite.message)) {
            try await source.apply(edit, to: task.id, expectedVersion: task.version)
        }
        let writes = await network.writes()
        #expect(writes.count == 1 && source.cachedTasks.first?.isCompleted == false)
        let reason = ProjectBoardTexts.failureText(.jira(JiraFailure.unknownWrite.message), repository: nil, from: "A", to: "B")
        #expect(reason == JiraFailure.unknownWrite.message)
    }

    @Test func confirmedCreationWithFailedReadbackHasAReceiptAndIsNotReplayed() async throws {
        let source = DemoJira.provider(transport: network)
        let model = TaskListModel(providers: [source], now: testNow, calendar: testCalendar())
        await model.reload()
        let item = try #require(model.items.first)
        var draft = TaskDraft(title: "Bericht", containerID: item.container.id)
        draft.issueTypeID = "1"
        await network.fail("/issue/43")
        var notice: JiraFailure?
        let created = await model.create(draft, in: .jira) { notice = $0 as? JiraFailure }
        #expect(created == nil && notice == .created("APP-43"))
        #expect(model.lastError == JiraFailure.created("APP-43").message)
        await model.reload(only: [.jira])
        let writes = await network.writes()
        #expect(writes.count == 1)
        #expect(model.items.filter { $0.jiraKey == "APP-43" }.count == 1)
    }

    @Test func confirmedCommentClearsTheDraftEvenWhenJiraReadbackFails() async throws {
        let source = DemoJira.provider(transport: network)
        let tasks = try await source.openTasks()
        let task = try #require(tasks.first)
        let model = TaskEditorModel(item: task, provider: source, addComment: AppTaskEditorSheet.commentAction(for: source))
        await model.prepareJira()
        try #require(model.canComment)
        model.comment = "Test"
        // Only the refresh after the POST requests transitions. Reject its payload.
        try await network.respond("/comment", method: "POST", status: 201)
        try await network.respond("/transitions", .object([:]))
        await model.postComment()
        #expect(model.commentSent && model.commentError == nil)
        #expect(model.comment.isEmpty && !model.hasUnsentComment)
        await model.postComment()
        let writes = await network.writes()
        #expect(writes.count == 1)
        let calls = await network.recorded()
        let post = try #require(calls.lastIndex { $0.method == "POST" && $0.path.hasSuffix("/comment") })
        #expect(calls.dropFirst(post + 1).contains { $0.path.hasSuffix("/transitions") })
    }

    @Test func editorKeepsFailedCommentWhenJiraRevokesPermission() async throws {
        let source = DemoJira.provider(transport: network)
        let tasks = try await source.openTasks()
        let task = try #require(tasks.first)
        let model = TaskEditorModel(item: task, provider: source, addComment: AppTaskEditorSheet.commentAction(for: source))
        await model.prepareJira()
        try #require(model.canComment)
        model.comment = "  Noch offen\n"
        try await network.respond("/comment", method: "POST", status: 502)
        await model.postComment()
        #expect(model.commentError != nil && model.hasUnsentComment)

        try await network.respond("/mypermissions", status: 403)
        await model.reloadFromSource()
        #expect(!model.canComment && model.hasUnsentComment)
        await model.postComment()
        #expect(await model.save() == false)
        #expect(model.comment == "  Noch offen\n")
        #expect(await network.writes().count == 1)
    }

    @Test func timeoutDoesNotReplayCreatesOrComments() async throws {
        let source = DemoJira.provider(transport: network)
        let tasks = try await source.openTasks()
        let task = try #require(tasks.first)
        try await network.respond("/comment", method: "POST", status: 502)
        await #expect(throws: TaskWriteError.failed(JiraFailure.unknownWrite.message)) {
            try await source.comment(to: task.id, body: "Test", expectedVersion: task.version)
        }
        await network.fail("/issue", method: "POST")
        var draft = TaskDraft(title: "Test", containerID: task.container.id)
        draft.issueTypeID = "1"
        await #expect(throws: JiraFailure.unknownWrite) { try await source.create(draft) }
        let writes = await network.writes()
        #expect(writes.count == 2)
        #expect(writes.allSatisfy { $0.method == "POST" })
    }
}
#endif
