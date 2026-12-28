import AIKit
import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

extension AssistantModel {
    /// Existing conversation fixtures simulate already granted scopes, with isolated defaults.
    convenience init(responder: ResponseStreaming, tools: AppTools, model: @escaping @MainActor () async throws -> String,
                     store: ChatStore, planning: PlanningModel, now: @escaping () -> Date = Date.init) {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(ChatArea.allCases.map(\.rawValue), forKey: "chat.allowedAreas.v1")
        defer { defaults.removePersistentDomain(forName: suite) }
        self.init(responder: responder, sharing: ChatSharing(defaults: defaults), tools: tools, model: model,
                  store: store, planning: planning, now: now)
        calendarReadable = { true }
        authorizeNoteRead = { true }
    }
}

@MainActor
struct ChatSharingTests {
    @Test(arguments: [ChatArea.nutrition, .nutritionReview, .mealDetails, .projectSummary])
    func scopesSurviveOnlyExplicitAlways(_ area: ChatArea) async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let sharing = ChatSharing(defaults: defaults)
        for choice in [ChatSharing.Choice.deny, .once, .always] {
            sharing.begin("Daily targets")
            let decision = Task { await sharing.authorize(area, detail: "Today") }
            for _ in 0..<100 where sharing.pending == nil { await Task.yield() }
            let request = try #require(sharing.pending)
            sharing.answer(choice, id: request.id)
            #expect(await decision.value == (choice != .deny))
            if choice == .deny { #expect(await sharing.authorize(area, detail: "Again") == false) }
            let restored = ChatSharing(defaults: defaults)
            #expect(restored.allowed == (choice == .always ? [area] : []))
        }
        let restored = ChatSharing(defaults: defaults)
        #expect(await restored.authorize(area, detail: "Background") == false)
        restored.begin("Next question")
        #expect(await restored.authorize(area, detail: "Today"))
        if area.isSummary { #expect(await restored.authorize(area, detail: "Another range") == false) }
        restored.revoke(area)
        #expect(ChatSharing(defaults: defaults).allowed.isEmpty)
    }

    @Test func readCoverage() {
        let names = AppTools.readTools.union(TaskChatTools.repositoryTools).union(NoteChatTools.noteReadTools)
            .union(GoalChatTools.readTools).union(ChatDayData.definitions.map(\.name))
            .union(ChatSummaryQuery.definitions.map(\.name))
        for name in names {
            #expect(ChatRegistry.isRead(name))
            #expect(!ChatRegistry.areas(for: name, args: AppTools.Arguments([:])).isEmpty)
        }
        #expect(ChatRegistry.containsCredential("password: example"))
        #expect(ChatRegistry.containsCredential("Bearer synthetic"))
        #expect(!ChatRegistry.containsCredential("protein_g"))
    }
}

extension ChatSharingTests {
    private struct Example {
        let name: String
        let arguments: String
        let question: String
        let marker: String
        let detail: String
        let keys: Set<String>
    }

