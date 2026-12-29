import Foundation
import GitHubKit
import SwiftData

/// Device-local metadata. No issue content, repository names or credentials.
@Model
final class PersonalIssuePlanRecord {
    @Attribute(.unique) var key: String
    var viewerID: String
    var issueID: String
    var dates: Data

    init(key: String, viewerID: String, issueID: String, dates: Data) {
        self.key = key
        self.viewerID = viewerID
        self.issueID = issueID
        self.dates = dates
    }
}

@MainActor
struct SwiftDataPersonalIssuePlans: PersonalIssuePlanStore {
    let container: ModelContainer

    func plans(viewerID: String) throws -> [String: PersonalIssuePlan] {
        let context = ModelContext(container)
        let request = FetchDescriptor<PersonalIssuePlanRecord>(predicate: #Predicate { $0.viewerID == viewerID })
        var values: [String: PersonalIssuePlan] = [:]
        for record in try context.fetch(request) {
            let plan = try JSONDecoder().decode(PersonalIssuePlan.self, from: record.dates)
            values[record.issueID] = PersonalIssuePlan(start: plan.start, due: plan.due)
        }
        return values
    }

    func set(_ plan: PersonalIssuePlan?, viewerID: String, issueID: String) throws {
        let context = ModelContext(container)
        let key = "\(viewerID.utf8.count):\(viewerID)\(issueID)"
        let request = FetchDescriptor<PersonalIssuePlanRecord>(predicate: #Predicate { $0.key == key })
        let existing = try context.fetch(request).first
        if let plan {
            let dates = try JSONEncoder().encode(plan)
            if let existing { existing.dates = dates }
            else { context.insert(PersonalIssuePlanRecord(key: key, viewerID: viewerID, issueID: issueID, dates: dates)) }
        } else if let existing {
            context.delete(existing)
        }
        try context.save()
    }
}
