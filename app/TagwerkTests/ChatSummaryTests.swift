import AIKit
import Foundation
import GitHubKit
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ChatSummaryTests {
    private let calendar = testCalendar()
    private let today = PlanDay(year: 2026, month: 11, day: 18)

    private func period(_ first: String, _ last: String, maximum: Int = 31) -> ChatPeriod? {
        ChatPeriod(from: first, through: last, today: today, maximum: maximum, calendar: calendar)
    }

    private func object(_ text: String) throws -> [String: Any] {
        let value = try JSONSerialization.jsonObject(with: Data(text.utf8))
        return try #require(value as? [String: Any])
    }

    private func meal(_ day: PlanDay, protein: Double, estimated: Bool = false, hour: Int = 12) -> MealValue {
        let item = MealItem(name: "Private ingredient", amount: "Private amount", kcalMin: 700, kcal: 750, kcalMax: 800,
                            protein: protein, carbs: 42, fat: 10, isEstimated: estimated)
        return MealValue(id: UUID(), date: day.startDate(in: calendar).addingTimeInterval(Double(hour * 3600)),
                         kind: .lunch, title: "Private title", items: [item], origin: estimated ? .estimated : .manual)
    }

    @Test func localDaysHaveRealBoundaries() throws {
        let spring = try #require(period("2026-03-29", "2026-03-29"))
        let autumn = try #require(period("2026-10-25", "2026-10-25"))
        #expect(spring.interval.duration == 23 * 3600)
        #expect(autumn.interval.duration == 25 * 3600)
        let monday = PlanDay(year: 2026, month: 1, day: 5)
        for offset in 0...6 {
            let day = monday.adding(days: offset, calendar: calendar)
            let week = try #require(ChatPeriod(from: NSNull(), through: NSNull(), today: day, maximum: 7, calendar: calendar))
            #expect(week.days.count == 7)
            #expect(week.label == "2025-12-29 – 2026-01-04")
            #expect(week.interval.end == monday.startDate(in: calendar))
        }
        #expect(period("2026-10-19", "2026-11-18")?.days.count == 31)
        #expect(period("2026-10-18", "2026-11-18") == nil)
        #expect(period("2026-11-18", "2026-11-17") == nil)
        #expect(period("2026-11-18", "2026-11-19") == nil)
        #expect(period("2026-02-29", "2026-03-01") == nil)
        #expect(period("2026-1-011", "2026-01-12") == nil)
        #expect(period("2024-02-29", "2024-02-29") != nil)
    }

    @Test func rejectsInvalidOrExpandedScopesBeforeConsent() {
        func parses(_ name: String, _ values: [String: Any]) -> Bool {
            ChatSummaryQuery(name: name, args: AppTools.Arguments(values), today: today, calendar: calendar) != nil
        }
        let meals: [String: Any] = ["from": NSNull(), "through": NSNull(), "metric": "protein_g", "limit": 5]
        #expect(parses("read_top_meals", meals))
        for value in [true, 0, 6, 2.5, "2", NSNull()] as [Any] {
            var values = meals
            values["limit"] = value
            #expect(!parses("read_top_meals", values))
        }
        for change: [String: Any] in [["metric": "water_ml"], ["metric": "other"], ["include_title": true],
                                      ["from": "2026-11-18"], ["from": "2026-11-11", "through": "2026-11-18"]] {
            #expect(!parses("read_top_meals", meals.merging(change) { _, rhs in rhs }))
        }
        let goal: [String: Any] = ["from": NSNull(), "through": NSNull(), "report": "protein_goal", "metric": "protein_g"]
        #expect(parses("read_nutrition_period", goal))
        for change: [String: Any] in [["report": "all"], ["metric": "kcal"], ["through": 5], ["water": true]] {
            #expect(!parses("read_nutrition_period", goal.merging(change) { _, rhs in rhs }))
        }
        #expect(parses("read_project_summary", ["project": "Orion", "source": "github"]))
        for values: [String: Any] in [["project": "Orion"], ["project": " ", "source": NSNull()],
                                      ["project": "One\nTwo", "source": NSNull()], ["project": "Orion", "source": "unknown"],
                                      ["project": "Orion", "source": NSNull(), "all": true]] {
            #expect(!parses("read_project_summary", values))
        }
    }

    @Test func knownZeroMissingEntriesAndGoalChangesStayDistinct() throws {
        let range = try #require(period("2026-11-14", "2026-11-18"))
        let days = range.days
        let meals = [meal(days[0], protein: 138), meal(days[1], protein: 46), meal(days[1], protein: 54, estimated: true),
                     meal(days[2], protein: 0), meal(days[3], protein: 115)]
        let drinks = [DrinkValue(id: UUID(), date: range.interval.start, milliliters: 360),
                      DrinkValue(id: UUID(), date: range.interval.end, milliliters: 777)]
        let totals = ChatNutritionSummary(period: range, metric: .protein, meals: meals, drinks: drinks, calendar: calendar)
        let sum = try object(totals.report(.sum) { _ in Issue.record("Unexpected goal read"); return nil })
        #expect(sum["recorded_days"] as? Int == 4)
        #expect(sum["estimated_days"] as? Int == 1)
        #expect(sum["missing_days"] as? Int == 1)
        #expect(sum["sum"] as? Double == 353)
        #expect(sum["days"] == nil)
        let trend = try object(totals.report(.trend) { _ in nil })
        let rows = try #require(trend["days"] as? [[String: Any]])
        try #require(rows.count == 5)
        #expect(rows[1]["estimated"] as? Bool == true)
        #expect(rows[2]["value"] as? Double == 0)
        #expect(rows[4]["value"] is NSNull)
        #expect(rows[4]["estimated"] == nil)
        let goalReport = totals.report(.proteinGoal) { day in
            let changed = day >= days[3]
            return GoalPlan(validFrom: changed ? days[3] : days[1], kcal: 2100, proteinGrams: changed ? 120 : 100,
                            waterMilliliters: 2000, stepsPerDay: 7000, workoutMinutesPerWeek: 90)
        }
        let counts = try object(goalReport)
        #expect(counts["missing_goal_days_with_entries"] as? Int == 1)
        #expect(counts["days_at_or_above_target"] as? Int == 1)
        #expect(counts["days_below_target"] as? Int == 2)
        #expect(counts["days"] == nil && counts["sum"] == nil)
        #expect(!goalReport.contains("2026-") && !goalReport.contains("2100"))
        let noGoals = try object(totals.report(.proteinGoal) { _ in nil })
        #expect(noGoals["days_at_or_above_target"] == nil && noGoals["days_below_target"] == nil)
        let water = ChatNutritionSummary(period: range, metric: .water, meals: meals, drinks: drinks, calendar: calendar)
        let waterReport = try object(water.report(.sum) { _ in nil })
        #expect(waterReport["sum"] as? Double == 360)
        #expect(waterReport["missing_days"] as? Int == 4)
        let empty = ChatNutritionSummary(period: range, metric: .water, meals: meals, drinks: [], calendar: calendar)
        let noWater = try object(empty.report(.sum) { _ in nil })
        #expect(noWater["sum"] == nil && noWater["recorded_days"] as? Int == 0)
    }

    @Test func mealsOnlyExposeSelectedFieldsAndHaveStableTies() throws {
        let early = meal(today, protein: 42, estimated: true, hour: 10)
        let late = meal(today, protein: 42, hour: 18)
        let small = meal(today, protein: 10)
        let output = ChatNutritionSummary.topMeals([late, small, early], metric: .protein, limit: 2, calendar: calendar)
        #expect(output == ChatNutritionSummary.topMeals([early, late, small], metric: .protein, limit: 2, calendar: calendar))
        #expect(!output.contains("Private") && !output.contains(early.id.uuidString))
        let report = try object(output)
        let rows = try #require(report["meals"] as? [[String: Any]])
        try #require(rows.count == 2)
        #expect(rows[0]["estimated"] as? Bool == true)
        #expect(rows[1]["estimated"] as? Bool == false)
        for row in rows {
            #expect(Set(row.keys) == ["date", "kind", "value", "estimated"])
            #expect(row["value"] as? Double == 42)
            #expect(row["date"] as? String == "2026-11-18")
        }
    }

    @Test func githubBoardUsesOnlyItsOwnVisiblePlacement() throws {
        let earlier = DueDate(year: 2026, month: 11, day: 17)
        let later = DueDate(year: 2026, month: 11, day: 25)
        let a = ProjectInfo(id: "hidden-a", number: 1, title: "Board A", fields: [])
        let b = ProjectInfo(id: "hidden-b", number: 2, title: "Board B", fields: [], canWrite: false)
        let first = ProjectPlacement(project: a, itemID: "item-a", itemUpdatedAt: testNow(), status: "Ready",
                                     priority: nil, due: earlier, estimateMinutes: 30)
        let second = ProjectPlacement(project: b, itemID: "item-b", itemUpdatedAt: testNow(), status: "Ready",
                                      priority: nil, due: later, estimateMinutes: 120)
        var record = GitHubIssueRecord(issueID: "private-issue", number: 7, repository: "fixture/repo",
                                       title: "Private title", body: "Private body", isOpen: true,
                                       url: URL(string: "https://example.invalid/fixture/repo/7")!, updatedAt: testNow(),
                                       labels: [], assignees: [], placements: [second, first])
        func summary(_ name: String, excluding: String? = nil) -> ChatProjectSummary? {
            let item = GitHubMapping.taskItem(record)
            return ChatProjectSummary(query: ChatProjectQuery(name: name, source: .github), tasks: [item],
                                      today: today, waiting: { _ in false },
                                      canRead: { _, group, child in !child || group.id != excluding })
        }

        // The global task shown in the planner still takes its values from A.
        let item = GitHubMapping.taskItem(record)
        #expect(item.due == earlier && item.estimateMinutes == 30)
        let board = try #require(summary(b.title))
        let result = try object(board.json)
        #expect(result["estimated_minutes"] as? Int == 120)
        #expect(result["overdue"] as? Int == 0)
        #expect(Set(result.keys) == ["basis", "open", "overdue", "waiting", "estimated_minutes", "without_estimate"])
        for marker in ["Private", "private-issue", "fixture", "hidden-", a.title, b.title, "item-", "2026-", "30"] {
            #expect(!board.json.contains(marker))
        }
        #expect(summary(b.title, excluding: a.id) == board)
        #expect(summary(b.title, excluding: b.id) == nil)

        let repo = try #require(summary(record.repository))
        let aggregate = try object(repo.json)
        #expect((result["basis"] as? String)?.contains("board") == true)
        #expect((aggregate["basis"] as? String)?.contains("repository") == true)
        #expect(Set(aggregate.keys) == Set(result.keys))
        #expect(aggregate["open"] as? Int == 1)
        #expect(aggregate["estimated_minutes"] as? Int == 30)
        #expect(aggregate["overdue"] as? Int == 1)
        let filtered = try #require(summary(record.repository, excluding: a.id))
        let restricted = try object(filtered.json)
        #expect(restricted["estimated_minutes"] as? Int == 120)
        #expect(restricted["overdue"] as? Int == 0)

        record.placements[1].status = "Done"
        #expect(summary(record.repository) == filtered)
        #expect(summary(a.title) == nil)
        record.placements[1] = first
        record.placements[0].due = nil
        record.placements[0].estimateMinutes = nil
        let missing = try #require(summary(b.title))
        let unknown = try object(missing.json)
        #expect(unknown["overdue"] is NSNull)
        #expect(unknown["estimated_minutes"] == nil)
        #expect(unknown["without_estimate"] as? Int == 1)
        record.placements[0].status = "Done"
        #expect(summary(b.title) == nil)
        #expect(summary(record.repository, excluding: a.id) == nil)
        record.placements = []
        #expect(summary(record.repository) == nil)
    }

    @Test func projectNeedsUniqueVisibleMembership() throws {
        let board = TaskContainer(id: "hidden-board", name: "Orion", colorHex: nil)
        func placement(_ id: String, status: String? = nil, due: DueDate? = nil, minutes: Int? = nil) -> SubContainerStatus {
            SubContainerStatus(subContainerID: id, subContainerName: board.name, current: status, options: [], isWritable: false,
                               due: due, estimateMinutes: minutes)
        }
        var first = makeTask("Private task", source: .github, due: DueDate(year: 2026, month: 11, day: 17))
        let membership = placement(board.id, due: first.due, minutes: 45)
        first.statuses = [membership, membership, placement("finished", status: "Done")]
        first.estimateMinutes = 45
        var second = makeTask("Other task", source: .github, due: DueDate(year: 2026, month: 11, day: 18))
        second.statuses = [placement(board.id, due: second.due)]
        var closed = makeTask("Closed", source: .github)
        closed.statuses = [placement(board.id)]
        closed.isCompleted = true
        var duplicate = makeTask("Ambiguous", source: .github)
        duplicate.statuses = [placement("another-board")]
        var other = makeTask("Private ticket", source: .jira)
        other.container = board
        func snapshot(_ tasks: [TaskItem], source: TaskSource? = nil, allowed: Bool = true) -> ChatProjectSummary? {
            ChatProjectSummary(query: ChatProjectQuery(name: "orion", source: source), tasks: tasks, today: today,
                               waiting: { $0 == second.id }, canRead: { _, _, _ in allowed })
        }
        #expect(snapshot([closed]) == nil)
        #expect(snapshot([first], allowed: false) == nil)
        #expect(snapshot([first, duplicate]) == nil)
        #expect(snapshot([first, other]) == nil)
        let data = try #require(snapshot([first, first, second, closed, other], source: .github))
        let out = try object(data.json)
        #expect(Set(out.keys) == ["basis", "open", "overdue", "waiting", "estimated_minutes", "without_estimate"])
        #expect(out["open"] as? Int == 2)
        #expect(out["waiting"] as? Int == 1)
        #expect(out["overdue"] as? Int == 1)
        #expect(out["estimated_minutes"] as? Int == 45)
        #expect(out["without_estimate"] as? Int == 1)
        #expect(!data.json.contains("Private") && !data.json.contains("hidden-board"))
        let missing = try #require(snapshot([second]))
        let unknown = try object(missing.json)
        #expect(unknown["estimated_minutes"] == nil)
    }

    @Test func olderGrantsDoNotAuthorizeSummariesOrBypassDenial() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["nutrition", "goalPackage", "tasks", "repository", "jira"], forKey: "chat.allowedAreas.v1")
        let sharing = ChatSharing(defaults: defaults)
        #expect(sharing.allowed.allSatisfy { !$0.isSummary })
        sharing.begin("Was ist im Projekt ORION offen?")
        #expect(sharing.mentionsProject("Orion"))
        #expect(!sharing.mentionsProject("O") && !sharing.mentionsProject("Rion"))
        sharing.denyForCurrentQuestion(.projectSummary)
        for area in [ChatArea.tasks, .repository, .jira] {
            #expect(await sharing.authorize(area, detail: "Fallback") == false)
        }
        #expect(await sharing.authorize(.nutrition, detail: "Today"))
        sharing.begin("Status of example/Orion-web")
        #expect(!sharing.mentionsProject("Orion"))
        #expect(sharing.mentionsProject("example/Orion-web"))
        sharing.denyForCurrentQuestion(.mealDetails)
        #expect(await sharing.authorize(.nutrition, detail: "Fallback") == false)
        #expect(await sharing.authorize(.goalPackage, detail: "Fallback") == false)
        #expect(!sharing.permitsRead(.nutritionReview))
        sharing.begin("Next question")
        #expect(await sharing.authorize(.nutrition, detail: "Today"))
    }
}