    private func example(_ area: ChatArea, in env: AppEnvironment) async -> Example {
        if area == .projectSummary {
            var task = makeTask("Hidden task", source: .local)
            task.container = TaskContainer(id: "hidden-id", name: "Orion", colorHex: nil)
            task.estimateMinutes = 143
            await env.taskList.register(FakeTaskProvider(source: .local, tasks: [task]), reloadOnlySource: true)
            return Example(name: "read_project_summary", arguments: #"{"project":"Orion","source":null}"#,
                           question: "How much is left in Orion?", marker: "estimated_minutes", detail: "Orion",
                           keys: ["basis", "open", "overdue", "waiting", "without_estimate", "estimated_minutes"])
        }
        let today = env.planning.today
        let date = AIPlanner.dayString(today)
        let item = MealItem(name: "Marker", amount: "1", kcalMin: 427, kcal: 427, kcalMax: 427,
                            protein: 37, carbs: 45, fat: 11)
        let noon = today.startDate(in: env.planning.calendar).addingTimeInterval(12 * 3600)
        env.intake.addMeal(MealValue(id: UUID(), date: noon, kind: .lunch, title: "Hidden meal",
                                     items: [item], origin: .manual), estimatedAt: nil)
        switch area {
        case .nutritionReview:
            return Example(name: "read_nutrition_period",
                           arguments: #"{"from":"\#(date)","through":"\#(date)","metric":"protein_g","report":"sum"}"#,
                           question: "How much protein today?", marker: "recorded_days", detail: date,
                           keys: ["basis", "metric", "recorded_days", "missing_days", "estimated_days", "sum"])
        case .mealDetails:
            return Example(name: "read_top_meals",
                           arguments: #"{"from":"\#(date)","through":"\#(date)","metric":"protein_g","limit":3}"#,
                           question: "Which three meals had the most protein?", marker: "lunch", detail: date,
                           keys: ["basis", "metric", "meals"])
        default:
            return Example(name: "read_nutrition", arguments: #"{"scope":"comparison","day":null}"#,
                           question: "Compare intake with goals", marker: "base_kcal", detail: "",
                           keys: ["day", "source", "goals", "totals"])
        }
    }

