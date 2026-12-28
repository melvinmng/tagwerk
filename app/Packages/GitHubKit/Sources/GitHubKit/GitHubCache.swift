import Foundation

/// Read cache of the last fetched issues, used when GitHub is unreachable.
@MainActor
public protocol GitHubCache: AnyObject {
    func load() -> (records: [GitHubIssueRecord], fetchedAt: Date)?
    func store(_ records: [GitHubIssueRecord], fetchedAt: Date)
    /// Update one confirmed issue without advancing the snapshot's freshness.
    func update(issueID: String, with record: GitHubIssueRecord?)
}

extension GitHubCache {
    public func update(issueID: String, with record: GitHubIssueRecord?) {
        guard let snapshot = load() else { return }
        var records = snapshot.records.filter { $0.issueID != issueID }
        if let record { records.append(record) }
        store(records, fetchedAt: snapshot.fetchedAt)
    }
}
