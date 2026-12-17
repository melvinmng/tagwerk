import Foundation

/// One finding of an accessibility audit pass that is not on the allowlist.
struct AuditFinding: Equatable {
    struct ClippingEvidence: Equatable {
        let description: String
        let frame: CGRect?
    }

    /// Identifies the finding in another pass: type, text of the finding and label of the element (not its frame, which moves with the
    /// scroll position).
    let key: String
    /// The text that fails the test.
    let message: String
    /// The Dynamic Type check: the one finding type that changes from pass to pass on the same code (see `AuditConfirmation`).
    let isDynamicType: Bool
    var clippingEvidence: ClippingEvidence? = nil
}

/// Decides which findings of an audit pass are real.
///
/// A finding is a property of the screen, so it comes back when the pass runs again. One that does not is a measurement of the moment
/// (the audit resizes the text and reads the layout while the runner is busy) and does not fail the test. Every finding type needs two
/// passes to agree, except Dynamic Type at the default size: it named other texts of the same screen from run to run on the same code
/// and, with two passes, still failed about one test in ten (docs/superpowers/plans/2026-11-23-ci-audit-rest.md, sections 3.3 and 3.4),
/// so it needs three. A clipping report without an element can also trigger a third pass to check the element a second time.
/// A further pass only runs when the earlier ones reported something, so a clean screen costs nothing.
enum AuditConfirmation {
    static let defaultPasses = 2
    static let dynamicTypePasses = 3

    /// The number of passes that must report `finding` before it fails the test.
    static func requiredPasses(for finding: AuditFinding) -> Int {
        finding.isDynamicType ? dynamicTypePasses : defaultPasses
    }

    enum Outcome: Equatable {
        /// Reported by every pass that was required.
        case confirmed
        /// A later pass did not report it; `passes` is the number of passes that reported it (the first one included).
        case unconfirmed(passes: Int)
    }

    /// Judges the findings of the first pass. A further pass runs only while a finding is still waiting for confirmation.
    static func judge(_ first: [AuditFinding], rerun: () throws -> [AuditFinding]) rethrows -> [(finding: AuditFinding, outcome: Outcome)] {
        var results = first.map { (finding: $0, outcome: Outcome.unconfirmed(passes: 1)) }
        var waiting = Array(first.indices)
        var clippingCandidates: [Int: AuditFinding] = [:]
        var passes = 1
        while !waiting.isEmpty {
            let reported = try rerun()
            let keys = Set(reported.map(\.key))
            passes += 1
            var stillWaiting: [Int] = []
            for index in waiting {
                let finding = first[index]
                if let candidate = clippingCandidates[index] {
                    if reported.contains(where: { $0.key == candidate.key && $0.clippingEvidence == candidate.clippingEvidence }) {
                        results[index] = (candidate, .confirmed)
                    }
                } else if keys.contains(finding.key) {
                    if requiredPasses(for: finding) <= passes {
                        results[index].outcome = .confirmed
                    } else {
                        results[index].outcome = .unconfirmed(passes: passes)
                        stillWaiting.append(index)
                    }
                } else if passes == 2, let candidate = clippingCandidate(for: finding, first: first, second: reported) {
                    clippingCandidates[index] = candidate
                    results[index] = (candidate, .unconfirmed(passes: 1))
                    stillWaiting.append(index)
                }
            }
            waiting = stillWaiting
        }
        return results
    }

    /// An element-less report has no frame to compare. When each pass has exactly one clipping report with the same description
    /// and one of them supplies the element, let a third pass verify that element and its frame before failing the test.
    private static func clippingCandidate(for finding: AuditFinding, first: [AuditFinding], second: [AuditFinding]) -> AuditFinding? {
        guard let evidence = finding.clippingEvidence else { return nil }
        let candidates = second.filter { $0.clippingEvidence?.description == evidence.description }
        guard candidates.count == 1, let later = candidates.first, let laterEvidence = later.clippingEvidence,
              first.filter({ $0.clippingEvidence?.description == evidence.description }).count == 1 else { return nil }
        switch (evidence.frame, laterEvidence.frame) {
        case (nil, .some): return later
        case (.some, nil): return finding
        default: return nil
        }
    }
}