    @Test(arguments: [ChatArea.nutrition, .nutritionReview, .mealDetails, .projectSummary])
    func nutritionAtEveryEntry(_ area: ChatArea) async throws {
        let rig = try NoteLockSearchTests()
        let env = rig.environment
        let fake = FakePlanResponder()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sharing = ChatSharing(defaults: defaults)
        let model = AssistantModel(responder: fake, sharing: sharing, tools: env.assistant.tools,
                                   model: { "test" }, store: ChatStore(context: env.modelContainer.mainContext), planning: env.planning)
        model.dayData = env.assistant.dayData
        model.hasNoteConsent = { true }
        model.noteTools = env.assistant.noteTools
        env.settings.noteAssistantConsent = true
        let note = try #require(env.notes.create(text: "Synthetic title"))
        let sample = await example(area, in: env)
        let goalRig = try GoalChatHarness()
        let goals = goalRig.makeTools()
        model.goalTools = goals
        model.hasGoalConsent = { true }
        let entries: [@MainActor () -> Void] = [
            { model.open(context: .capture) }, { model.open(context: .planning(scope: .day, anchor: env.planning.today)) },
            { model.open(context: .tasks) }, { model.open(context: .settings) },
            { model.open(task: makeTask("Synthetic task", source: .local)) },
            { model.open(notes: nil) }, { model.open(note: note.id) }, { goalRig.openGoals(model, goals) }
        ]
        for (index, open) in entries.enumerated() {
            open()
            // The fourth request uses the preceding permanent grant without another prompt.
            let decisions: [ChatSharing.Choice?] = [.deny, .once, .always, nil]
            for (step, choice) in decisions.enumerated() {
                let count = fake.calls.count
                let id = "day-\(index)-\(step)"
                fake.enqueueEvents([.functionCall(callID: id, name: sample.name, arguments: sample.arguments),
                                    .completed(usage: nil)])
                fake.enqueue("Summary")
                let turn = Task { await model.send(sample.question) }
                defer { turn.cancel() }
                if let choice {
                    for _ in 0..<500 where sharing.pending == nil { await Task.yield() }
                    let request = try #require(sharing.pending)
                    #expect(request.area == area)
                    if area.isSummary { #expect(request.detail.contains(sample.detail)) }
                    if area == .mealDetails { #expect(request.detail.contains("3")) }
                    #expect(fake.calls.count == count + 1)
                    sharing.answer(choice, id: request.id)
                } else {
                    for _ in 0..<500 where sharing.pending == nil && fake.calls.count < count + 2 { await Task.yield() }
                    try #require(sharing.pending == nil)
                }
                await turn.value
                try #require(fake.calls.count == count + 2)
                let first = String(describing: fake.calls[count].input) + fake.instructions[count]
                #expect(!first.contains("base_kcal") && !first.contains("Synthetic title"))
                let next = fake.calls[count + 1].input
                let outputs = next.compactMap { item -> String? in
                    if case .functionOutput(let call, let body) = item, call == id { return body }
                    return nil
                }
                let sent = try #require(outputs.first)
                #expect(outputs.count == 1)
                for forbidden in ["Hidden meal", "Marker", "Hidden task", "hidden-id"] {
                    #expect(!first.contains(forbidden) && !String(describing: next).contains(forbidden))
                }
                #expect(sent.contains(sample.marker) == (choice != .deny))
                let object = try JSONSerialization.jsonObject(with: Data(sent.utf8))
                let row = try #require(object as? [String: Any])
                if choice == .deny {
                    #expect(Set(row.keys) == ["error"])
                    continue
                }
                #expect(Set(row.keys) == sample.keys)
                switch area {
                case .nutritionReview: #expect(row["sum"] as? Double == 37)
                case .mealDetails:
                    let meals = try #require(row["meals"] as? [[String: Any]])
                    let meal = try #require(meals.first)
                    #expect(Set(meal.keys) == ["date", "kind", "value", "estimated"])
                    #expect(meal["value"] as? Double == 37)
                case .projectSummary: #expect(row["estimated_minutes"] as? Int == 143)
                default: #expect(sent.contains("427"))
                }
            }
            sharing.revoke(area)
        }
    }

    @Test(arguments: [ChatArea.nutrition, .nutritionReview, .mealDetails, .projectSummary])
    func revocationStopsPreparedPayloadBeforeTransport(_ area: ChatArea) async throws {
        let rig = try NoteLockSearchTests()
        let env = rig.environment
        let fake = FakePlanResponder()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sharing = ChatSharing(defaults: defaults)
        let model = AssistantModel(responder: fake, sharing: sharing, tools: env.assistant.tools,
                                   model: { "test" }, store: ChatStore(context: env.modelContainer.mainContext), planning: env.planning)
        model.dayData = env.assistant.dayData
        model.open(context: .capture)
        let sample = await example(area, in: env)
        fake.enqueueEvents([
            .functionCall(callID: "targets", name: sample.name, arguments: sample.arguments),
            .functionCall(callID: "training", name: "read_training", arguments: #"{"day":null}"#),
            .completed(usage: nil)
        ])
        fake.enqueue("No data")
        let turn = Task { await model.send(sample.question + " And training?") }
        defer { turn.cancel() }
        for _ in 0..<500 where sharing.pending == nil { await Task.yield() }
        let prompt = try #require(sharing.pending)
        try #require(prompt.area == area)
        sharing.answer(.always, id: prompt.id)
        for _ in 0..<500 where sharing.pending == nil { await Task.yield() }
        try #require(sharing.pending?.area == .training)
        try #require(sharing.allowed == [area])
        try #require(model.conversation?.history.contains {
            if case .functionOutput("targets", let output) = $0 { return output.contains(sample.marker) }
            return false
        } == true)
        sharing.revoke(area)
        await turn.value
        #expect(fake.calls.count == 1)
        await model.send("Continue without data")
        #expect(fake.calls.count == 2)
        for call in fake.calls {
            #expect(!String(describing: call.input).contains(sample.marker))
        }
    }

    @Test(arguments: ["filter", "provider", "permission"])
    func projectAccessIsRecheckedBeforeSending(_ change: String) async throws {
        let rig = try NoteLockSearchTests()
        let env = rig.environment
        let sample = await example(.projectSummary, in: env)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["projectSummary"], forKey: "chat.allowedAreas.v1")
        let sharing = ChatSharing(defaults: defaults)
        let fake = FakePlanResponder()
        let model = AssistantModel(responder: fake, sharing: sharing, tools: env.assistant.tools,
                                   model: { "test" }, store: ChatStore(context: env.modelContainer.mainContext), planning: env.planning)
        model.dayData = env.assistant.dayData
        model.open(context: .capture)
        fake.enqueueEvents([
            .functionCall(callID: "summary", name: sample.name, arguments: sample.arguments),
            .functionCall(callID: "training", name: "read_training", arguments: #"{"day":null}"#),
            .completed(usage: nil)
        ])
        fake.enqueue("No project data")
        let turn = Task { await model.send(sample.question + " And training?") }
        defer { turn.cancel() }
        for _ in 0..<500 where sharing.pending == nil { await Task.yield() }
        let prompt = try #require(sharing.pending)
        try #require(prompt.area == .training)
        try #require(model.conversation?.history.contains {
            if case .functionOutput("summary", let result) = $0 { return result.contains(sample.marker) }
            return false
        } == true)
        switch change {
        case "filter": env.taskList.filter = .remote
        case "provider": await env.taskList.unregister(.local)
        default: env.assistant.tools.summaryAccess = { _, _, _ in false }
        }
        sharing.answer(.deny, id: prompt.id)
        await turn.value
        try #require(fake.calls.count == 2)
        let sent = fake.calls[1].input
        #expect(!String(describing: sent).contains(sample.marker))
        #expect(sent.contains(.functionOutput(callID: "summary", output: #"{"status":"expired"}"#)))
    }

