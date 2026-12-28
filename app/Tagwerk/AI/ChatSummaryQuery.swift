import AIKit
import CoreFoundation
import Foundation
import TagwerkCore

/// Validate the whole request before asking for access or touching a store. Both endpoints are local calendar days.
struct ChatPeriod: Equatable {
    let first: PlanDay
    let last: PlanDay
    let days: [PlanDay]
    let interval: DateInterval

    init?(from: Any?, through: Any?, today: PlanDay, maximum: Int, calendar: Calendar) {
        if from is NSNull, through is NSNull {
            // Tagwerk's week runs Monday through Sunday, including weeks across New Year.
            let monday = today.adding(days: -((today.weekday(in: calendar) + 5) % 7), calendar: calendar)
            first = monday.adding(days: -7, calendar: calendar)
            last = monday.adding(days: -1, calendar: calendar)
        } else {
            guard let start = Self.parse(from), let end = Self.parse(through) else { return nil }
            first = start
            last = end
        }
        guard maximum > 0, first <= last, last <= today else { return nil }
        let length = first.days(to: last, calendar: calendar) + 1
        guard (1...maximum).contains(length) else { return nil }
        let start = first
        days = (0..<length).map { start.adding(days: $0, calendar: calendar) }
        guard days.first == first, days.last == last else { return nil }
        interval = DateInterval(start: first.startDate(in: calendar),
                                end: last.adding(days: 1, calendar: calendar).startDate(in: calendar))
    }

    private static func parse(_ raw: Any?) -> PlanDay? {
        guard let value = raw as? String, value.utf8.count == 10,
              let day = AIPlanner.planDay(value), day.year > 0, AIPlanner.dayString(day) == value else { return nil }
        return day
    }

    var label: String {
        if first == last { return AIPlanner.dayString(first) }
        return "\(AIPlanner.dayString(first)) – \(AIPlanner.dayString(last))"
    }
}

enum ChatMetric: String, CaseIterable {
    case protein = "protein_g", calories = "kcal", carbs = "carbs_g", fat = "fat_g", water = "water_ml"

    var title: String {
        switch self {
        case .protein: String(localized: "Protein (g)")
        case .calories: String(localized: "Energie (kcal)")
        case .carbs: String(localized: "Kohlenhydrate (g)")
        case .fat: String(localized: "Fett (g)")
        case .water: String(localized: "Trinkmenge (ml)")
        }
    }
}

enum ChatPeriodReport: String, CaseIterable {
    case sum, trend, proteinGoal = "protein_goal"
}

struct ChatProjectQuery: Equatable {
    let name: String
    let source: TaskSource?
}

@MainActor
enum ChatSummaryQuery {
    case nutrition(ChatPeriod, ChatMetric, ChatPeriodReport)
    case meals(ChatPeriod, ChatMetric, Int)
    case project(ChatProjectQuery)

    static let definitions: [ToolDefinition] = {
        let start = AppTools.string("First local day YYYY-MM-DD. Set both dates to null for the previous full Monday to Sunday.", nullable: true)
        let end = AppTools.string("Last local day YYYY-MM-DD inclusive, never in the future.", nullable: true)
        return [
            AppTools.tool("read_nutrition_period", "One logged metric over up to 31 days. Use sum for totals, trend only for requested daily values, or protein_goal with protein_g for counts against stored targets.", [
                "from": start, "through": end, "metric": AppTools.enumeration(ChatMetric.allCases.map(\.rawValue)),
                "report": AppTools.enumeration(ChatPeriodReport.allCases.map(\.rawValue))
            ]),
            AppTools.tool("read_top_meals", "Only for an explicit request for meal details. Up to five meals ranked by one nutrient over up to seven days. No names or ingredients.", [
                "from": start, "through": end, "metric": AppTools.enumeration(ChatMetric.allCases.filter { $0 != .water }.map(\.rawValue)),
                "limit": ["type": "integer", "minimum": 1, "maximum": 5]
            ]),
            AppTools.tool("read_project_summary", "Counts and estimated minutes of visible open tasks in one explicitly named project or GitHub repository. Use the exact name. Leave source null unless specified. Null or missing counts and estimates are unknown.", [
                "project": AppTools.string(), "source": AppTools.enumeration(TaskSource.allCases.map(\.rawValue), nullable: true)
            ])
        ]
    }()

    init?(name: String, args: AppTools.Arguments, today: PlanDay, calendar: Calendar) {
        let fields = Set(args.values.keys)
        if name == "read_project_summary" {
            guard fields == ["project", "source"], let raw = args.string("project") else { return nil }
            let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 200, title.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            let source = args.string("source").flatMap(TaskSource.init(rawValue:))
            guard args.values["source"] is NSNull || source != nil else { return nil }
            self = .project(ChatProjectQuery(name: title, source: source))
            return
        }
        guard let metric = args.string("metric").flatMap(ChatMetric.init(rawValue:)) else { return nil }
        switch name {
        case "read_nutrition_period":
            guard fields == ["from", "through", "metric", "report"],
                  let report = args.string("report").flatMap(ChatPeriodReport.init(rawValue:)),
                  report != .proteinGoal || metric == .protein,
                  let period = ChatPeriod(from: args.values["from"], through: args.values["through"],
                                          today: today, maximum: 31, calendar: calendar) else { return nil }
            self = .nutrition(period, metric, report)
        case "read_top_meals":
            guard fields == ["from", "through", "metric", "limit"], metric != .water,
                  let count = args.values["limit"] as? NSNumber, CFGetTypeID(count) != CFBooleanGetTypeID(),
                  (1...5).contains(count.intValue), count.doubleValue == Double(count.intValue),
                  let period = ChatPeriod(from: args.values["from"], through: args.values["through"],
                                          today: today, maximum: 7, calendar: calendar) else { return nil }
            self = .meals(period, metric, count.intValue)
        default: return nil
        }
    }

    var detail: String {
        switch self {
        case .nutrition(let period, let metric, let report):
            let range = period.label
            let nutrient = metric.title
            switch report {
            case .proteinGoal:
                return String(localized: "\(range) · Wie oft wurde das Proteinziel laut gespeichertem Plan erreicht? Nur die Anzahl der Tage am oder über dem Ziel, darunter, mit Schätzwerten und mit fehlenden Angaben.")
            case .sum:
                return String(localized: "\(range) · \(nutrient) als Summe der Einträge. Dazu die Anzahl der Tage mit Einträgen, mit Schätzwerten und ohne Angaben.")
            case .trend:
                return String(localized: "\(range) · \(nutrient) pro Tag mit Datum. Schätzwerte und fehlende Angaben sind gekennzeichnet.")
            }
        case .meals(let period, let metric, let limit):
            let range = period.label
            let nutrient = metric.title
            return String(localized: "\(range) · Bis zu \(limit) Mahlzeiten mit dem höchsten Wert für \(nutrient). Nur Datum, Mahlzeitentyp, Wert und Schätzhinweis.")
        case .project(let query):
            let title = query.name
            return String(localized: "„\(title)“ · Wie viel ist aktuell offen? Nur die Anzahl sichtbarer offener, überfälliger und wartender Aufgaben, geschätzte Minuten und die Anzahl ohne Schätzung.")
        }
    }
}