    @Test func lockedReadRequiresFreshAuthenticationWithPermanentConsent() async throws {
        let rig = try NoteLockSearchTests()
        let env = rig.environment
        env.settings.noteAssistantConsent = true
        let note = try #require(env.notes.create(text: "Synthetic locked marker"))
        env.notes.setLocked([note.id], true)
        #expect(await env.noteLock.setEnabled(true))
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AssistantModel(responder: FakePlanResponder(), sharing: ChatSharing(defaults: defaults),
                                   tools: env.assistant.tools, model: { "test" },
                                   store: ChatStore(context: env.modelContainer.mainContext), planning: env.planning)
        model.authorizeNoteRead = env.assistant.authorizeNoteRead
        let registry = ChatRegistry(owner: model, handler: model.tools)
        let args = AppTools.json(["note_ids": [NoteToolAccess.key(for: note.id)]])
        let call = ToolCall(id: "note", name: "read_note", arguments: Data(args.utf8))
        model.sharing.begin("Read")
        let first = Task { await registry.run(call) }
        for _ in 0..<500 where model.sharing.pending == nil { await Task.yield() }
        let prompt = try #require(model.sharing.pending)
        defer { model.sharing.revoke(.notes) }
        model.sharing.answer(.always, id: prompt.id)
        #expect(await first.value.contains("Synthetic locked marker"))
        let before = rig.authenticator.prompts
        rig.authenticator.result = false
        #expect(await registry.run(call).contains("Synthetic locked marker") == false)
        #expect(rig.authenticator.prompts == before + 1)
        env.noteLock.lockNow()
        #expect(await registry.run(call).contains("Synthetic locked marker") == false)
        #expect(!env.noteLock.isUnlocked)
    }
}

extension ChatSharingTests {
    @Test func pendingPromptCannotOutliveItsQuestion() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let sharing = ChatSharing(defaults: defaults)
        sharing.begin("First")
        let answer = Task { await sharing.authorize(.calendar, detail: "Tomorrow") }
        for _ in 0..<500 where sharing.pending == nil { await Task.yield() }
        let request = try #require(sharing.pending)
        sharing.cancel()
        sharing.answer(.always, id: request.id)
        #expect(await answer.value == false)
        #expect(sharing.allowed.isEmpty)
        #expect(sharing.pending == nil)
    }

    @Test func lockedSourcesAlsoAuthenticateForSeparateNoteActions() async throws {
        let rig = try NoteLockSearchTests()
        let store = rig.environment.notes
        let note = try #require(store.create(text: "Synthetic recipe"))
        store.setLocked([note.id], true)
        #expect(await rig.environment.noteLock.setEnabled(true))
        let before = rig.authenticator.prompts
        #expect(await store.mayTransfer(note.id, text: note.text))
        rig.authenticator.result = false
        #expect(await store.mayTransfer(note.id, text: note.text) == false)
        #expect(rig.authenticator.prompts == before + 2)
        rig.environment.noteLock.lockNow()
        #expect(await store.mayTransfer(note.id, text: note.text) == false)
    }
}
